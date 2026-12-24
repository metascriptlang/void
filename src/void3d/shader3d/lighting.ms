import {
	Vec2f,
	Vec3f,
	Vec4f,
	abs,
	dot,
	hook,
	max,
	normalize,
	textureLoad,
	vec2i,
	vec3f,
	vec4f,
} from "../../shader/std";
import { LitBindings, LitKey } from "./bindings";
import { AmbientIncoming, LightIncoming, SurfaceIncoming } from "./phases";
import { linearToSrgb, saturated, srgbToLinear } from "./colour";
import { materialOf } from "./materialReaders";
import { dirShadowAt } from "./sunShadow";
import { recordShadowAt } from "./recordShadow";
import { cookieSpotSample, lightAt } from "./lightShapes";
import {
	forwardSpecularAt,
	litClusterOf,
	litLightOf,
	litShapeOf,
	litTexelOf,
	recordCookieAt,
	recordSpecularAt,
} from "./lightRecords";

// How much of the light around it reaches the surface at pixel `frag` of a frame with ambient
// occlusion, 1 in one without; it takes the place of a material's own occlusion where it is the
// lower, as Filament's diffuseAO does (surface_light_indirect.fs evaluateIBL) and Bevy's.
export function occlusionAt(b: LitBindings, frag: Vec2f): float32 {
	if (b.frameParams.cameraPosition.w != 1.0) {
		return 1.0;
	}
	return textureLoad(b.ambientOcclusion, vec2i(frag), 0).x;
}

export function surfaceOf(
	n: Vec3f,
	position: Vec3f,
	surfaceColor: Vec4f,
	b: LitBindings,
	key: LitKey,
): SurfaceIncoming {
	const incoming: SurfaceIncoming = {
		normal: n, position: position,
		albedo: srgbToLinear(saturated(surfaceColor.rgb, materialOf(b, key).y)),
		alpha: surfaceColor.a, emission: vec3f(0.0),
	};
	return hook(incoming);
}

function lightDiffuse(incoming: LightIncoming): Vec3f {
	return hook(incoming).diffuse;
}

// A light record's term: `diffuse` is Void's, already times `shadow`.
export function recordDiffuse(
	n: Vec3f,
	position: Vec3f,
	albedo: Vec3f,
	at: Vec4f,
	tint: Vec4f,
	shadow: float32,
	diffuse: Vec3f,
): Vec3f {
	const incoming: LightIncoming = {
		normal: n, position: position, albedo: albedo, direction: normalize(at.xyz - position),
		color: srgbToLinear(tint.rgb) * at.w, attenuation: shadow, lightPosition: at.xyz,
		range: abs(tint.a), diffuse: diffuse,
	};
	return lightDiffuse(incoming);
}

// The directional lights after the sun, each through the light hook as the sun is, unshadowed.
export function fillLight(
	n: Vec3f, position: Vec3f, albedo: Vec3f, b: LitBindings, key: LitKey,
): Vec3f {
	let light = vec3f(0.0);
	for (let k = 0; k < (b.lightParams.dirCount.x as int32); k++) {
		const fill = b.lightParams.fillLights[k];
		const color = srgbToLinear(b.lightParams.fillColors[k].rgb);
		light = light + sunDiffuse(n, position, albedo, fill.xyz, color, fill.w, 1.0);
		if (key.forwardSpecular) {
			light = light + color * forwardSpecularAt(n, fill.xyz, position, b) * fill.w;
		}
	}
	return light;
}

export function sunDiffuse(
	n: Vec3f,
	position: Vec3f,
	albedo: Vec3f,
	direction: Vec3f,
	color: Vec3f,
	power: float32,
	shadow: float32,
): Vec3f {
	const incoming: LightIncoming = {
		normal: n, position: position, albedo: albedo, direction: direction, color: color * power,
		attenuation: shadow, lightPosition: vec3f(0.0), range: 0.0,
		diffuse: color * (max(dot(n, direction), 0.0) * (power * shadow)),
	};
	return lightDiffuse(incoming);
}

export function ambientLight(n: Vec3f, position: Vec3f, albedo: Vec3f, light: Vec3f): Vec3f {
	const incoming: AmbientIncoming = {
		normal: n, position: position, albedo: albedo, light: light,
	};
	return hook(incoming).light;
}

// The lit surface: its colour (the vertex colour, times the texel when textured) under the
// ambient, directional and point lights, saturated as the material says.
export function litShade(
	surface: SurfaceIncoming,
	surfaceNormal: Vec3f,
	frag: Vec2f,
	b: LitBindings,
	key: LitKey,
): Vec4f {
	const n = surface.normal;
	const position = surface.position;
	const albedo = surface.albedo;
	const dir = b.lightParams.dirLight;
	let shadow: float32 = 1.0;
	if (key.shadowed) {
		shadow = dirShadowAt(position, surfaceNormal, b, key);
	}
	const sun = dir.w * shadow;
	let light = ambientLight(n, position, albedo,
		srgbToLinear(b.lightParams.ambient.rgb) * occlusionAt(b, frag)) +
		sunDiffuse(n, position, albedo, dir.xyz, srgbToLinear(b.lightParams.dirColor.rgb), dir.w,
			shadow);
	if (key.forwardSpecular) {
		light = light + srgbToLinear(b.lightParams.dirColor.rgb) *
			forwardSpecularAt(n, normalize(dir.xyz), position, b) * sun;
	}
	light = light + fillLight(n, position, albedo, b, key);
	const cluster = litClusterOf(frag, position, b);
	for (let k = 0; k < cluster.y + cluster.z; k++) {
		const i = litLightOf(b, cluster, k);
		const at = litTexelOf(b, i, 0);
		const tint = litTexelOf(b, i, 1);
		const cookie = recordCookieAt(position, b, key, i);
		let lit = vec3f(0.0);
		if (cookie.w > 0.5) {
			const sample = cookieSpotSample(position, at, tint);
			lit = srgbToLinear(tint.rgb) * cookie.rgb *
				(sample.w * max(dot(n, sample.xyz), 0.0) * at.w);
		} else {
			lit = lightAt(position, n, at, tint, litShapeOf(b, key, i), litTexelOf(b, i, 3),
				litTexelOf(b, i, 4), litTexelOf(b, i, 5));
		}
		const shadow = recordShadowAt(position, surfaceNormal, b, key, i);
		light = light + recordDiffuse(n, position, albedo, at, tint, shadow, lit * shadow);
		if (key.forwardSpecular) {
			const shine = recordSpecularAt(position, n, at, tint, litShapeOf(b, key, i),
				litTexelOf(b, i, 3), litTexelOf(b, i, 4), litTexelOf(b, i, 5), b);
			light = light + (cookie.w > 0.5 ? shine * cookie.rgb : shine) * shadow;
		}
	}
	return vec4f(linearToSrgb(albedo * light + surface.emission), surface.alpha);
}
