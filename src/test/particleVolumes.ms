// The two volumes the particle tests read: a sphere's distance field and a field of two directions.

import { ParticleVolume } from "../particles/asset";
import { Vec3, vec3 } from "../math/math3d";
import { Vec3f, length, vec3f } from "../shader/std";

const VOLUME_TEXELS: int32 = 16;
export const VOLUME_SIDE: float32 = 4.0;

// A sphere of radius 1 about `at` in a box of side 4, as the distance field's texels hold it. Between
// texels 0.25 apart it is up to 0.02 smaller, which FIELD_TOLERANCE allows.
export const FIELD_TOLERANCE: float32 = 0.03;

export function sphereField(at: Vec3): ParticleVolume {
	let texels: float32[] = [];
	const n: float32 = VOLUME_TEXELS as float32;
	for (let z = 0; z < VOLUME_TEXELS; z++) {
		for (let y = 0; y < VOLUME_TEXELS; y++) {
			for (let x = 0; x < VOLUME_TEXELS; x++) {
				const p: Vec3f = vec3f(
					((x as float32) + 0.5) / n - 0.5, ((y as float32) + 0.5) / n - 0.5, ((z as float32) + 0.5) / n - 0.5,
				) * VOLUME_SIDE;
				texels.push((length(p) - 1.0) / VOLUME_SIDE);
				for (let c = 0; c < 3; c++) { texels.push(0.0); }
			}
		}
	}
	return {
		texture: { width: VOLUME_TEXELS, height: VOLUME_TEXELS, depth: VOLUME_TEXELS, texels }, position: at,
		rotation: vec3(0.0, 0.0, 0.0), scale: vec3(VOLUME_SIDE, VOLUME_SIDE, VOLUME_SIDE),
	};
}

// A 2x1x1 field, 0..1 texels: +x in its first half, +y in its second.
export function twoWayField(): ParticleVolume {
	return {
		texture: { width: 2, height: 1, depth: 1, texels: [1.0, 0.5, 0.5, 1.0, 0.5, 1.0, 0.5, 1.0] },
		position: vec3(0.0, 0.0, 0.0), rotation: vec3(0.0, 0.0, 0.0), scale: vec3(4.0, 4.0, 4.0),
	};
}
