export {
	Buf,
	FontInfo,
	GlyphBox,
	Vertex,
	VERTEX_CUBIC,
	VERTEX_CURVE,
	VERTEX_LINE,
	VERTEX_MOVE,
	asInt32,
	findTable,
	i16At,
	i32At,
	newBuf,
	u16At,
	u32At,
	u8At,
	truncInt,
	wrapInt16,
} from "./trueType/fontInfo";
export { getFontOffsetForIndex, initFont } from "./trueType/initFont";
export { findGlyphIndex } from "./trueType/glyphIndex";
export { getGlyphShape, getGlyphBox } from "./trueType/glyphShape";
export {
	HMetrics,
	VMetrics,
	getGlyphHMetrics,
	getFontVMetrics,
	scaleForMappingEmToPixels,
	unitsPerEm,
	getGlyphKernInfoAdvance,
} from "./trueType/metrics";
export { getCoverageIndex, getGlyphClass } from "./trueType/coverage";
