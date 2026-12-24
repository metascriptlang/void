import { NO_NODE_2D } from "../node";
import { DrawContext2D, currentContext, contextSerial } from "../displayList";
import { RenderTarget } from "../../gpu/target";
import { PixelFormat, contextGeneration } from "../../gpu/door";

struct PooledTarget {
	target: RenderTarget;
	owner: int32;
	serial: int32;
	row: int32;
	order: int32;
}

let pool: Vec<PooledTarget> = [];
let acquisitions: int32 = 0;
let heldRow: int32 = NO_NODE_2D;
let adoptFrom: int32 = -1;
let adoptSerial: int32 = 0;
let adoptMissed: boolean = false;

export function acquireFrameTarget(w: int32, h: int32): RenderTarget { return acquireTarget(w, h); }

export function renderTargetsAlive(): int32 { return pool.length as int32; }

export function closeContextTargets(id: int32): void {
	let i: int32 = 0;
	while (i < (pool.length as int32)) {
		if (pool[i].owner != id) {
			i = i + 1;
			continue;
		}
		pool[i].target.close();
		const tail: PooledTarget = pool.pop();
		if (i < (pool.length as int32)) { pool[i] = tail; }
	}
}

export function holdTargets(row: int32, adopted: DrawContext2D | null): void {
	heldRow = row;
	adoptFrom = adopted !== null ? adopted.id : -1;
	adoptSerial = adopted !== null ? adopted.resetSerial : 0;
	adoptMissed = false;
}

export function releaseHold(): boolean {
	adoptFrom = -1;
	heldRow = NO_NODE_2D;
	return !adoptMissed;
}

function adoptPoolContext(): void {
	const generation: int32 = contextGeneration();
	for (let i: int32 = 0; i < (pool.length as int32); i++) {
		if (pool[i].target.generation == generation) { continue; }
		pool[i].target.resize(pool[i].target.width, pool[i].target.height);
	}
}

function oldestHeld(): int32 {
	let best: int32 = -1;
	for (let i: int32 = 0; i < (pool.length as int32); i++) {
		if (pool[i].owner != adoptFrom || pool[i].serial != adoptSerial) { continue; }
		if (pool[i].row == heldRow && (best < 0 || pool[i].order < pool[best].order)) { best = i; }
	}
	return best;
}

function fits(this target: RenderTarget, w: int32, h: int32): boolean {
	return target.width == w && target.height == h;
}

export function acquireTarget(w: int32, h: int32): RenderTarget {
	adoptPoolContext();
	const owner: int32 = currentContext().id;
	const serial: int32 = contextSerial(owner);
	if (adoptFrom >= 0) {
		const held: int32 = oldestHeld();
		if (held >= 0 && pool[held].target.fits(w, h)) {
			pool[held].owner = owner;
			pool[held].serial = serial;
			return pool[held].target;
		}
		adoptMissed = true;
	}
	for (let i: int32 = 0; i < (pool.length as int32); i++) {
		const free: boolean = contextSerial(pool[i].owner) != pool[i].serial;
		if (free && pool[i].target.fits(w, h)) {
			pool[i].owner = owner;
			pool[i].serial = serial;
			pool[i].row = heldRow;
			pool[i].order = acquisitions;
			acquisitions = acquisitions + 1;
			return pool[i].target;
		}
	}
	const target: RenderTarget = RenderTarget.allocate(w, h, PixelFormat.Rgba8, true);
	pool.push({ target: target, owner: owner, serial: serial, row: heldRow, order: acquisitions });
	acquisitions = acquisitions + 1;
	return target;
}
