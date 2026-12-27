export { needSlots, putBox } from "./spans";
export {
	validFace,
	isSynthetic,
	glyphFaceBytes,
	glyphShape,
	void2dGlyphAdvance,
	void2dGlyphColourOnly,
	void2dGlyphEmbolden,
	void2dGlyphFaceIsPlatform,
	void2dGlyphFaceMetrics,
	void2dGlyphIndex,
	void2dGlyphKern,
	void2dGlyphLookups,
	void2dGlyphScale,
} from "./faces/lookup";
export { void2dGlyphDecoration, void2dGlyphFaceHeights } from "./faces/heights";
export { void2dGlyphFaceLoad } from "./faces/load";
export { void2dGlyphFaceSynthetic } from "./faces/derived";
export { void2dGlyphBox, void2dGlyphTileBox } from "./faces/boxes";

when (voidSprites) {
	export { void2dGlyphFaceSprite } from "./faces/derived";
	export {
		SpriteRows,
		spriteInk,
		void2dGlyphFaceIsSprite,
		void2dGlyphSpriteCell,
	} from "./faces/sprites";
}

when (c && (macos || ios || emcc)) {
	export { void2dGlyphFacePlatform } from "./faces/derived";
}

when (emcc || js) {
	export { void2dGlyphFaceBrowser } from "./faces/load";
	export { void2dGlyphBrowserEmoji, void2dGlyphFaceIsBrowserEmoji } from "./faces/lookup";
}
