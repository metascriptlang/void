import { Vec3f, Vec4f, clamp, dot, exp, length, max, mix, pow, vec3f } from "../../shader/std";
import { DecalBindings, LitBindings, LitKey, UnlitBindings } from "./bindings";
import { linearToSrgb, srgbToLinear } from "./colour";
import { unfogged } from "./materialFlags";
import { dirShadowAt } from "./sunShadow";

// bevy_pbr render/fog.wesl at 451aa55b1 over a linear colour `distance` from the eye. `range` holds
// the fog's start and end, its density, or its extinction, and in w which of them (fog.ms
// FogFalloffKind, from 1); `glow` is what the directional lights add to the fog's colour.
export function fogOver(
	rgb: Vec3f, distance: float32, color: Vec4f, glow: Vec3f, range: Vec4f, inscattering: Vec3f,
): Vec3f {
	const fog = color.rgb + glow;
	if (range.w > 3.5) {
		const extinguished = vec3f(1.0) - exp(range.xyz * -distance);
		const scattered = vec3f(1.0) - exp(inscattering * -distance);
		return rgb * (vec3f(1.0) - extinguished * color.a) + fog * scattered * color.a;
	}
	let amount: float32 = 0.0;
	if (range.w < 1.5) {
		amount = 1.0 - clamp((range.y - distance) / (range.y - range.x), 0.0, 1.0);
	} else {
		const reach = distance * range.x;
		amount = 1.0 - exp(range.w < 2.5 ? -reach : -reach * reach);
	}
	return mix(rgb, fog, amount * color.a);
}

// What a directional light adds to the fog along the unit `ray` from the eye: bevy_pbr
// pbr_functions.wesl:893-903 at 451aa55b1. The light's power is the one it lights a surface with.
export function fogGlowOf(ray: Vec3f, toward: Vec4f, color: Vec4f, exponent: float32): Vec3f {
	return srgbToLinear(color.rgb) * (toward.w * pow(max(dot(ray, toward.xyz), 0.0), exponent));
}

// bevy_pbr pbr_functions.wesl apply_fog (:868) at 451aa55b1, before the tone map. The sun's glow is
// shadowed where the fragment is.
export function fogged(
	rgb: Vec3f, position: Vec3f, flags: float32, b: LitBindings, key: LitKey,
): Vec3f {
	const range = b.frameParams.fogRange;
	if (range.w == 0.0 || unfogged(flags)) {
		return rgb;
	}
	const away = position - b.frameParams.cameraPosition.xyz;
	const distance = length(away);
	const tint = b.frameParams.fogGlow;
	let glow = vec3f(0.0);
	if (tint.r + tint.g + tint.b > 0.0) {
		const ray = away / max(distance, 0.0001);
		glow = fogGlowOf(ray, b.lightParams.dirLight, b.lightParams.dirColor, tint.w);
		if (key.shadowed) {
			glow = glow * dirShadowAt(position, -ray, b, key);
		}
		for (let k = 0; k < (b.lightParams.dirCount.x as int32); k++) {
			glow = glow +
				fogGlowOf(ray, b.lightParams.fillLights[k], b.lightParams.fillColors[k], tint.w);
		}
	}
	return linearToSrgb(fogOver(srgbToLinear(rgb), distance, b.frameParams.fogColor,
		glow * tint.rgb, range, b.frameParams.fogInscattering.xyz));
}

export function fogged(
	rgb: Vec3f, position: Vec3f, flags: float32, b: UnlitBindings, key: LitKey,
): Vec3f {
	const range = b.frameParams.fogRange;
	if (range.w == 0.0 || unfogged(flags)) {
		return rgb;
	}
	const away = position - b.frameParams.cameraPosition.xyz;
	const distance = length(away);
	const tint = b.frameParams.fogGlow;
	let glow = vec3f(0.0);
	if (tint.r + tint.g + tint.b > 0.0) {
		const ray = away / max(distance, 0.0001);
		glow = fogGlowOf(ray, b.lightParams.dirLight, b.lightParams.dirColor, tint.w);
		if (key.shadowed) {
			glow = glow * dirShadowAt(position, -ray, b, key);
		}
		for (let k = 0; k < (b.lightParams.dirCount.x as int32); k++) {
			glow = glow +
				fogGlowOf(ray, b.lightParams.fillLights[k], b.lightParams.fillColors[k], tint.w);
		}
	}
	return linearToSrgb(fogOver(srgbToLinear(rgb), distance, b.frameParams.fogColor,
		glow * tint.rgb, range, b.frameParams.fogInscattering.xyz));
}

// A decal reads no shadow map, so the sun's glow over one is not shadowed.
export function fogged(rgb: Vec3f, position: Vec3f, b: DecalBindings): Vec3f {
	const range = b.frameParams.fogRange;
	if (range.w == 0.0) {
		return rgb;
	}
	const away = position - b.frameParams.cameraPosition.xyz;
	const distance = length(away);
	const tint = b.frameParams.fogGlow;
	let glow = vec3f(0.0);
	if (tint.r + tint.g + tint.b > 0.0) {
		const ray = away / max(distance, 0.0001);
		glow = fogGlowOf(ray, b.lightParams.dirLight, b.lightParams.dirColor, tint.w);
		for (let k = 0; k < (b.lightParams.dirCount.x as int32); k++) {
			glow = glow +
				fogGlowOf(ray, b.lightParams.fillLights[k], b.lightParams.fillColors[k], tint.w);
		}
	}
	return linearToSrgb(fogOver(srgbToLinear(rgb), distance, b.frameParams.fogColor,
		glow * tint.rgb, range, b.frameParams.fogInscattering.xyz));
}
