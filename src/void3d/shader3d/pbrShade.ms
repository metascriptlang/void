import {
	Vec2f,
	Vec3f,
	Vec4f,
	dot,
	hook,
	length,
	max,
	min,
	normalize,
	textureSample,
	vec3f,
	vec4f,
} from "../../shader/std";
import { LitBindings, LitKey } from "./bindings";
import { PbrLightIncoming, SurfaceIncoming } from "./phases";
import { linearToSrgb, srgbToLinear } from "./colour";
import { pbrOf } from "./materialReaders";
import { dirShadowAt } from "./sunShadow";
import { recordShadowAt } from "./recordShadow";
import { cookieSpotSample, lightWindow, shapedSample, shapedSpecularDir } from "./lightShapes";
import { litClusterOf, litLightOf, litShapeOf, litTexelOf, recordCookieAt } from "./lightRecords";
import { ambientLight, occlusionAt } from "./lighting";
import { dielectricF0, pbrDirect, pbrDirectSpecular } from "./pbrDirect";
import { pbrAmbient, pbrEnvironmentLight } from "./pbrIndirect";

// Roughness floors at 0.089 as Bevy's clampedPerceptualRoughness (pbr_lighting.wesl:550): a
// texel of 0 has no BRDF response, and a texture cannot be refused per pixel.
export function pbrMapped(b: LitBindings, key: LitKey, uv: Vec2f, occlusionUv: Vec2f): Vec3f {
	const metalRoughTexel = textureSample(b.metalRoughTexture, b.baseSampler, uv);
	const occluded = textureSample(b.occlusionTexture, b.baseSampler, occlusionUv).r;
	const values = pbrOf(b, key);
	return vec3f(
		values.x * metalRoughTexel.b,
		max(values.y * metalRoughTexel.g, 0.089),
		values.z * (1.0 + values.w * (occluded - 1.0)),
	);
}

function lightOn(
	surface: SurfaceIncoming,
	values: Vec3f,
	view: Vec3f,
	direction: Vec3f,
	radiance: Vec3f,
	shadow: float32,
	light: Vec3f,
): Vec3f {
	const incoming: PbrLightIncoming = {
		normal: surface.normal, position: surface.position, albedo: surface.albedo,
		metalness: values.x, roughness: values.y, view: normalize(view),
		direction: direction, radiance: radiance, attenuation: shadow, light: light,
	};
	return hook(incoming).light;
}

// The lit surface under the PBR path: the material's albedo (linear, saturated as the material
// says) under the same ambient, directional and point lights litShade reads, from the camera
// frame.cameraPosition names. The sun is shadowed, as Heaps' `shadow` scales every light of a
// pass; a positioned light's own is recordShadowAt's. `specular` is the material's specular tint
// and reflectance, its tint times the texel under Heaps' SpecularTexture
// (h3d/shader/SpecularTexture.hx:11), as Bevy carries one specular_tint
// (pbr_fragment.wgsl:300-325).
export function pbrShade(
	surface: SurfaceIncoming,
	surfaceNormal: Vec3f,
	frag: Vec2f,
	b: LitBindings,
	key: LitKey,
	values: Vec3f,
	specular: Vec4f,
): Vec4f {
	const n = surface.normal;
	const position = surface.position;
	const albedo = surface.albedo;
	const dielectric = dielectricF0(specular);
	const view = b.frameParams.cameraPosition.xyz - position;
	const dir = b.lightParams.dirLight;
	let shadow: float32 = 1.0;
	if (key.shadowed) {
		shadow = dirShadowAt(position, surfaceNormal, b, key);
	}
	const sun = srgbToLinear(b.lightParams.dirColor.rgb) * dir.w;
	const occlusion = min(values.z, occlusionAt(b, frag));
	let light = vec3f(0.0);
	if (b.frameParams.envParams.x > 0.0) {
		light = pbrEnvironmentLight(albedo, values.x, dielectric, values.y, n, view, occlusion,
			b);
	} else {
		light = pbrAmbient(albedo, values.x, dielectric, values.y, n, view,
			ambientLight(n, position, albedo, srgbToLinear(b.lightParams.ambient.rgb)), occlusion);
	}
	light = light + lightOn(surface, values, view, dir.xyz, sun, shadow,
		pbrDirect(albedo, values.x, dielectric, values.y, n, view, dir.xyz, sun,
			shadow, 0.0, values.z));
	for (let k = 0; k < (b.lightParams.dirCount.x as int32); k++) {
		const fill = b.lightParams.fillLights[k];
		const radiance = srgbToLinear(b.lightParams.fillColors[k].rgb) * fill.w;
		light = light + lightOn(surface, values, view, fill.xyz, radiance, 1.0,
			pbrDirect(albedo, values.x, dielectric, values.y, n, view, fill.xyz,
				radiance, 1.0, 0.0, values.z));
	}
	const eye = normalize(view);
	const reflected = -eye - n * (2.0 * dot(-eye, n));
	const cluster = litClusterOf(frag, position, b);
	for (let k = 0; k < cluster.y + cluster.z; k++) {
		const i = litLightOf(b, cluster, k);
		const at = litTexelOf(b, i, 0);
		const tint = litTexelOf(b, i, 1);
		const a = litShapeOf(b, key, i);
		const bb = litTexelOf(b, i, 3);
		const cookie = recordCookieAt(position, b, key, i);
		if (cookie.w > 0.5) {
			const sample = cookieSpotSample(position, at, tint);
			const radiance = srgbToLinear(tint.rgb) * cookie.rgb * (sample.w * at.w);
			const lit = recordShadowAt(position, surfaceNormal, b, key, i);
			light = light + lightOn(surface, values, view, sample.xyz, radiance, lit,
				pbrDirectSpecular(albedo, values.x, dielectric, values.y, n, view,
					sample.xyz, sample.xyz, radiance, lit, 0.0, values.z));
		} else if (a.w < 0.5) {
			const toLight = at.xyz - position;
			const radiance = srgbToLinear(tint.rgb) * (lightWindow(length(toLight), tint.a) * at.w);
			const lit = recordShadowAt(position, surfaceNormal, b, key, i);
			light = light + lightOn(surface, values, view, normalize(toLight), radiance, lit,
				pbrDirect(albedo, values.x, dielectric, values.y, n, view, toLight,
					radiance, lit, 0.0, values.z));
		} else {
			const cc = litTexelOf(b, i, 4);
			const sample = shapedSample(position, at, tint, a, bb, cc, litTexelOf(b, i, 5));
			const radiance = srgbToLinear(tint.rgb) * (sample.w * at.w);
			const specular = shapedSpecularDir(position, reflected, sample.xyz, at, a, bb, cc);
			const lit = recordShadowAt(position, surfaceNormal, b, key, i);
			light = light + lightOn(surface, values, view, sample.xyz, radiance, lit,
				pbrDirectSpecular(albedo, values.x, dielectric, values.y, n, view,
					sample.xyz, specular, radiance, lit, 0.0, values.z));
		}
	}
	return vec4f(linearToSrgb(light + surface.emission), surface.alpha);
}
