import { Vec3, vec3 } from "../math/math3d";
import { splitSumAnalytic } from "../void3d/pbrEnvironment";

export const POSITION: Vec3 = vec3(0.5, 0.5, 0.5);
export const CAMERA: Vec3 = vec3(0.5, 0.0, 2.0);

// Lighting.hx:78-99 for one channel on float64, written apart from shader3d.ms.
export function ambientChannel(
	albedo: float32, sky: float32, metalness: float32, roughness: float32, occlusion: float32,
	dielectric: float32 = 0.04,
): float32 {
	const toCamera: Vec3 = vec3(
		CAMERA.x - POSITION.x,
		CAMERA.y - POSITION.y,
		CAMERA.z - POSITION.z,
	);
	const nv: float64 = toCamera.z / Math.sqrt(toCamera.dot(toCamera));
	const weight: float64 = Math.pow(2.0, (-5.55473 * nv - 6.98316) * nv);
	const f0: float64 = (dielectric * (1.0 - metalness) + albedo * metalness) as float64;
	const gloss: float64 = (1.0 - roughness) as float64;
	const fresnel: float64 = f0 + (Math.max(gloss, f0) - f0) * weight;
	const response = splitSumAnalytic(roughness, nv as float32);
	if (!response.ok) { unreachable; }
	const reflected: float64 = fresnel * response.value.scale + response.value.bias;
	return (
		sky * (albedo * (1.0 - metalness) * (1.0 - fresnel) + reflected) * occlusion
	) as float32;
}
