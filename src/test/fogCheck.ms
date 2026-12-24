import { vec3 } from "../math/math3d";
import { Vec3f, Vec4f, vec3f, vec4f } from "../shader/std";
import { DistanceFog, FogFalloff, FogFalloffKind, fogRefusal, hazeOf, writeFog } from "../void3d/fog";
import { MATERIAL_SOLID, MATERIAL_UNFOGGED } from "../void3d/materialBlock";
import {
	FRAME_FOG_COLOR, FRAME_FOG_INSCATTERING, FRAME_FOG_RANGE, FRAME_UNIFORM_LENGTH,
} from "../void3d/gpu3d/sceneBlocks";
import {
	faceOf, fogGlowOf, fogOver, linearToSrgb, srgbToLinear, toneMapped, unfogged, writtenAlpha,
} from "../void3d/shader3d";

const RED: Vec3f = vec3f(1.0, 0.0, 0.0);
const NONE: Vec3f = vec3f(0.0);

function near(a: float32, b: float32, within: float32 = 0.0001): boolean { return Math.abs(a - b) < within; }

function nearColor(a: Vec3f, r: float32, g: float32, b: float32, within: float32 = 0.0001): boolean {
	return near(a.x, r, within) && near(a.y, g, within) && near(a.z, b, within);
}

function blockOf(fog: DistanceFog | null, exposure: float32 = 1.0): Vec<float32> {
	let values: Vec<float32> = new Array(FRAME_UNIFORM_LENGTH);
	writeFog(values, fog, exposure);
	return values;
}

function vectorAt(values: Vec<float32>, at: int32): Vec4f {
	return vec4f(values[at], values[at + 1], values[at + 2], values[at + 3]);
}

// A red surface through a blue fog, linear.
function seen(falloff: FogFalloff, distance: float32, strength: float32 = 1.0): Vec3f {
	let fog = DistanceFog.hazeOf(vec3(0.0, 0.0, 1.0), falloff);
	fog.strength = strength;
	const block = blockOf(fog);
	return fogOver(RED, distance, vectorAt(block, FRAME_FOG_COLOR), NONE, vectorAt(block, FRAME_FOG_RANGE),
		vectorAt(block, FRAME_FOG_INSCATTERING).xyz);
}

test "a linear fog starts and ends where it says, and strength holds it back" {
	const fog: FogFalloff = { kind: FogFalloffKind.Linear, start: 10.0, end: 30.0 };
	assert nearColor(seen(fog, 5.0), 1.0, 0.0, 0.0);
	assert nearColor(seen(fog, 15.0), 0.75, 0.0, 0.25);
	assert nearColor(seen(fog, 80.0), 0.0, 0.0, 1.0);
	assert nearColor(seen(fog, 80.0, 0.5), 0.5, 0.0, 0.5);
}

test "an exponential fog leaves e^-dz of a surface, a squared one e^-(dz)^2" {
	const plain = seen({ kind: FogFalloffKind.Exponential, density: 0.05 }, 40.0);
	assert nearColor(plain, 0.1353353, 0.0, 0.8646647);
	const squared = seen({ kind: FogFalloffKind.ExponentialSquared, density: 0.05 }, 10.0);
	assert nearColor(squared, 0.7788008, 0.0, 0.2211992);
}

test "an atmospheric fog takes and adds each colour at its own rate" {
	const air = seen({
		kind: FogFalloffKind.Atmospheric, extinction: vec3(0.1, 0.2, 0.3), inscattering: vec3(0.3, 0.2, 0.05),
	}, 10.0);
	assert nearColor(air, 0.3678794, 0.0, 0.3934693);
}

test "deep in the fog a surface shows the fog's colour at every exposure" {
	const color = vec3f(0.5, 0.6, 0.7);
	for (const exposure of [1.0 as float32, 0.25 as float32, 3.0 as float32]) {
		const block = blockOf(DistanceFog.hazeOf(vec3(0.5, 0.6, 0.7),
			{ kind: FogFalloffKind.Exponential, density: 1.0 }), exposure);
		const linear = fogOver(srgbToLinear(RED), 60.0, vectorAt(block, FRAME_FOG_COLOR), NONE,
			vectorAt(block, FRAME_FOG_RANGE), NONE);
		const shown = toneMapped(linearToSrgb(linear), vec4f(0.0, exposure, 0.0, 0.0));
		assert nearColor(shown, color.x, color.y, color.z, 0.002);
	}
}

test "a light glows in the fog around itself, narrower as the exponent grows" {
	const toward = vec4f(0.0, 0.0, 1.0, 2.0);
	const white = vec4f(1.0);
	const along = vec3f(0.0, 0.0, 1.0);
	const aside = vec3f(0.6, 0.0, 0.8);
	assert nearColor(fogGlowOf(along, toward, white, 8.0), 2.0, 2.0, 2.0);
	assert near(fogGlowOf(aside, toward, white, 2.0).x, 1.28);
	assert near(fogGlowOf(aside, toward, white, 8.0).x, 0.3355443);
	assert fogGlowOf(-along, toward, white, 8.0).x == 0.0;
}

test "no fog writes nothing, and a fog after another leaves none of its numbers" {
	for (const value of blockOf(null)) { assert value == 0.0; }
	let values: Vec<float32> = new Array(FRAME_UNIFORM_LENGTH);
	writeFog(values, DistanceFog.hazeOf(vec3(1.0, 1.0, 1.0), {
		kind: FogFalloffKind.Atmospheric, extinction: vec3(1.0, 1.0, 1.0), inscattering: vec3(1.0, 1.0, 1.0),
	}), 1.0);
	writeFog(values, DistanceFog.hazeOf(vec3(1.0, 1.0, 1.0),
		{ kind: FogFalloffKind.Exponential, density: 0.5 }), 1.0);
	assert values[FRAME_FOG_RANGE] == 0.5 && values[FRAME_FOG_RANGE + 1] == 0.0;
	assert values[FRAME_FOG_INSCATTERING] == 0.0;
}

test "a material's flags keep their meanings apart" {
	for (const sides of [0.0 as float32, 1.0 as float32]) {
		for (const solid of [0.0 as float32, MATERIAL_SOLID]) {
			for (const fog of [0.0 as float32, MATERIAL_UNFOGGED]) {
				const flags: float32 = sides + solid + fog;
				assert faceOf(flags, false) == (sides == 1.0 ? -1.0 : 1.0);
				assert writtenAlpha(flags, 0.25) == (solid > 0.0 ? 1.0 : 0.25);
				assert unfogged(flags) == (fog > 0.0);
			}
		}
	}
}

test "a fog that cannot be is refused by what is wrong with it" {
	const grey = vec3(0.5, 0.5, 0.5);
	const refused = (falloff: FogFalloff): string => fogRefusal(DistanceFog.hazeOf(grey, falloff));
	assert refused({ kind: FogFalloffKind.Linear, start: 1.0, end: 2.0 }) == "";
	assert refused({ kind: FogFalloffKind.Linear, start: 2.0, end: 2.0 }) == "a linear fog ends after it starts";
	assert refused({ kind: FogFalloffKind.Exponential, density: -1.0 }) == "a density is finite and not negative";
	assert refused({
		kind: FogFalloffKind.Atmospheric, extinction: vec3(0.0, NaN as float32, 0.0), inscattering: grey,
	}) == "extinction and inscattering are finite and not negative";
	let strong = DistanceFog.hazeOf(grey, { kind: FogFalloffKind.Exponential, density: 1.0 });
	strong.strength = 1.5;
	assert fogRefusal(strong) == "strength is 0 to 1";
}
