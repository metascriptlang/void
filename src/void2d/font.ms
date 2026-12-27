export { FontId, DEFAULT_FONT } from "./textStyle";
export {
	FontStyle,
	SizeAdjust,
	FontFeature,
	Font,
	FaceQuery,
	FaceCandidate,
	FaceResolver,
	FontError,
	Presentation,
	CodepointFace,
} from "./font/types";
export { fontResolutionEpoch } from "./font/resolutions";
export {
	DEFAULT_FONT_FAMILY,
	registerFace,
	registerFaceBytes,
	defaultFontBytes,
	addFontBytes,
	addFont,
	awaitedFont,
	fontArrived,
	isFontFace,
	fontFace,
	fontFeatures,
	fontKerns,
	defaultFaceLoads,
} from "./font/registry";
export { resolveFont } from "./font/resolveFont";
export { addFallbackFont, fallbackFacesLoaded } from "./font/fallbacks";
export { setFaceResolver, faceDiscoveryAsks } from "./font/discovery";
export {
	fallbackProbes,
	faceSlotFor,
	codepointFaceFor,
	codepointFace,
	faceForCodepoint,
} from "./font/codepointFaces";

when (voidSprites) {
	export { spriteCellFor } from "./font/spriteFaces";
}

when (emcc || js) {
	export { browserEmojiFace } from "./font/browserFallback";
}
