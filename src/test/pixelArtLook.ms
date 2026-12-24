import { PixelArtLook } from "../void3d/pixelArtRenderer";

export function look(): PixelArtLook {
	return {
		background: { x: 0.0, y: 0.0, z: 0.0, w: 0.0 },
		outline: {
			depthThreshold: 0.006, normalThreshold: 0.6, depthShade: 0.55, normalShade: 1.35,
		},
		fog: { start: 0.5, end: 0.8, strength: 0.85, color: { x: 0.02, y: 0.02, z: 0.07, w: 0.0 } },
		saturation: 0.0,
	};
}
