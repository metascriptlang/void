import { readDir, readFile } from "std/fs";
import { LoadEntry, LoadGroup, LoadState, LoadTable, settleLoads, whenSettled } from "../loader/load";

class Sized extends LoadEntry {
	bytes: int64;
	arrived: boolean = false;
	broken: boolean = false;
	dropped: boolean = false;
	ratio: float32 = 0.0;

	constructor(url: string, bytes: int64) {
		super(url);
		this.bytes = bytes;
	}

	settle(): void {
		if (this.broken) { this.error = "broken"; this.state = LoadState.Failed; }
		if (this.arrived) { this.state = LoadState.Ready; }
	}
	pendingProgress(): float32 { return this.ratio; }
	letGo(): void { this.holders--; if (this.holders == 0) { this.drop(); } }
	byteSize(): int64 { return this.bytes; }
	drop(): void { this.dropped = true; }
}

function ready(table: LoadTable<Sized>, url: string, bytes: int64): Sized {
	const entry = table.add(new Sized(url, bytes));
	entry.arrived = true;
	return entry;
}

test "past a thousand entries nobody holds, the longest unused leaves though all fit the limit" {
	const table = new LoadTable<Sized>(1000000);
	const first = ready(table, "0", 1);
	table.release(first);
	for (let i = 1; i < 1000; i++) { table.release(ready(table, `${i}`, 1)); }
	assert !first.dropped && table.idle.length == 1000;
	table.release(ready(table, "1000", 1));
	assert first.dropped && table.idle.length == 1000 && table.idleBytes == 1000;
}

test "an unheld entry stays for the next load of its URL while it fits the limit" {
	const table = new LoadTable<Sized>(10);
	const a = ready(table, "a", 4);
	table.release(a);
	assert !a.dropped && table.idleBytes == 4;
	assert table.hold("a") === a && a.holders == 1 && table.idleBytes == 0;
	table.release(a);
	table.limitIdle(0);
	assert a.dropped && table.hold("a") === null && table.idleBytes == 0;
}

test "the longest unused entry leaves first, and a held one never does" {
	const table = new LoadTable<Sized>(10);
	const held = ready(table, "held", 9);
	const a = ready(table, "a", 4);
	const b = ready(table, "b", 4);
	const c = ready(table, "c", 4);
	table.release(a);
	table.release(b);
	assert table.hold("a") === a;
	table.release(a);
	table.release(c);
	assert b.dropped && !a.dropped && !c.dropped && !held.dropped;
	assert table.idleBytes == 8;
}

test "an entry larger than the limit, or still pending, is dropped by its last release" {
	const table = new LoadTable<Sized>(10);
	const large = ready(table, "large", 11);
	table.release(large);
	const pending = table.add(new Sized("pending", 1));
	table.release(pending);
	assert large.dropped && pending.dropped && table.hold("pending") === null;
}

test "await on loaded settles with no frame, and gives the same promise on every read" {
	const table = new LoadTable<Sized>(0);
	const slow = table.add(new Sized("slow-await", 1));
	assert slow.loaded === slow.loaded;
	setTimeout((): void => { slow.arrived = true; }, 30);
	await slow.loaded;
	assert slow.loadState() == LoadState.Ready;
	table.release(slow);
}

test "loaded rejects with the error of a failed entry, and when the last hold goes first" {
	const table = new LoadTable<Sized>(0);
	const broken = table.add(new Sized("broken-await", 1));
	setTimeout((): void => { broken.broken = true; }, 10);
	let failure = "";
	try { await broken.loaded; } catch (e) { failure = e.message; }
	assert failure == "broken-await: broken";
	table.release(broken);
	const gone = table.add(new Sized("gone-await", 1));
	const waiting = gone.loaded;
	table.release(gone);
	let released = "";
	try { await waiting; } catch (e) { released = e.message; }
	assert released == "gone-await: released before it settled";
	assert settleLoads() == 0;
}

async function outcomeOf(waiting: Promise<void>): Promise<string> {
	try { await waiting; return "loaded"; } catch (e) { return e.message; }
}

test "loaded answers a waiter when the last hold goes after the entry settled and before settleLoads" {
	const table = new LoadTable<Sized>(10);
	const arrives = table.add(new Sized("arrives", 1));
	const arriving = arrives.loaded;
	arrives.arrived = true;
	assert arrives.loadState() == LoadState.Ready;
	table.release(arrives);
	assert await outcomeOf(arriving) == "loaded";
	const breaks = table.add(new Sized("breaks", 1));
	const breaking = breaks.loaded;
	breaks.broken = true;
	assert breaks.loadState() == LoadState.Failed;
	table.release(breaks);
	assert await outcomeOf(breaking) == "breaks: broken";
	const again = table.hold("arrives");
	assert again === arrives;
	assert await outcomeOf(arrives.loaded) == "loaded";
	table.release(arrives);
}

test "a group settles again once its failed member is loaded anew" {
	const table = new LoadTable<Sized>(0);
	const group = new LoadGroup("retried");
	const good = ready(table, "good", 1);
	const bad = table.add(new Sized("bad", 1));
	bad.broken = true;
	group.add(good);
	group.add(bad);
	assert await outcomeOf(group.loaded) == "retried: bad: broken" && group.failures().length == 1;
	assert group.remove(bad) && !group.remove(bad) && bad.dropped;
	group.add(ready(table, "bad", 1));
	assert group.loadState() == LoadState.Ready && group.count() == 2 && group.error == "";
	assert await outcomeOf(group.loaded) == "loaded";
	group.letGo();
}

test "a listener that throws leaves the others theirs" {
	const table = new LoadTable<Sized>(0);
	const slow = table.add(new Sized("throws", 1));
	let heard = 0;
	slow.whenSettled((): void => { throw new Error("a listener's own fault"); });
	slow.whenSettled((): void => { heard++; });
	assert settleLoads() == 2;
	slow.arrived = true;
	assert settleLoads() == 0 && heard == 1;
	table.release(slow);
}

test "a listener runs once when its entry settles, and never after the last release" {
	const table = new LoadTable<Sized>(0);
	const slow = table.add(new Sized("slow", 1));
	const gone = table.add(new Sized("gone", 1));
	let heard = 0;
	let heardFromGone = 0;
	slow.whenSettled((): void => { heard++; });
	gone.whenSettled((): void => { heardFromGone++; });
	assert settleLoads() == 2 && heard == 0;
	table.release(gone);
	slow.arrived = true;
	assert settleLoads() == 0 && heard == 1 && heardFromGone == 0;
	assert settleLoads() == 0 && heard == 1;
	table.release(slow);
}

// A module's @compile and @passL link with its import, called or not (measured on macOS with
// imageTexture.ms: an unused import links Metal), so an app without a GPU relies on this.
test "a failed entry stays with its holders and the next load starts another" {
	const table = new LoadTable<Sized>(10);
	const failed = table.add(new Sized("a", 1));
	failed.broken = true;
	assert table.hold("a") === null;
	const again = ready(table, "a", 1);
	assert failed.loadState() == LoadState.Failed && table.peek("a")! === again;
	table.release(failed);
	assert failed.dropped && table.peek("a")! === again && !again.dropped;
	table.release(again);
	assert table.hold("a")! === again;
}

test "evict sends the next load to its source and leaves present holders their entry" {
	const asked: string[] = [];
	const table = new LoadTable<Sized>(10, (url: string): void => { asked.push(url); });
	const held = ready(table, "held", 1);
	const idle = ready(table, "idle", 1);
	table.release(idle);
	assert table.evict("held") && table.evict("idle") && !table.evict("never");
	assert asked.join(",") == "held,idle,never";
	assert idle.dropped && table.idleBytes == 0 && table.peek("held") === null;
	assert !held.dropped && held.loadState() == LoadState.Ready;
	table.release(held);
	assert held.dropped && table.idleBytes == 0;
}

test "clearIdle frees what nobody holds and keeps the limit" {
	const table = new LoadTable<Sized>(10);
	const held = ready(table, "held", 1);
	const idle = ready(table, "idle", 1);
	table.release(idle);
	table.clearIdle();
	assert idle.dropped && !held.dropped && table.idleLimit == 10;
}

test "a group's progress is its members' average, a failed one counting as done, and it never goes back" {
	const table = new LoadTable<Sized>(0);
	const a = table.add(new Sized("a", 1));
	const b = table.add(new Sized("b", 1));
	const group = new LoadGroup("table");
	assert group.loadState() == LoadState.Ready && group.progress() == 1.0;
	group.add(a);
	group.add(b);
	let heard = 0;
	group.whenSettled((): void => { heard++; });
	a.ratio = 0.5;
	assert group.progress() == 0.25;
	a.ratio = 0.0;
	assert group.progress() == 0.25 && settleLoads() == 1;
	b.broken = true;
	assert group.progress() == 0.5 && group.settledCount() == 1 && group.loadState() == LoadState.Pending;
	a.arrived = true;
	assert settleLoads() == 0 && heard == 1;
	assert group.state == LoadState.Failed && group.error == "b: broken" && group.failures()[0] === b;
	const later = ready(table, "later", 1);
	group.add(later);
	assert group.state == LoadState.Pending && group.count() == 3;
	group.letGo();
	assert a.dropped && b.dropped && later.dropped;
}

test "the loader imports only itself and std" {
	let modules = 0;
	for (const name of readDir("src/loader")) {
		if (!name.endsWith(".ms")) { continue; }
		modules++;
		const source = readFile(`src/loader/${name}`);
		assert source.ok;
		if (!source.ok) { return; }
		for (const part of source.value.split("} from \"").slice(1)) {
			const named = part.slice(0, part.indexOf("\""));
			assert named.startsWith("./") || named.startsWith("std/"), `src/loader/${name} imports ${named}`;
		}
	}
	assert modules == 11;
}
