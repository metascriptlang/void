import { Vec2f, Vec4f, abs, cos, floor, max, min, select, sin, sqrt } from "../../shader/std";
import { floorMod } from "./pattern";
import { roundedRectDistance } from "./shapes";

// The underline's signed distance: shape.x the thickness, shape.y the pattern (1 wavy, 2 dotted,
// 3 dashed, else the straight bar filling the quad), shape.z the quad's x on its line and shape.w
// the cell a dotted or dashed pattern repeats in, or the unrounded thickness a wave is sized by.
export function underlineDistance(p: Vec2f, half: Vec2f, shape: Vec4f, aa: float32): float32 {
	const thickness = shape.x;
	const pattern = (shape.y + 0.5) as int32;
	if (pattern == 1) {
		const height = half.y * 2.0;
		const frequency = 6.283185307179586 * shape.w / height;
		const amplitude = shape.w * 0.8 / height;
		const phase = ((p.x + half.x + shape.z) / height) * frequency;
		const slope = cos(phase) * amplitude * frequency;
		const distance = (p.y / height - sin(phase) * amplitude) * height /
			sqrt(1.0 + slope * slope);
		return abs(distance) - thickness * 0.5;
	}
	const bar = roundedRectDistance(p, half, 0.0);
	const cell = shape.w;
	if (pattern < 2 || cell <= 0.0) {
		return bar;
	}
	const u = floorMod(p.x + half.x + shape.z, cell);
	const dotted = dotDistance(u, cell, thickness, aa);
	return max(bar, select(dashDistance(u, cell, aa), dotted, pattern == 2));
}

// Ghostty's underline_dotted (font/sprite/draw/special.zig:61-90): dots max(thickness, 3 px)
// wide, half the cell's room or at least one, the rest of the cell shared out as gaps.
export function dotDistance(u: float32, cell: float32, thickness: float32, aa: float32): float32 {
	const dot = max(thickness, 3.0 * aa);
	const count = max(floor(cell / dot * 0.5), 1.0);
	const pitch = cell / count;
	const v = floorMod(u, pitch);
	return min(max(-v, v - dot), pitch - v);
}

// Ghostty's underline_dashed (special.zig:92-117): a dash of a third of the cell and a pixel,
// a gap as long, and the rest of the cell dashed, so a run of cells reads as long dashes.
export function dashDistance(u: float32, cell: float32, aa: float32): float32 {
	const dash = cell / 3.0 + aa;
	return min(max(-u, u - dash), max(2.0 * dash - u, u - cell));
}
