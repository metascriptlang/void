// The slopes a fragment asks for (WebGPU 14.5, coarse derivatives): the 2x2 pixels a GPU shades
// together. A fragment is first run at the quad's first pixel, the one right of it and the one below, and the
// values it asks about are kept in the order it asks; a run for a colour asks in the same order.
import { GPUCpuStage } from "../types.ms";

const LANES = 3;

// What the runs at the first pixel, the one right of it and the one below asked about.
const first: float32[] = [];
const right: float32[] = [];
const below: float32[] = [];

export enum QuadRun {
	// Nothing asks for slopes, so none are kept.
	None,
	First,
	Right,
	Below,
	Colour,
}

let run: QuadRun = QuadRun.None;
let asked = 0;

export function startRun(stage: GPUCpuStage, next: QuadRun): void {
	run = next;
	asked = 0;
	stage.helps = next != QuadRun.None && next != QuadRun.Colour;
}

function put(kept: float32[], a: float32, b: float32, c: float32): void {
	const at = asked * LANES;
	while (kept.length < at + LANES) {
		kept.push(0.0);
	}
	kept[at] = a;
	kept[at + 1] = b;
	kept[at + 2] = c;
}

// Whether the quad's three places of this ask are known, at threeAt.
export function askPlace(a: float32, b: float32, c: float32): boolean {
	match (run) {
		QuadRun.None => {
			return false;
		},
		QuadRun.First => put(first, a, b, c),
		QuadRun.Right => put(right, a, b, c),
		QuadRun.Below => put(below, a, b, c),
		QuadRun.Colour => {
		},
	};
	asked += 1;
	return (
		run == QuadRun.Colour &&
		asked * LANES <= Math.min(first.length, Math.min(right.length, below.length))
	);
}

// Lane `lane` of the last ask, at the quad's first pixel, the one right of it or the one below.
export function askedAt(pixel: int32, lane: int32): float32 {
	const at = (asked - 1) * LANES + lane;
	return pixel == 0 ? first[at] : pixel == 1 ? right[at] : below[at];
}

function slope(value: float32, pixel: int32): float32 {
	return askPlace(value, 0.0, 0.0) ? askedAt(pixel, 0) - askedAt(0, 0) : 0.0;
}

export function slopeX(_stage: GPUCpuStage, value: float32): float32 {
	return slope(value, 1);
}

export function slopeY(_stage: GPUCpuStage, value: float32): float32 {
	return slope(value, 2);
}
