import { Vec4 } from "../../src/math/math3d";
import { PixelArtLook, PixelArtSettings } from "../../src/void3d/pixelArtRenderer";

export function nativeSettings(height: int32): PixelArtSettings {
	return { ...PixelArtSettings.full(), lowResShortSide: height, postPass: false };
}

export function plainLook(background: Vec4): PixelArtLook {
	return {
		background: background,
		outline: {
			depthThreshold: 0.006, normalThreshold: 0.6, depthShade: 0.55, normalShade: 1.35,
		},
		fog: { start: 0.0, end: 1.0, strength: 0.0, color: background },
		saturation: 0.0,
	};
}
