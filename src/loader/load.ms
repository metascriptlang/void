// Void Loader — what every lazily loaded thing shares: one entry per URL, returned at once, counted
// by its holders and settled later (Bevy AssetServer, server/mod.rs:315; Flutter ImageCache). A
// program that only loads files links what this directory imports, so it imports no GPU module and
// no decoder: a module's native sources link with the import, called or not.

export enum LoadState {
	Pending,
	Ready,
	Failed,
}

when (!emcc && !js) {
	extern function msRunOnce(timeoutMs: int32): boolean from "msRunOnce";
}

let turning = false;

// Runs what finished on this thread's loop, for a native program that reads a state with no frame
// between. It may run the app's own awaits and the timer below, so only a read from outside the
// loader turns it: one entry reading another uses stateNow, as Bevy and Godot settle loads in one
// place and a read runs nothing else (server/mod.rs:1896-1925 @451aa55b1, resource_loader.cpp:887).
function turnLoop(): void {
	when (!emcc && !js) {
		if (turning) { return; }
		turning = true;
		const _ran = msRunOnce(0);
		turning = false;
	}
}

// Flutter's ImageCache default (image_cache.dart:498 maximumSize @f101991): an entry costs more than
// its bytes, and a wake looks through them all.
const IDLE_AT_MOST: int32 = 1000;

function stopOnReleased(url: string, call: string): never {
	console.log(`${call} on the entry of ${url}, which its last holder released`);
	unreachable;
}

export class LoadEntry {
	url: string;
	state: LoadState = LoadState.Pending;
	error: string = "";
	holders: int32 = 0;

	constructor(url: string) {
		this.url = url;
	}

	// Fulfilled once the entry is ready, rejected with its error once it failed, as a FontFace's
	// `loaded` and three.js's loadAsync (Loader.js:108-116); the same promise on every read while the
	// entry lives, so a component may suspend on it. It settles without a frame: while one waits, a
	// timer of the loader settles loads, as Bevy's wait_for_asset needs no system
	// (server/mod.rs:1533). Releasing the last hold first rejects it, as Bevy's NotLoaded.
	get loaded(): Promise<void> {
		const known = loadedPromises.get(this);
		if (known !== null) { return known.promise; }
		const loaded = new Loaded();
		loadedPromises.set(this, loaded);
		this.whenSettled((): void => { answerLoaded(this); });
		keepSettling();
		return loaded.promise;
	}

	// Godot's load_threaded_get_status: a pending entry is checked when read.
	loadState(): LoadState {
		if (this.holders == 0) { stopOnReleased(this.url, "loadState"); }
		if (this.state == LoadState.Pending) { turnLoop(); }
		// What the turn ran may have released the last hold.
		return this.holders == 0 ? this.state : this.stateNow();
	}

	// loadState for the loader's own code and an entry made of others: it runs no code of the app.
	stateNow(): LoadState {
		if (this.holders == 0) { stopOnReleased(this.url, "stateNow"); }
		if (this.state == LoadState.Pending) { this.settle(); }
		return this.state;
	}

	// Moves a Pending entry to Ready or Failed once its source has. It asks other entries by stateNow.
	settle(): void {}

	// Starts now a load a prefetch still holds back.
	hurry(): void {}

	// How much has arrived, from 0 to 1. A failed entry has nothing left to wait for, so it is 1.
	progress(): float32 {
		return this.loadState() == LoadState.Pending ? this.pendingProgress() : 1.0;
	}

	// progress as stateNow is loadState.
	progressNow(): float32 {
		return this.stateNow() == LoadState.Pending ? this.pendingProgress() : 1.0;
	}

	pendingProgress(): float32 { return 0.0; }

	// Gives back one hold, as the release function of the entry's own kind does.
	letGo(): void { stopOnReleased(this.url, "letGo of an entry without a kind"); }

	// What the entry costs while nobody holds it.
	byteSize(): int64 { return 0; }

	// Frees what was loaded and abandons a load in flight.
	drop(): void {}
}

// The entries of one kind by URL. A ready entry nobody holds stays for the next load of its URL
// while all such entries fit in `idleLimit` bytes and IDLE_AT_MOST, the longest unused leaving first (Flutter
// image_cache.dart _checkCacheSize).
export class LoadTable<T extends LoadEntry> {
	entries: Map<string, T> = new Map<string, T>();
	idle: T[] = [];
	idleBytes: int64 = 0;
	idleLimit: int64;
	private onEvict: (url: string) => void;

	constructor(idleLimit: int64, onEvict: (url: string) => void = (url: string): void => {}) {
		this.idleLimit = idleLimit;
		this.onEvict = onEvict;
	}

	// The entry of `url` as it stands, neither held nor loaded, or null (Godot get_cached_ref).
	peek(url: string): T | null { return this.entries.get(url); }

	// The entry of `url` held once more, or null when nothing has loaded it. A failed entry stays with
	// its holders and the next load tries again (Babylon baseTexture.pure.ts:662-666).
	hold(url: string): T | null {
		const found = this.entries.get(url);
		if (found === null) { return null; }
		if (found.holders > 0 && found.stateNow() == LoadState.Failed) {
			this.entries.delete(url);
			return null;
		}
		if (found.holders == 0) { this.wake(found); }
		found.holders++;
		return found;
	}

	add(entry: T): T {
		entry.holders = 1;
		this.entries.set(entry.url, entry);
		return entry;
	}

	holdAgain(entry: T): T {
		if (entry.holders == 0) { stopOnReleased(entry.url, "a second hold"); }
		entry.holders++;
		return entry;
	}

	release(entry: T): void {
		if (entry.holders == 0) { stopOnReleased(entry.url, "release"); }
		if (entry.holders > 1) { entry.holders--; return; }
		const keeps = entry.stateNow() == LoadState.Ready && entry.byteSize() <= this.idleLimit &&
			this.idleLimit > 0;
		entry.holders = 0;
		const current = this.entries.get(entry.url);
		const replaced = current === null || current !== entry;
		if (!keeps || replaced) {
			if (!replaced) { this.entries.delete(entry.url); }
			dropEntry(entry);
			return;
		}
		forgetLoaded(entry);
		this.idle.push(entry);
		this.idleBytes += entry.byteSize();
		this.trim();
	}

	// How many bytes of entries nobody holds stay for a later load; 0 frees each with its last
	// release (Flutter ImageCache.maximumSizeBytes).
	limitIdle(bytes: int64): void {
		this.idleLimit = bytes;
		this.trim();
	}

	// Frees every entry nobody holds (Flutter ImageCache.clear).
	clearIdle(): void {
		const limit = this.idleLimit;
		this.limitIdle(0);
		this.idleLimit = limit;
	}

	// Makes the next load of `url` fetch it again. Present holders keep the entry they have (Flutter
	// ImageCache.evict). Answers whether there was an entry.
	evict(url: string): boolean {
		this.onEvict(url);
		const found = this.entries.get(url);
		if (found === null) { return false; }
		this.entries.delete(url);
		if (found.holders == 0) {
			this.wake(found);
			dropEntry(found);
		}
		return true;
	}

	// Evicts what was read out of `url`: the entries named by it and a label after "#".
	evictInside(url: string): void {
		const inside: string[] = [];
		for (const name of this.entries.keys()) {
			if (name.startsWith(`${url}#`)) { inside.push(name); }
		}
		for (const name of inside) { this.evict(name); }
	}

	private wake(entry: T): void {
		this.idle = this.idle.filter((other: T): boolean => other !== entry);
		this.idleBytes -= entry.byteSize();
	}

	private trim(): void {
		let leaving: int32 = 0;
		while (this.idleBytes > this.idleLimit || (this.idle.length as int32) - leaving > IDLE_AT_MOST) {
			const entry = this.idle[leaving];
			this.idleBytes -= entry.byteSize();
			this.entries.delete(entry.url);
			dropEntry(entry);
			leaving++;
		}
		if (leaving > 0) { this.idle = this.idle.slice(leaving); }
	}
}

function dropEntry(entry: LoadEntry): void {
	forgetLoaded(entry);
	entry.drop();
}

// Listeners live beside the entries, not in them, so an entry reaches no closure and a texture's
// realloc may capture it (an Owned closure refuses a capture that could close a cycle).
struct Awaiting {
	entry: LoadEntry;
	listener: () => void;
}

const awaited: Awaiting[] = [];

// The promises of `loaded`, beside the entries for the same reason.
class Loaded {
	promise: Promise<void>;
	resolve: () => void = (): void => {};
	refuse: (why: Error) => void = (why: Error): void => {};
	answered: boolean = false;

	constructor() {
		this.promise = new Promise<void>((resolve, reject) => {
			this.resolve = (): void => { resolve(); };
			this.refuse = (why: Error): void => { reject(why); };
		});
	}
}

const loadedPromises: Map<LoadEntry, Loaded> = new Map<LoadEntry, Loaded>();

export function forgetLoaded(entry: LoadEntry): void {
	const known = loadedPromises.get(entry);
	if (known === null) { return; }
	answerLoaded(entry);
	loadedPromises.delete(entry);
}

// Every waiter is answered, also when the last hold goes between the settling and the next
// settleLoads (Bevy wait_for_asset, server/mod.rs:1590-1650 @451aa55b1).
function answerLoaded(entry: LoadEntry): void {
	const known = loadedPromises.get(entry);
	if (known === null || known.answered) { return; }
	known.answered = true;
	match (entry.state) {
		LoadState.Ready => { known.resolve(); },
		LoadState.Failed => { known.refuse(new Error(`${entry.url}: ${entry.error}`)); },
		LoadState.Pending => { known.refuse(new Error(`${entry.url}: released before it settled`)); },
	}
}

// How often loads settle while a promise of `loaded` waits and no frame calls settleLoads: one
// frame at 60 Hz.
const SETTLE_EVERY_MS: int32 = 16;
let settling = false;

function keepSettling(): void {
	if (settling) { return; }
	settling = true;
	setTimeout((): void => {
		settling = false;
		if (settleLoads() > 0) { keepSettling(); }
	}, SETTLE_EVERY_MS);
}

// Runs `listener` now when the entry is ready or failed, else once when it settles, as Heaps'
// Texture.waitLoad (h3d/mat/Texture.hx:213-224). A release of the last hold drops it unrun.
export function whenSettled(this entry: LoadEntry, listener: () => void): void {
	if (entry.loadState() != LoadState.Pending) {
		listener();
		return;
	}
	awaited.push({ entry: entry, listener: listener });
}

// Settles every entry a listener waits on and runs the listeners of those that settled, in the
// order they were added. Whoever owns the frame calls it once per frame, as Bevy's AssetPlugin
// owns the system that drains its load events. Answers how many listeners still wait, so a frame
// loop that idles knows it must keep ticking.
export function settleLoads(): int32 {
	turnLoop();
	const ready: Awaiting[] = [];
	let kept = 0;
	for (let i = 0; i < (awaited.length as int32); i++) {
		const waiting = awaited[i];
		if (waiting.entry.holders == 0) { continue; }
		if (waiting.entry.stateNow() == LoadState.Pending) {
			awaited[kept] = waiting;
			kept++;
		} else {
			ready.push(waiting);
		}
	}
	awaited.shrink(kept);
	for (const waiting of ready) {
		if (waiting.entry.holders == 0) { continue; }
		// One listener that throws leaves the others theirs (Babylon assetsManager.ts:1376-1405 @dafb8b0).
		try { waiting.listener(); } catch (e) { console.error(`a listener of ${waiting.entry.url} threw: ${e.message}`); }
	}
	return awaited.length as int32;
}

// Several entries awaited as one, and itself an entry, so `loadState`, `progress`, `whenSettled`
// and a group of groups work on it. It is settled once no member is pending: Ready when every
// member is, else Failed (Babylon AssetsManager: a failed task is a finished one).
export class LoadGroup extends LoadEntry {
	private members: LoadEntry[] = [];
	private furthest: float32 = 0.0;

	constructor(name: string = "a group") {
		super(name);
		this.holders = 1;
		this.state = LoadState.Ready;
	}

	// Takes over the caller's hold on `entry`. A group may grow while it loads.
	add(entry: LoadEntry): void {
		if (this.holders == 0) { stopOnReleased(this.url, "add"); }
		this.members.push(entry);
		this.furthest = 0.0;
		this.error = "";
		if (this.state != LoadState.Pending) { loadedPromises.delete(this); }
		this.state = LoadState.Pending;
	}

	// Gives back the group's hold on `entry`, such as a failed one to load again and add (Babylon
	// AssetsManager.removeTask). Answers whether it was a member.
	remove(entry: LoadEntry): boolean {
		const others = this.members.filter((member: LoadEntry): boolean => member !== entry);
		if (others.length == this.members.length) { return false; }
		this.members = others;
		this.furthest = 0.0;
		this.error = "";
		if (this.state != LoadState.Pending) { loadedPromises.delete(this); }
		this.state = LoadState.Pending;
		entry.letGo();
		return true;
	}

	count(): int32 { return this.members.length as int32; }

	settledCount(): int32 {
		let settled: int32 = 0;
		for (const member of this.members) {
			if (member.stateNow() != LoadState.Pending) { settled++; }
		}
		return settled;
	}

	failures(): LoadEntry[] {
		return this.members.filter((member: LoadEntry): boolean => member.stateNow() == LoadState.Failed);
	}

	settle(): void {
		if (this.settledCount() < this.count()) { return; }
		const failed = this.failures();
		if (failed.length == 0) { this.state = LoadState.Ready; return; }
		this.error = failed.map((entry: LoadEntry): string => `${entry.url}: ${entry.error}`).join("; ");
		this.state = LoadState.Failed;
	}

	// The members' average, never going back while the group is the same (Godot's
	// max_reported_progress), since a connection tried again starts over.
	pendingProgress(): float32 {
		let sum: float32 = 0.0;
		for (const member of this.members) { sum += member.progressNow(); }
		this.furthest = Math.max(this.furthest, sum / (this.members.length as float32));
		return this.furthest;
	}

	hurry(): void {
		for (const member of this.members) {
			if (member.stateNow() == LoadState.Pending) { member.hurry(); }
		}
	}

	letGo(): void {
		if (this.holders == 0) { stopOnReleased(this.url, "letGo"); }
		this.holders = 0;
		dropEntry(this);
	}

	drop(): void {
		const members = this.members;
		this.members = [];
		for (const member of members) { member.letGo(); }
	}
}
