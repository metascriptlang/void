import {
	Vec2f,
	Vec3f,
	Vec4f,
	dot,
	exp2,
	max,
	min,
	mix,
	normalize,
	reflect,
	textureSampleLevel,
	vec2f,
	vec3f,
} from "../../shader/std";
import { LitBindings } from "./bindings";

// Bevy pbr_lighting.wesl:527-538, the analytic split sum standing in for Heaps' irrLut: the
// scale and bias of F0 in the specular response.
export function splitSum(roughness: float32, nv: float32): Vec2f {
	const rx = 1.0 - roughness;
	const ry = 0.0425 - 0.0275 * roughness;
	const a004 = min(rx * rx, exp2(-9.28 * nv)) * rx + ry;
	return max(
		vec2f(-1.04 * a004 + 1.04 - 0.572 * roughness, 1.04 * a004 - 0.04 + 0.022 * roughness),
		vec2f(0.00005),
	);
}

// Renderer.hx:716 irrRotation turned about this frame's up axis, Heaps' z.
function envTurned(d: Vec3f, turn: Vec4f): Vec3f {
	return vec3f(d.x * turn.z - d.z * turn.w, d.y, d.x * turn.w + d.z * turn.z);
}

// h3d.shader.pbr.Indirect without the sky and emissive terms (Lighting.hx:85-99): `irradiance`
// falls about the normal, `radiance` comes along the reflection.
export function pbrIndirectLight(
	albedo: Vec3f,
	metalness: float32,
	dielectric: Vec3f,
	roughness: float32,
	nv: float32,
	irradiance: Vec3f,
	radiance: Vec3f,
): Vec3f {
	const f0 = mix(dielectric, albedo, metalness);
	const fresnel =
		f0 + (max(vec3f(1.0 - roughness), f0) - f0) * exp2((-5.55473 * nv - 6.98316) * nv);
	const lut = splitSum(roughness, nv);
	return irradiance * albedo * (1.0 - metalness) * (1.0 - fresnel) +
		radiance * (fresnel * lut.x + lut.y);
}

// The flat ambient as an environment of one colour, so a metal reflects it.
export function pbrAmbient(
	albedo: Vec3f,
	metalness: float32,
	dielectric: Vec3f,
	roughness: float32,
	normal: Vec3f,
	view: Vec3f,
	ambient: Vec3f,
	occlusion: float32,
): Vec3f {
	const nv = max(dot(normalize(normal), normalize(view)), 0.0);
	return pbrIndirectLight(albedo, metalness, dielectric, roughness, nv, ambient, ambient) *
		occlusion;
}

// pbrIndirectLight under an environment: the baked irradiance and the specular cube at
// roughness * irrSpecularLevels, both turned, times irrPower and the occlusion. envParams holds
// irrPower, irrSpecularLevels and the turn's cosine and sine.
export function pbrEnvironmentLight(
	albedo: Vec3f,
	metalness: float32,
	dielectric: Vec3f,
	roughness: float32,
	normal: Vec3f,
	view: Vec3f,
	occlusion: float32,
	b: LitBindings,
): Vec3f {
	const n = normalize(normal);
	const v = normalize(view);
	const nv = max(dot(n, v), 0.0);
	const turn = b.frameParams.envParams;
	const irradiance = textureSampleLevel(b.envDiffuse, b.envSampler, envTurned(n, turn), 0.0).rgb;
	const radiance = textureSampleLevel(b.envSpecular, b.envSampler,
		envTurned(reflect(-v, n), turn), roughness * turn.y).rgb;
	return pbrIndirectLight(albedo, metalness, dielectric, roughness, nv, irradiance, radiance) *
		(turn.x * occlusion);
}
