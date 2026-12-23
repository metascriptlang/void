import { unitDraw } from "../curve";
import { Vec3f, Vec4f, ceil, floor, fract, saturate, vec2i, vec2u, vec3f } from "../../shader/std";
import { DRAW_FLIP, DRAW_ROW } from "./draws";

// Where `v` lies in [low, high], from 0 to 1.
export function within(low: float32, high: float32, v: float32): float32 {
	return saturate((v - low) / (high - low));
}

// -1 for the share `proportion` of particles that main.flipRotation turns the other way.
export function rotationSign(seed: uint32, proportion: float32): float32 {
	return unitDraw(seed, DRAW_FLIP) < proportion ? -1.0 : 1.0;
}

// The Euler angles after `dt` at `spin` radians a second, each angle integrated on its own as
// Unity's AngularEulerIntegration.cs does (@09e812d).
export function turned(rotation: Vec3f, spin: Vec3f, sign: float32, dt: float32): Vec3f {
	return vec3f(
		rotation.x + spin.x * sign * dt, rotation.y + spin.y * sign * dt,
		rotation.z + spin.z * sign * dt,
	);
}

// The Texture Sheet Animation module: `mode` is (TextureSheetTimeMode's number, cycles, frames a
// second, 1 when one row plays or 0); `tiles` is (across, down, the row or -1 for one drawn per
// particle, 0); `speeds` is the range Speed mode reads, zw unused.
export struct SheetRows {
	mode: Vec4f;
	tiles: Vec4f;
	speeds: Vec4f;
}

// Where frameOverTime is read at normalized age `tN` of `cycles` cycles.
export function sheetTime(tN: float32, cycles: float32): float32 {
	return tN >= 1.0 ? 1.0 : fract(tN * cycles);
}

// a % b of whole numbers. Not a - floor(a / b) * b: a graphics card divides by a rounded
// reciprocal, and a Radeon makes 12 / 12 less than 1.
export function wrapped(a: float32, b: float32): float32 {
	const whole = vec2u(vec2i(a as int32, b as int32));
	return (whole.x % whole.y) as float32;
}

// The frame `seed` shows: `overTime` is frameOverTime at sheetTime, `start` startFrame, both
// fractions of the frames that play. A frame starts just after its boundary: tN 1/16 of a 16-frame
// sheet is still frame 0 (tests/unity/goldens/texture_sheet_4x4_wholesheet).
export function sheetFrame(
	sheet: SheetRows, seed: uint32, overTime: float32, start: float32, age: float32, speed: float32,
): float32 {
	const oneRow: boolean = sheet.mode.w == 1.0;
	const frames: float32 = oneRow ? sheet.tiles.x : sheet.tiles.x * sheet.tiles.y;
	let progress: float32 = overTime;
	if (sheet.mode.x == 1.0) { progress = within(sheet.speeds.x, sheet.speeds.y, speed); }
	if (sheet.mode.x == 2.0) { progress = fract(age * sheet.mode.z / frames); }
	let index: float32 = ceil((start + progress) * frames) - 1.0;
	if (index >= frames) { index = wrapped(index, frames); }
	if (index < 0.0) { index = 0.0; }
	if (!oneRow) { return index; }
	const row: float32 = sheet.tiles.z < 0.0
		? floor(unitDraw(seed, DRAW_ROW) * sheet.tiles.y) : sheet.tiles.z;
	return index + row * sheet.tiles.x;
}
