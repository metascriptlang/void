export { colourFaceReason } from "./colourFace/reason";
export {
	COLOUR_OK,
	COLOUR_NONE,
	COLOUR_BAD_TABLE,
	COLOUR_NO_MEMORY,
	COLOUR_ABSENT,
	COLOUR_PRESENT,
	COLOUR_REFUSED,
	ColourFace,
} from "./colourFace/face";
export { ColourSfnt, colourFaceSfnt } from "./colourFace/sfnt";
export { colourFaceGlyphIndex } from "./colourFace/cmap";
export {
	COLOUR_MAX_LAYERS,
	ColourLayer,
	colourFaceHasLayers,
	colourGlyphLayers,
	colourCompose,
} from "./colourFace/colr";
export { ColourFaceOpened, colourFaceOpen } from "./colourFace/open";
export {
	COLOUR_MAX_TEXELS,
	ColourBox,
	colourGlyphBox,
	colourGlyphRender,
} from "./colourFace/render";
