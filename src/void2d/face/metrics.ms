import {
	void2dGlyphAdvance,
	void2dGlyphDecoration,
	void2dGlyphEmbolden,
	void2dGlyphFaceHeights,
	void2dGlyphFaceMetrics,
	void2dGlyphIndex,
	void2dGlyphKern,
	void2dGlyphLookups,
	void2dGlyphScale,
} from "../glyph";

export struct FaceMetrics {
	ascent: float32;
	descent: float32;
	lineGap: float32;
}

export struct DecorationMetrics {
	underlineTop: float32;
	underlineThickness: float32;
	strikethroughTop: float32;
	strikethroughThickness: float32;
}

export struct FaceHeights {
	icWidth: float32;
	exHeight: float32;
	capHeight: float32;
	icWidthEstimate: float32;
	exHeightEstimate: float32;
	capHeightEstimate: float32;
	lineHeight: float32;
}

let metricSlots: Vec<float32> = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];

export function glyphLookups(): uint32 {
	return void2dGlyphLookups();
}

export function glyphIndex(face: int32, codepoint: int32): int32 {
	return void2dGlyphIndex(face, codepoint);
}

export function glyphAdvance(face: int32, glyph: int32, sizePx: float32): float32 {
	return void2dGlyphAdvance(face, glyph, sizePx);
}

export function glyphScale(face: int32, sizePx: float32): float32 {
	return void2dGlyphScale(face, sizePx);
}

export function glyphEmbolden(face: int32, sizePx: float32): float32 {
	return void2dGlyphEmbolden(face, sizePx);
}

export function glyphKern(face: int32, left: int32, right: int32, sizePx: float32): float32 {
	return void2dGlyphKern(face, left, right, sizePx);
}

export function faceMetrics(face: int32, sizePx: float32): FaceMetrics {
	void2dGlyphFaceMetrics(face, sizePx, metricSlots);
	return { ascent: metricSlots[0], descent: metricSlots[1], lineGap: metricSlots[2] };
}

export function decorationMetrics(face: int32, sizePx: float32): DecorationMetrics {
	void2dGlyphDecoration(face, sizePx, metricSlots);
	return {
		underlineTop: metricSlots[0],
		underlineThickness: metricSlots[1],
		strikethroughTop: metricSlots[2],
		strikethroughThickness: metricSlots[3],
	};
}

export function faceHeights(face: int32): FaceHeights {
	void2dGlyphFaceHeights(face, metricSlots);
	return {
		icWidth: metricSlots[0],
		exHeight: metricSlots[1],
		capHeight: metricSlots[2],
		icWidthEstimate: metricSlots[3],
		exHeightEstimate: metricSlots[4],
		capHeightEstimate: metricSlots[5],
		lineHeight: metricSlots[6],
	};
}
