import { Vec4 } from "../math/math3d";
import { NO_MAP, PHYSICAL_MAPS } from "./gltfPhysical";
import type { GltfPhysical, GltfTextureTransform } from "./gltfPhysical";

// physicalParams.ms PhysicalParams, in its order. `flags` are the stock block's (gpu3d.ms faceOf).
export function writePhysicalParams(physical: Readonly<GltfPhysical>, flags: float32, out: Span<float32>): void {
	const base: Vec4 = physical.baseColor;
	put(out, 0, base.x, base.y, base.z, base.w);
	put(out, 1, physical.metallic, physical.roughness, physical.occlusionStrength, physical.alphaCutoff);
	const glow: float32 = physical.emissiveStrength;
	put(out, 2, physical.emissive.x * glow, physical.emissive.y * glow, physical.emissive.z * glow,
		physical.normalScale);
	const tint = physical.specularColor;
	put(out, 3, tint.x, tint.y, tint.z, physical.specular);
	put(out, 4, physical.clearcoat, physical.clearcoatRoughness, physical.clearcoatNormalScale, physical.ior);
	const sheen = physical.sheenColor;
	put(out, 5, sheen.x, sheen.y, sheen.z, physical.sheenRoughness);
	put(out, 6, physical.iridescence, physical.iridescenceIor, physical.iridescenceThinnest,
		physical.iridescenceThickest);
	const distance: float32 = physical.attenuationDistance;
	put(out, 7, physical.transmits ? physical.transmission : 0.0, physical.thickness, physical.dispersion,
		distance > 0.0 ? 1.0 / distance : 0.0);
	const kept = physical.attenuationColor;
	put(out, 8, kept.x, kept.y, kept.z, physical.retroreflectivity);
	const turn: float32 = physical.anisotropyRotation;
	put(out, 9, (Math.cos(turn) as float32) * physical.anisotropy,
		(Math.sin(turn) as float32) * physical.anisotropy, physical.diffuseTransmission, flags);
	const through = physical.diffuseTransmissionColor;
	put(out, 10, through.x, through.y, through.z, 0.0);
	for (let role = 0; role < physical.roles.length; role++) {
		out[44 + role] = physical.roles[role] == NO_MAP ? 0.0 : (physical.roles[role] + 1) as float32;
	}
	for (let map = 0; map < PHYSICAL_MAPS; map++) {
		const at: int32 = 16 + map * 2;
		if (map >= physical.maps.length) {
			put(out, at, 1.0, 0.0, 0.0, 1.0);
			put(out, at + 1, 0.0, 0.0, 0.0, 0.0);
			continue;
		}
		const move: GltfTextureTransform = physical.maps[map].transform;
		const c: float32 = Math.cos(move.rotation) as float32;
		const s: float32 = Math.sin(move.rotation) as float32;
		put(out, at, c * move.scaleU, -s * move.scaleU, s * move.scaleV, c * move.scaleV);
		put(out, at + 1, move.offsetU, move.offsetV, physical.maps[map].uvSet as float32, 0.0);
	}
}

function put(out: Span<float32>, row: int32, x: float32, y: float32, z: float32, w: float32): void {
	const at: int32 = row * 4;
	out[at] = x;
	out[at + 1] = y;
	out[at + 2] = z;
	out[at + 3] = w;
}
