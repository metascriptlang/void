when (voidColourEmoji) {
	export {
		ColourOpened,
		colourFaceGlyphIndex,
		colourInfo,
		colourOpen,
		colourRegister,
	} from "./colour/faces";
	export {
		void2dGlyphColourBuilt,
		void2dGlyphColourFace,
		void2dGlyphColourLayerCount,
		void2dGlyphColourLayerGlyph,
		void2dGlyphColourLayerRgba,
	} from "./colour/tiles";
} else {
	export {
		void2dGlyphColourBuilt,
		void2dGlyphColourFace,
		void2dGlyphColourLayerCount,
		void2dGlyphColourLayerGlyph,
		void2dGlyphColourLayerRgba,
	} from "./colour/absent";
}

when (emcc || js) {
	export { void2dGlyphColourBox, void2dGlyphColourRasterize } from "./colour/browser";
} else when (voidColourEmoji) {
	export { void2dGlyphColourBox, void2dGlyphColourRasterize } from "./colour/tiles";
} else {
	export { void2dGlyphColourBox, void2dGlyphColourRasterize } from "./colour/absent";
}
