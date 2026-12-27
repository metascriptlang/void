export { AtlasError, transientRefusal } from "./glyphAtlas/errors";
export {
	GLYPH_GUTTER,
	GLYPH_PAGE_SIZE,
	GlyphPage,
	GlyphPageHandle,
	NO_GLYPH_PAGE,
	NO_GLYPH_PAGE_HANDLE,
	PageKind,
	GlyphTile,
	GlyphAtlas,
	create,
	dispose,
	tile,
	tileSlots,
} from "./glyphAtlas/atlas";
export {
	ensurePage,
	pageCount,
	pageKind,
	pageHandle,
	markDrawn,
	takePageUpload,
	pagesOfKind,
	occupancy,
	bytesOfKind,
	residentBytes,
} from "./glyphAtlas/pages";
export { beginFrame } from "./glyphAtlas/alone";
export { release } from "./glyphAtlas/tiles";
export { discard } from "./glyphAtlas/slots";
export {
	SUBPIXEL_VARIANTS,
	PixelPlacement,
	quantizeX,
	snapBaseline,
	SIZE_QUANTA_MAX,
	OUTLINE_LANE_MAX,
	COVERAGE_OUTLINE_PER_PX,
	SDF_OUTLINE_PER_TEXEL,
	GlyphKey,
	sizeQuanta,
	fitsKey,
	packed,
	cached,
	retainKey,
	acquire,
} from "./glyphAtlas/acquire";
export { acquireBlank } from "./glyphAtlas/blank";
export {
	maskKey,
	retainMask,
	reserveMask,
	reserveKey,
	fillMask,
	acquireMask,
} from "./glyphAtlas/mask";

when (voidTextOutline) {
	export { acquireOutline } from "./glyphAtlas/outline";
}

when (voidSdfText) {
	export { sdfRasterRefusal, sdfKey, acquireSdf } from "./glyphAtlas/sdf";
}

when (voidSdfText && voidTextOutline) {
	export { acquireSdfOutline } from "./glyphAtlas/sdfOutline";
}

when (voidColourEmoji || emcc || js) {
	export {
		colourKey,
		COLOUR_BUCKET_LIMIT,
		colourBucket,
		acquireColour,
	} from "./glyphAtlas/colour";
}
