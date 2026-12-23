when (voidSdfText) {
	export {
		void2dGlyphSdfBox,
		void2dGlyphSdfGenerations,
		void2dGlyphSdfRasterize,
		void2dGlyphSdfStbDiff,
	} from "./distanceText/sdf";
}

when (voidTextOutline) {
	export {
		void2dGlyphOutlineBox,
		void2dGlyphOutlineGenerations,
		void2dGlyphOutlineRasterize,
	} from "./distanceText/outline";
}

when (voidSdfText && voidTextOutline) {
	export {
		void2dGlyphSdfOutlineBox,
		void2dGlyphSdfOutlineRasterize,
	} from "./distanceText/sdfOutline";
}
