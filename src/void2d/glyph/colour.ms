when (voidColourEmoji) {
	export {
		ColourOpened,
		colourFaceGlyphIndex,
		colourInfo,
		colourOpen,
		colourRegister,
	} from "./colour/faces";
	export {
		void2dGlyphColourBox,
		void2dGlyphColourBuilt,
		void2dGlyphColourFace,
		void2dGlyphColourLayerCount,
		void2dGlyphColourLayerGlyph,
		void2dGlyphColourLayerRgba,
		void2dGlyphColourRasterize,
	} from "./colour/tiles";
} else {
	export {
		void2dGlyphColourBox,
		void2dGlyphColourBuilt,
		void2dGlyphColourFace,
		void2dGlyphColourLayerCount,
		void2dGlyphColourLayerGlyph,
		void2dGlyphColourLayerRgba,
		void2dGlyphColourRasterize,
	} from "./colour/absent";
}
