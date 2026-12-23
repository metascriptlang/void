import { GlyphBox } from "../trueType/fontInfo";

export function needSlots(op: string, count: int64, need: int32): void {
	if (count >= (need as int64)) {
		return;
	}
	throw new Error(
		`void2d: ${op} writes ${need} values into a span of ${count}`,
	);
}

export function putBox(out: Span<int32>, box: GlyphBox): void {
	out[0] = box.x0;
	out[1] = box.y0;
	out[2] = box.x1;
	out[3] = box.y1;
}
