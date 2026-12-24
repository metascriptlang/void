import {
	Vec2f,
	Vec4f,
	floor,
	fract,
	mat2x2f,
	min,
	sin,
	trunc,
	vec2f,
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
	const looped = frame - grid.z * floor(frame / grid.z);
	const nextLooped = (looped + 1.0) - grid.z * floor((looped + 1.0) / grid.z);
	const at = play.z == 1.0 ? looped : min(frame, grid.z - 1.0);
	const next = play.z == 1.0 ? nextLooped : min(frame + 1.0, grid.z - 1.0);
	const atCell = vec2f(at - grid.x * floor(at / grid.x), trunc(at / grid.x)) / grid.xy;
	const nextCell = vec2f(next - grid.x * floor(next / grid.x), trunc(next / grid.x)) / grid.xy;
	return vec4f(atCell, nextCell);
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
