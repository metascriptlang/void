// Void Loader — what every lazily loaded thing shares: one entry per URL, returned at once, counted
// by its holders and settled later (Bevy AssetServer, server/mod.rs:315; Flutter ImageCache). A
// program that only loads files links what this directory imports, so it imports no GPU module and
// no decoder: a module's native sources link with the import, called or not.

export enum LoadState {
	Pending,
	Ready,
	Failed,
}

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

	// Godot's load_threaded_get_status: a pending entry is checked when read.
	loadState(): LoadState {
		if (this.holders == 0) { stopOnReleased(this.url, "loadState"); }
		if (this.state == LoadState.Pending) { this.settle(); }
		return this.state;
	}

	// Moves a Pending entry to Ready or Failed once its source has.
	settle(): void {}

	// Starts now a load a prefetch still holds back.
	hurry(): void {}

	// What the entry costs while nobody holds it.
	byteSize(): int64 { return 0; }

	// Frees what was loaded and abandons a load in flight.
	drop(): void {}
}

// The entries of one kind by URL. A ready entry nobody holds stays for the next load of its URL
// while all such entries fit in `idleLimit` bytes, the longest unused leaving first (Flutter
// image_cache.dart _checkCacheSize).
export class LoadTable<T extends LoadEntry> {
	entries: Map<string, T> = new Map<string, T>();
	idle: T[] = [];
	idleBytes: int64 = 0;
	idleLimit: int64;

	constructor(idleLimit: int64) {
		this.idleLimit = idleLimit;
	}

	// The entry of `url` held once more, or null when nothing has loaded it.
	hold(url: string): T | null {
		const found = this.entries.get(url);
		if (found === null) { return null; }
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
		const keeps = entry.loadState() == LoadState.Ready && entry.byteSize() <= this.idleLimit &&
			this.idleLimit > 0;
		entry.holders = 0;
		if (!keeps) {
			this.entries.delete(entry.url);
			entry.drop();
			return;
		}
		this.idle.push(entry);
		this.idleBytes += entry.byteSize();
		this.trim();
	}

	limitIdle(bytes: int64): void {
		this.idleLimit = bytes;
		this.trim();
	}

	private wake(entry: T): void {
		this.idle = this.idle.filter((other: T): boolean => other !== entry);
		this.idleBytes -= entry.byteSize();
	}

	private trim(): void {
		let leaving: int32 = 0;
		while (this.idleBytes > this.idleLimit) {
			const entry = this.idle[leaving];
			this.idleBytes -= entry.byteSize();
			this.entries.delete(entry.url);
			entry.drop();
			leaving++;
		}
		if (leaving > 0) { this.idle = this.idle.slice(leaving); }
	}
}

// Listeners live beside the entries, not in them, so an entry reaches no closure and a texture's
// realloc may capture it (an Owned closure refuses a capture that could close a cycle).
struct Awaiting {
	entry: LoadEntry;
	listener: () => void;
}

const awaited: Awaiting[] = [];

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
	const ready: Awaiting[] = [];
	let kept = 0;
	for (let i = 0; i < (awaited.length as int32); i++) {
		const waiting = awaited[i];
		if (waiting.entry.holders == 0) { continue; }
		if (waiting.entry.loadState() == LoadState.Pending) {
			awaited[kept] = waiting;
			kept++;
		} else {
			ready.push(waiting);
		}
	}
	awaited.shrink(kept);
	for (const waiting of ready) {
		if (waiting.entry.holders > 0) { waiting.listener(); }
	}
	return awaited.length as int32;
}
