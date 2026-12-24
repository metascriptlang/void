import {
	Vec2f,
	Vec3f,
	Vec4f,
	abs,
	clamp,
	dot,
	floor,
	length,
	max,
	mix,
	normalize,
	vec4f,
} from "../../shader/std";
import {
	LitBindings,
	LitKey,
	SurfaceIncoming,
	ambientLight,
	dirShadowAt,
	fillLight,
	forwardSpecularAt,
	linearToSrgb,
	litClusterOf,
	litLightOf,
	litTexelOf,
	materialOf,
	recordDiffuse,
	recordSpecularAt,
	srgbToLinear,
	sunDiffuse,
} from "../shader3d";

// The toon ramp: the point light's energy stepped into `levels` bands. normalWeight 0 lights a
// billboard by distance alone.
export function toonPointLightAt(
	position: Vec3f,
	normal: Vec3f,
	at: Vec4f,
	tint: Vec4f,
	normalWeight: float32,
	levels: float32,
): Vec3f {
	const toLight = at.xyz - position;
	const distance = length(toLight);
	const falloff = clamp(1.0 - distance / abs(tint.a), 0.0, 1.0);
	const facing = mix(1.0, max(dot(normal, toLight / max(distance, 0.0001)), 0.0), normalWeight);
	const energy = falloff * falloff * facing * at.w;
	let level = energy;
	if (levels > 0.0) {
		level = floor(energy * levels + 0.35) / levels;
	}
	return srgbToLinear(tint.rgb) * level;
}

// The core's litShade with the point lights on the toon ramp, material.x bands.
export function toonShade(
	surface: SurfaceIncoming,
	surfaceNormal: Vec3f,
	frag: Vec2f,
	b: LitBindings,
	key: LitKey,
): Vec4f {
	const params = materialOf(b, key);
	const n = surface.normal;
	const position = surface.position;
	const albedo = surface.albedo;
	const dir = b.lightParams.dirLight;
	let shadow: float32 = 1.0;
	if (key.shadowed) {
		shadow = dirShadowAt(position, surfaceNormal, b, key);
	}
	const sun = dir.w * shadow;
	let light = ambientLight(n, position, albedo, srgbToLinear(b.lightParams.ambient.rgb)) +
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
		light = light + recordDiffuse(n, position, albedo, at, tint, 1.0,
			toonPointLightAt(position, n, at, tint, 1.0, params.x));
		if (key.forwardSpecular) {
			light = light + recordSpecularAt(position, n, at, tint, litTexelOf(b, i, 2),
				litTexelOf(b, i, 3), litTexelOf(b, i, 4), litTexelOf(b, i, 5), b);
		}
	}
	return vec4f(linearToSrgb(albedo * light + surface.emission), surface.alpha);
}
