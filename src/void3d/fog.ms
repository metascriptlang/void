// Distance fog over every mesh a scene draws, as Bevy's DistanceFog (bevy_pbr/src/fog.rs at
// 451aa55b1): thicker with the length of the way from the eye, not the depth, so turning the camera
// moves nothing in or out of it. Particles, billboards, lines, outlines and the sky keep their
// colour, and a material that adds MATERIAL_UNFOGGED to its flags does too, as a sky dome wants.

import { Vec3, vec3 } from "../math/math3d";
import { srgbToLinear } from "./shader3d";
import { vec3f } from "../shader/std";
import {
	FRAME_FOG_COLOR, FRAME_FOG_GLOW, FRAME_FOG_INSCATTERING, FRAME_FOG_RANGE,
} from "./gpu3d/sceneBlocks";

export enum FogFalloffKind {
	Linear,
	Exponential,
	ExponentialSquared,
	Atmospheric,
}

// Distances are world units and densities one over them. Atmospheric fog takes each of red, green
// and blue out of a surface by `extinction` and puts the fog's in by `inscattering`.
export struct FogFalloff = match (kind: FogFalloffKind) {
	FogFalloffKind.Linear => { start: float32, end: float32 },
	FogFalloffKind.Exponential => { density: float32 },
	FogFalloffKind.ExponentialSquared => { density: float32 },
	FogFalloffKind.Atmospheric => { extinction: Vec3, inscattering: Vec3 },
};

// Colours are gamma-encoded. `color` is what a surface deep in the fog shows, whatever the exposure,
// and `strength` how much of it a surface can take on.
export struct DistanceFog {
	color: Vec3;
	strength: float32;
	// What each directional light adds to the fog around itself, times its own colour and power; black
	// adds nothing. A higher exponent draws the glow closer around the light.
	glow: Vec3;
	glowExponent: float32;
	falloff: FogFalloff;
}

export function hazeOf(this typeof DistanceFog, color: Vec3, falloff: FogFalloff): DistanceFog {
	return { color, strength: 1.0, glow: vec3(0.0, 0.0, 0.0), glowExponent: 8.0, falloff };
}

function finite(v: Vec3): boolean {
	return Number.isFinite(v.x) && Number.isFinite(v.y) && Number.isFinite(v.z);
}

function notNegative(v: Vec3): boolean { return finite(v) && v.x >= 0.0 && v.y >= 0.0 && v.z >= 0.0; }

// What a fog cannot be, "" when it can.
export function fogRefusal(fog: DistanceFog): string {
	if (!notNegative(fog.color) || !notNegative(fog.glow)) { return "a colour is finite and not negative"; }
	if (!(fog.strength >= 0.0 && fog.strength <= 1.0)) { return "strength is 0 to 1"; }
	if (!Number.isFinite(fog.glowExponent) || fog.glowExponent < 0.0) { return "glowExponent is finite and not negative"; }
	const falloff = fog.falloff;
	return match (falloff.kind) {
		FogFalloffKind.Linear => Number.isFinite(falloff.start) && Number.isFinite(falloff.end) &&
			falloff.end > falloff.start ? "" : "a linear fog ends after it starts",
		FogFalloffKind.Exponential | FogFalloffKind.ExponentialSquared =>
			Number.isFinite(falloff.density) && falloff.density >= 0.0 ? "" : "a density is finite and not negative",
		FogFalloffKind.Atmospheric =>
			notNegative(falloff.extinction) && notNegative(falloff.inscattering)
				? "" : "extinction and inscattering are finite and not negative",
	};
}

// The frame block's fog: off for null. The shader mixes before the exposure, so the fog's own colour
// is written over it.
export function writeFog(values: Span<float32>, fog: DistanceFog | null, exposure: float32): void {
	for (let i = FRAME_FOG_COLOR; i < FRAME_FOG_INSCATTERING + 4; i++) { values[i] = 0.0; }
	if (fog === null) { return; }
	const color = srgbToLinear(vec3f(fog.color.x, fog.color.y, fog.color.z));
	const glow = srgbToLinear(vec3f(fog.glow.x, fog.glow.y, fog.glow.z));
	values[FRAME_FOG_COLOR] = color.x / exposure;
	values[FRAME_FOG_COLOR + 1] = color.y / exposure;
	values[FRAME_FOG_COLOR + 2] = color.z / exposure;
	values[FRAME_FOG_COLOR + 3] = fog.strength;
	values[FRAME_FOG_GLOW] = glow.x;
	values[FRAME_FOG_GLOW + 1] = glow.y;
	values[FRAME_FOG_GLOW + 2] = glow.z;
	values[FRAME_FOG_GLOW + 3] = fog.glowExponent;
	const falloff = fog.falloff;
	values[FRAME_FOG_RANGE + 3] = (falloff.kind as int32 + 1) as float32;
	match (falloff.kind) {
		FogFalloffKind.Linear => {
			values[FRAME_FOG_RANGE] = falloff.start;
			values[FRAME_FOG_RANGE + 1] = falloff.end;
		},
		FogFalloffKind.Exponential | FogFalloffKind.ExponentialSquared => {
			values[FRAME_FOG_RANGE] = falloff.density;
		},
		FogFalloffKind.Atmospheric => {
			values[FRAME_FOG_RANGE] = falloff.extinction.x;
			values[FRAME_FOG_RANGE + 1] = falloff.extinction.y;
			values[FRAME_FOG_RANGE + 2] = falloff.extinction.z;
			values[FRAME_FOG_INSCATTERING] = falloff.inscattering.x;
			values[FRAME_FOG_INSCATTERING + 1] = falloff.inscattering.y;
			values[FRAME_FOG_INSCATTERING + 2] = falloff.inscattering.z;
		},
	}
}
