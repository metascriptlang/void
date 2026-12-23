import {
	Vec2f,
	Vec3f,
	Vec4f,
	cross,
	dot,
	exp2,
	max,
	mix,
	normalize,
	pow,
	reflect,
	saturate,
	textureSampleLevel,
	vec3f,
} from "../../shader/std";
import { LitBindings, splitSum, srgbToLinear } from "../shader3d";
import { squared, brightest } from "./scalars";
import { PhysicalSurface, PhysicalLight } from "./surface";
import { sheenAlbedo } from "./direct";

struct Scattering {
	single: Vec3f;
	multiple: Vec3f;
}

// computeMultiscattering.
function scatteringOf(response: Vec2f, f0: Vec3f, f90: float32): Scattering {
	const single = f0 * response.x + vec3f(f90 * response.y);
	const lost = 1.0 - (response.x + response.y);
	const average = f0 + (vec3f(1.0) - f0) * 0.047619;
	return { single: single, multiple: single * average / (vec3f(1.0) - lost * average) * lost };
}

// aomap_fragment.glsl.js: computeSpecularOcclusion and computeMultiBounceOcclusion.
function specularOcclusion(nv: float32, occlusion: float32, roughness: float32): float32 {
	return saturate(pow(nv + occlusion, exp2(-16.0 * roughness - 1.0)) - 1.0 + occlusion);
}

function bouncedOcclusion(visibility: float32, albedo: Vec3f): Vec3f {
	const a = 2.0404 * albedo - vec3f(0.3324);
	const b = -4.7951 * albedo + vec3f(0.6417);
	const c = 2.7552 * albedo + vec3f(0.6903);
	return max(vec3f(visibility), ((visibility * a + b) * visibility + c) * visibility);
}

function turnedToMap(d: Vec3f, turn: Vec4f): Vec3f {
	return vec3f(d.x * turn.z - d.z * turn.w, d.y, d.x * turn.w + d.z * turn.z);
}

function environmentAlong(
	b: LitBindings, direction: Vec3f, normal: Vec3f, roughness: float32,
): Vec3f {
	const turn = b.frameParams.envParams;
	const bent = normalize(mix(direction, normal, squared(squared(roughness))));
	return textureSampleLevel(b.envSpecular, b.envSampler, turnedToMap(bent, turn),
		roughness * turn.y).rgb * turn.x;
}

// RE_IndirectDiffuse_Physical and RE_IndirectSpecular_Physical under the attached environment, or
// the flat ambient when none is, which is reflected too (lights_pars_begin.glsl.js
// getIndirectLightRadiance).
export function physicalIndirect(
	s: PhysicalSurface, b: LitBindings, occlusion: float32,
): PhysicalLight {
	const turn = b.frameParams.envParams;
	const nv = saturate(dot(s.normal, s.eye));
	let irradiance = srgbToLinear(b.lightParams.ambient.rgb);
	let behind = irradiance;
	let radiance = irradiance;
	let coatRadiance = irradiance;
	if (turn.x > 0.0) {
		irradiance = textureSampleLevel(b.envDiffuse, b.envSampler, turnedToMap(s.normal, turn),
			0.0).rgb * turn.x;
		behind = textureSampleLevel(b.envDiffuse, b.envSampler, turnedToMap(-s.normal, turn),
			0.0).rgb * turn.x;
		// getIBLAnisotropyRadiance bends the normal the reflection is taken about.
		let about = s.normal;
		if (s.anisotropy > 0.0) {
			const lean = normalize(cross(cross(s.across, s.eye), s.across));
			about = normalize(mix(lean, s.normal,
				squared(squared(1.0 - s.anisotropy * (1.0 - s.roughness)))));
		}
		radiance = environmentAlong(b, reflect(-s.eye, about), about, s.roughness);
		if (s.retro > 0.0) {
			radiance = mix(radiance, environmentAlong(b, s.eye, about, s.roughness), s.retro);
		}
		if (s.coat > 0.0) {
			coatRadiance = environmentAlong(b, reflect(-s.eye, s.coatNormal), s.coatNormal,
				s.coatRoughness);
		}
	}
	const response = splitSum(s.roughness, nv);
	const dielectric = scatteringOf(response, mix(s.dielectric, s.filmDielectricF0, s.film), s.f90);
	const metal = scatteringOf(response, mix(s.albedo, s.filmMetalF0, s.film), s.f90);
	const kept = vec3f(1.0) - dielectric.single - dielectric.multiple;
	let sheen = vec3f(0.0);
	let shaded: float32 = 1.0;
	const sheened = brightest(s.sheenColor);
	if (sheened > 0.0) {
		const albedo = sheenAlbedo(nv, s.sheenRoughness);
		sheen = irradiance * s.sheenColor * albedo;
		shaded = 1.0 - sheened * albedo;
	}
	const diffuse = (irradiance * s.diffuse * (1.0 - s.through) +
		behind * s.throughColor * s.through) *
		kept * (shaded * (1.0 - s.transmission)) * bouncedOcclusion(occlusion, s.diffuse);
	const scattered = mix(dielectric.single + dielectric.multiple, metal.single + metal.multiple,
		s.metalness);
	const specular = radiance * scattered * shaded *
		bouncedOcclusion(specularOcclusion(nv, occlusion, s.roughness), s.blended);
	const coatNv = saturate(dot(s.coatNormal, s.eye));
	const coatResponse = splitSum(s.coatRoughness, coatNv);
	return {
		under: diffuse + specular + sheen * occlusion,
		coat: coatRadiance * (0.04 * coatResponse.x + coatResponse.y) *
			specularOcclusion(coatNv, occlusion, s.coatRoughness),
	};
}
