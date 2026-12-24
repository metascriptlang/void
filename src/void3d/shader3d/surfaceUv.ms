import {
	Vec2f,
	Vec4f,
	abs,
	floor,
	fract,
	mat2x2f,
	min,
	sin,
	trunc,
	vec2f,
	vec2i,
	vec2u,
	vec4f,
} from "../../shader/std";

// h3d.shader.UVDelta's transform as Bevy's uv_transform (an Affine2), then UVScroll's
// `uvSpeed * global.time`.
export function movedUv(uv: Vec2f, matrix: Vec4f, motion: Vec4f, time: float32): Vec2f {
	return mat2x2f(matrix.xy, matrix.zw) * uv + motion.xy + motion.zw * time;
}

// h3d.shader.SinusDeform on the moved UV, `deform` holding its speed, frequency and amplitude in
// x, y and z (gpu3d.ms MOVING_SINUS_*).
export function sinusUv(uv: Vec2f, deform: Vec4f, time: float32): Vec2f {
	return vec2f(uv.x + sin(uv.y * deform.y + time * deform.x) * deform.z, uv.y);
}

// h3d.shader.AnimatedTexture over `uv`: the frame `grid.w` frames a second after `play.x`, from
// frame `play.y`, looped over `grid.z` frames when `play.z` is 1, else held on the last, read
// from a `grid.x` by `grid.y` grid; xy is that frame's UV and zw the next frame's.
export function flipbookUvs(uv: Vec2f, grid: Vec4f, play: Vec4f, time: float32): Vec4f {
	const cell = uv / grid.xy;
	const cells = flipbookCells(grid, play, time);
	return vec4f(cell + cells.xy, cell + cells.zw);
}

export function flipbookCells(grid: Vec4f, play: Vec4f, time: float32): Vec4f {
	const frame = floor((time - play.x) * grid.w + trunc(play.y));
	const at = play.z == 1.0 ? wholeMod(frame, grid.z) : min(frame, grid.z - 1.0);
	const next = play.z == 1.0 ? wholeMod(frame + 1.0, grid.z) : min(frame + 1.0, grid.z - 1.0);
	return vec4f(sheetCell(at, grid.x) / grid.xy, sheetCell(next, grid.x) / grid.xy);
}

// The quotient and the remainder of whole numbers, `a` from 0 up. Not a floor of a float quotient:
// a graphics card divides by a rounded reciprocal, and a Radeon makes 12 / 12 less than 1.
function wholeDivide(a: float32, b: float32): Vec2f {
	const whole = vec2u(vec2i(a as int32, b as int32));
	return vec2f((whole.x / whole.y) as float32, (whole.x % whole.y) as float32);
}

function wholeMod(a: float32, b: float32): float32 {
	return a < 0.0 ? b - 1.0 - wholeDivide(-1.0 - a, b).y : wholeDivide(a, b).y;
}

function sheetCell(frame: float32, columns: float32): Vec2f {
	const row = wholeDivide(abs(frame), columns).x;
	return vec2f(wholeMod(frame, columns), frame < 0.0 ? -row : row);
}

// How far AnimatedTexture's blendBetweenFrames mixes the next frame in: the elapsed fraction of
// the current frame when `play.w` is 1, else 0.
export function flipbookBlend(grid: Vec4f, play: Vec4f, time: float32): float32 {
	return play.w == 1.0 ? fract((time - play.x) * grid.w + trunc(play.y)) : 0.0;
}

// The back texture is read on back faces through its own transform.
export function backUv(uv: Vec2f, matrix: Vec4f, offset: Vec4f): Vec2f {
	return mat2x2f(matrix.xy, matrix.zw) * uv + offset.xy;
}
