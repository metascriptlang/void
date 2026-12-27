// The levels of a depth pyramid (kernels.ms PyramidCell) and the view it was seen from: what every
// build has of it.
import { BufferId, NO_BUFFER } from "../../gpu/handles";
import { Mat4x4f, Vec4f, mat4x4f, vec4f } from "../../shader/std";
import { stop } from "../stop";
import { PYRAMID_LEVELS, PyramidParams } from "./kernels";

// `levels[k]` is level k's width, height and first cell. `toClip` and `sign` are of the frame whose
// depth it holds, `generation` the context's that built it, 0 while it holds none.
export interface DepthPyramid {
	cells: BufferId;
	capacity: int32;
	levels: Vec<Vec4f>;
	width: int32;
	height: int32;
	toClip: Mat4x4f;
	sign: float32;
	generation: int32;
}

const NO_VIEW_YET: Mat4x4f = mat4x4f(
	vec4f(0.0, 0.0, 0.0, 0.0), vec4f(0.0, 0.0, 0.0, 0.0), vec4f(0.0, 0.0, 0.0, 0.0),
	vec4f(0.0, 0.0, 0.0, 0.0),
);

export function empty(this typeof DepthPyramid): DepthPyramid {
	return {
		cells: NO_BUFFER, capacity: 0, levels: [], width: 0, height: 0, toClip: NO_VIEW_YET,
		sign: 1.0, generation: 0,
	};
}

function floorPowerOfTwo(side: int32): int32 {
	let power: int32 = 1;
	while (power * 2 <= side) { power = power * 2; }
	return power;
}

// The levels of a `width` by `height` depth: the finest has sides that are powers of two, no longer
// than the depth's, and each next half of the last down to one cell.
export function pyramidLevels(width: int32, height: int32): Vec<Vec4f> {
	let levels: Vec<Vec4f> = [];
	let across: int32 = floorPowerOfTwo(width);
	let down: int32 = floorPowerOfTwo(height);
	let first: int32 = 0;
	while (true) {
		levels.push(vec4f(across as float32, down as float32, first as float32, 0.0));
		if (across == 1 && down == 1) { break; }
		first = first + across * down;
		across = Math.max(across / 2, 1);
		down = Math.max(down / 2, 1);
	}
	if ((levels.length as int32) > PYRAMID_LEVELS) {
		stop(`a depth of ${width} by ${height} needs ${levels.length} levels, ` +
			`over ${PYRAMID_LEVELS}`);
	}
	return levels;
}

export function cellsOf(levels: Readonly<Vec<Vec4f>>): int32 {
	return (levels[levels.length - 1].z as int32) + 1;
}

// Of a `width` by `height` depth, read into the `finest` of its levels.
export function firstParams(
	width: int32, height: int32, finest: Vec4f, sign: float32,
): PyramidParams {
	return {
		read: vec4f(width as float32, height as float32, powerOf(finest.x), powerOf(finest.y)),
		write: written(finest, sign),
	};
}

function powerOf(side: float32): float32 {
	let power: float32 = 0.0;
	let reach: float32 = 1.0;
	while (reach < side) {
		reach = reach * 2.0;
		power = power + 1.0;
	}
	return power;
}

export function written(level: Vec4f, sign: float32): Vec4f {
	return vec4f(level.x, level.y, level.z, sign);
}
