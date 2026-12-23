import { truncInt } from "../../trueType/fontInfo";
import { SDF_OK, state } from "../state";
import { drawField, measureField } from "./field";

function reachOf(biasTexels: float32): int32 {
	return truncInt(Math.ceil(biasTexels as float64)) + 2;
}

export function void2dGlyphSdfOutlineBox(
	face: int32,
	glyph: int32,
	biasTexels: float32,
	out: Span<int32>,
): void {
	measureField(
		"void2dGlyphSdfOutlineBox",
		face,
		glyph,
		reachOf(biasTexels),
		out,
	);
}

export function void2dGlyphSdfOutlineRasterize(
	face: int32,
	glyph: int32,
	biasTexels: float32,
	page: int32,
	x: int32,
	y: int32,
	w: int32,
	h: int32,
): int32 {
	const fault = drawField(
		"SDF outline",
		face,
		glyph,
		reachOf(biasTexels),
		biasTexels,
		page,
		x,
		y,
		w,
		h,
	);
	if (fault == SDF_OK) {
		state.outlineGenerations++;
	}
	return fault;
}
