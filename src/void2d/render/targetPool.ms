import { NO_NODE_2D } from "../node";
import { DrawContext2D, currentContext, contextSerial } from "../displayList";
import { RenderTarget } from "../../gpu/target";
import { PixelFormat, contextGeneration } from "../../gpu/door";

let poolTargets: Vec<RenderTarget> = [];
let poolOwner: Vec<int32> = [];
let poolSerial: Vec<int32> = [];
let poolRow: Vec<int32> = [];
let poolSeq: Vec<int32> = [];
let poolClock: int32 = 0;
let heldRow: int32 = NO_NODE_2D;
let adoptFrom: int32 = -1;
let adoptSerial: int32 = 0;
let adoptMissed: boolean = false;

export function acquireFrameTarget(w: int32, h: int32): RenderTarget { return acquireTarget(w, h); }

export function renderTargetsAlive(): int32 { return poolTargets.length as int32; }

export function closeContextTargets(id: int32): void {
	let i: int32 = 0;
	while (i < (poolTargets.length as int32)) {
		if (poolOwner[i] != id) {
			i = i + 1;
			continue;
		}
		poolTargets[i].close();
		const last: int32 = (poolTargets.length as int32) - 1;
		poolTargets[i] = poolTargets[last];
		poolOwner[i] = poolOwner[last];
		poolSerial[i] = poolSerial[last];
		poolRow[i] = poolRow[last];
		poolSeq[i] = poolSeq[last];
		poolTargets.pop();
		poolOwner.pop();
		poolSerial.pop();
		poolRow.pop();
		poolSeq.pop();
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
	for (let i: int32 = 0; i < (poolTargets.length as int32); i++) {
		if (poolTargets[i].generation == generation) { continue; }
		poolTargets[i].resize(poolTargets[i].width, poolTargets[i].height);
	}
}

function oldestHeld(): int32 {
	let best: int32 = -1;
	for (let i: int32 = 0; i < (poolTargets.length as int32); i++) {
		if (poolOwner[i] != adoptFrom || poolSerial[i] != adoptSerial) { continue; }
		if (poolRow[i] == heldRow && (best < 0 || poolSeq[i] < poolSeq[best])) { best = i; }
	}
	return best;
}

export function acquireTarget(w: int32, h: int32): RenderTarget {
	adoptPoolContext();
	const owner: DrawContext2D = currentContext();
	if (adoptFrom >= 0) {
		const held: int32 = oldestHeld();
		if (held >= 0 && poolTargets[held].width == w && poolTargets[held].height == h) {
			poolOwner[held] = owner.id;
			poolSerial[held] = contextSerial(owner.id);
			return poolTargets[held];
		}
		adoptMissed = true;
	}
	for (let i: int32 = 0; i < (poolTargets.length as int32); i++) {
		const free: boolean = contextSerial(poolOwner[i]) != poolSerial[i];
		if (free && poolTargets[i].width == w && poolTargets[i].height == h) {
			poolOwner[i] = owner.id;
			poolSerial[i] = contextSerial(owner.id);
			poolRow[i] = heldRow;
			poolSeq[i] = poolClock;
			poolClock = poolClock + 1;
			return poolTargets[i];
		}
	}
	const target: RenderTarget = RenderTarget.allocate(w, h, PixelFormat.Rgba8, true);
	poolTargets.push(target);
	poolOwner.push(owner.id);
	poolSerial.push(contextSerial(owner.id));
	poolRow.push(heldRow);
	poolSeq.push(poolClock);
	poolClock = poolClock + 1;
	return target;
}
