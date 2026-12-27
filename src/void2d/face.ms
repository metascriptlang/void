export { SfntError, SfntSequence } from "./sfnt";
export {
	FaceSummary,
	FaceBytesError,
	holdFaceBytes,
	peekFace,
	peekFaceBytes,
	summaryCovers,
	summarySequence,
	faceSummariesRead,
} from "./face/summary";
export {
	FaceError,
	loadFace,
	syntheticFace,
	platformFacesBuilt,
	isPlatformFace,
	isSpriteFace,
} from "./face/load";
export {
	FaceMetrics,
	DecorationMetrics,
	FaceHeights,
	glyphLookups,
	glyphIndex,
	glyphAdvance,
	glyphScale,
	glyphEmbolden,
	glyphKern,
	faceMetrics,
	decorationMetrics,
	faceHeights,
} from "./face/metrics";
export { glyphInkBox } from "./face/inkBox";
export {
	ColourGlyph,
	ColourTileBox,
	colourBuilt,
	hasColourTables,
	drawsInColour,
	isColourOnly,
	colourTileBox,
	colourRasterize,
	colourLayerCount,
	colourLayerGlyph,
	colourLayerRgba,
	pageTexel,
} from "./face/colour";

when (voidSprites) {
	export { spriteFace, SpriteCell, spriteCell } from "./face/load";
}

when (c && (macos || ios)) {
	export { platformFace } from "./face/load";
}

when (emcc || js) {
	export { browserFace, openBrowserEmojiFace } from "./face/load";
	export { void2dGlyphBrowserEmoji as browserEmojiGlyph } from "./glyph";
	export { void2dGlyphFaceIsBrowserEmoji as isBrowserEmojiFace } from "./glyph";
}
