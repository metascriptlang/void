// physicalShader.ms on the CPU. The expected numbers of the lobes were worked out from three.js
// 61de141's shader chunks in a separate program (ledger parity/samples.md), in double precision.

import { Vec3, Vec4, vec3, vec4 } from "../math/math3d";
import {
	Mat4x4f, Texture2d, Vec3f, Vec4f, mat4x4f, vec2f, vec3f, vec4f,
} from "../shader/std";
import { GltfPhysical, MapRole, IDENTITY_TEXTURE_TRANSFORM, defaultPhysical } from "../void3d/gltfPhysical";
import { writePhysicalParams } from "../void3d/physicalBlock";
import { PHYSICAL_PARAMS_LENGTH, PhysicalParams } from "../void3d/physicalParams";
import {
	PhysicalSlopes, beersLaw, filmFresnel, physicalColor, schlick, sheenAlbedo,
} from "../void3d/physicalShader";
import {
	LitBindings, lightWindow, lineVs, linearToSrgb, splitSum, spotSample, srgbToLinear, unpackedNormal,
} from "../void3d/shader3d";
import { approxRel } from "./helpers";
import { SceneLights, sceneLights } from "./lightHelpers";
import { oneCascade, oneLayer } from "./shadowHelpers";

const PI: float32 = 3.1415927;

function near(a: Vec3f, x: float32, y: float32, z: float32): boolean {
	return Math.abs(a.x - x) < 0.0005 && Math.abs(a.y - y) < 0.0005 && Math.abs(a.z - z) < 0.0005;
}

test "the physical lobes give three.js's numbers" {
	assert approxRel(schlick(vec3f(0.04), 1.0, 0.5).x, 0.0725961, 0.01);
	assert approxRel(sheenAlbedo(0.5, 0.5), 0.1353144, 0.01);
	assert near(filmFresnel(1.3, 0.8, 400.0, vec3f(0.04)), 0.0, 0.0209204, 0.0419515);
	assert near(filmFresnel(1.3, 1.0, 250.0, vec3f(0.5, 0.4, 0.3)), 0.5407052, 0.3398650, 0.1239319);
	assert near(beersLaw(2.0, vec3f(0.5, 1.0, 0.0), 2.0), 0.0625, 1.0, 0.0);
	assert near(beersLaw(2.0, vec3f(0.5, 1.0, 0.0), 0.0), 1.0, 1.0, 1.0);
}

test "a negative range falls with the square and ends at the range, and a positive one as before" {
	assert approxRel(lightWindow(2.0, -8.0), 0.2480507, 0.01);
	assert approxRel(lightWindow(0.05, -8.0), 100.0, 0.01);
	assert lightWindow(8.0, -8.0) == 0.0 && lightWindow(9.0, -8.0) == 0.0;
	assert lightWindow(2.0, 8.0) == 0.5625 && lightWindow(9.0, 8.0) == 0.0;
	const across: Vec4f = vec4f(0.70710677, 0.0, 0.70710677, 0.0);
	const cone: Vec4f = vec4f(0.6, 0.8, 0.0, 0.0);
	const hard = spotSample(vec3f(0.0), vec4f(0.0, 0.0, -2.0, 1.0), vec4f(1.0, 1.0, 1.0, 8.0), across, cone);
	const soft = spotSample(vec3f(0.0), vec4f(0.0, 0.0, -2.0, 1.0), vec4f(1.0, 1.0, 1.0, -8.0), across, cone);
	const inside: float32 = (0.70710677 - 0.6) / 0.2;
	assert approxRel(hard.w, 0.5625 * inside, 0.01);
	assert approxRel(soft.w, 0.2480507 * inside * inside * (3.0 - 2.0 * inside), 0.01);
}

test "a normal map of two channels gets the z that makes it a unit vector" {
	const packed = unpackedNormal(vec3f(0.8, 0.5, 0.0));
	assert near(packed, 0.6, 0.0, 0.8);
	assert near(unpackedNormal(vec3f(0.5, 0.5, 1.0)), 0.0, 0.0, 1.0);
	assert near(unpackedNormal(vec3f(0.5, 0.5, 0.75)), 0.0, 0.0, 0.5);
}

function identity(): Mat4x4f {
	return mat4x4f(
		vec4f(1.0, 0.0, 0.0, 0.0), vec4f(0.0, 1.0, 0.0, 0.0),
		vec4f(0.0, 0.0, 1.0, 0.0), vec4f(0.0, 0.0, 0.0, 1.0),
	);
}

function lineCorner(normal: Vec3f, u: float32, v: float32): Vec4f {
	const lights: SceneLights = sceneLights(vec4f(0.0), vec4f(0.0), vec4f(0.0), []);
	return lineVs({
		position: vec3f(0.0), normal: normal, uv: vec2f(u, v), color: vec4f(1.0),
		instanceRow0: vec4f(1.0, 0.0, 0.0, 0.0), instanceRow1: vec4f(0.0, 1.0, 0.0, 0.0),
		instanceRow2: vec4f(0.0, 0.0, 1.0, 0.0), instanceColor: vec4f(1.0),
	}, {
		vertexParams: {
			viewProj: identity(), cameraRight: vec4f(1.0, 0.0, 0.0, 1.0), cameraUp: vec4f(0.0, 1.0, 0.0, 2.0),
		},
		lightParams: { ...lights.lightParams, clusterScreen: vec4f(0.0, 100.0, 0.0, 0.0) },
		lineParams: { lineShape: vec4f(1.0, 1.0, 0.0, 0.0), lineDepth: vec4f(0.0), lineColor: vec4f(1.0) },
	}).clip;
}

test "a line block with no pixel size draws a pixel of the view, and a point a square of it" {
	const top = lineCorner(vec3f(1.0, 0.0, 0.0), 1.0, 1.0);
	const bottom = lineCorner(vec3f(1.0, 0.0, 0.0), 1.0, 0.0);
	assert top.x == 1.0 && Math.abs(Math.abs(top.y - bottom.y) - 0.02) < 1.0e-6;
	const low = lineCorner(vec3f(0.0), 0.0, 0.0);
	const high = lineCorner(vec3f(0.0), 1.0, 1.0);
	assert Math.abs(high.x - low.x - 0.01) < 1.0e-6 && Math.abs(high.y - low.y - 0.02) < 1.0e-6;
}

function texel(r: float32, g: float32, b: float32, a: float32 = 1.0): Texture2d {
	return { width: 1, height: 1, texels: [r, g, b, a] };
}

function paramsOf(physical: Readonly<GltfPhysical>): PhysicalParams {
	let values: Vec<float32> = new Array(PHYSICAL_PARAMS_LENGTH);
	writePhysicalParams(physical, 0.0, values);
	const row = (i: int32): Vec4f =>
		vec4f(values[i * 4], values[i * 4 + 1], values[i * 4 + 2], values[i * 4 + 3]);
	return {
		physBase: row(0), physSurface: row(1), physEmissive: row(2), physSpecular: row(3), physCoat: row(4),
		physSheen: row(5), physFilm: row(6), physGlass: row(7), physAttenuation: row(8), physGrain: row(9),
		physThrough: row(10), roles0: row(11), roles1: row(12), roles2: row(13), roles3: row(14), roles4: row(15),
		uvMatrix1: row(16), uvOffset1: row(17), uvMatrix2: row(18), uvOffset2: row(19),
		uvMatrix3: row(20), uvOffset3: row(21), uvMatrix4: row(22), uvOffset4: row(23),
		uvMatrix5: row(24), uvOffset5: row(25), uvMatrix6: row(26), uvOffset6: row(27),
		uvMatrix7: row(28), uvOffset7: row(29),
	};
}

// The surface faces the camera and a sun of one, with no other light; `sun` 0 turns it off.
function shaded(physical: Readonly<GltfPhysical>, second: Texture2d, sun: float32 = 1.0): Vec3f {
	const lights: SceneLights =
		sceneLights(vec4f(0.0), vec4f(0.0, 0.0, 1.0, sun), vec4f(1.0, 1.0, 1.0, 1.0), []);
	const white: Texture2d = texel(1.0, 1.0, 1.0);
	const b: LitBindings = {
		physicalParams: paramsOf(physical),
		lightParams: lights.lightParams, lightRecords: lights.lightRecords,
		clusterRecords: lights.clusterRecords, clusterIndices: lights.clusterIndices,
		frameParams: { frame: vec4f(0.0, 1.0, 1.0, 0.0), cameraPosition: vec4f(0.0, 0.0, 5.0, 0.0) },
		shadowParams: oneCascade(identity(), vec4f(0.0), identity(), vec4f(0.0), 1.0),
		shadowMap: oneLayer(white), spotShadowMap: oneLayer(white), cubeShadowMap: oneLayer(white),
		shadowDepthMap: { width: 0, height: 0, layers: 0, texels: [] },
		cookieTexture: white, backTexture: white, dissolveTexture: white,
		ambientOcclusion: { width: 0, height: 0, texels: [] },
		baseTexture: white, metalRoughTexture: second, occlusionTexture: white, emissiveTexture: white,
		normalTexture: white, mapTexture6: white, specularTexture: white,
		envDiffuse: { size: 0, texels: [] }, envSpecular: { size: 0, texels: [] },
		reflectionTexture: { size: 0, texels: [] },
	};
	return physicalColor({
		worldTangent: vec4f(1.0, 0.0, 0.0, 1.0), worldPosition: vec3f(0.0), worldNormal: vec3f(0.0, 0.0, 1.0),
		surfaceUvs: vec4f(0.5), vertexColor: vec4f(1.0), physScale: vec3f(1.0),
		clipX: vec4f(1.0, 0.0, 0.0, 0.0), clipY: vec4f(0.0, 1.0, 0.0, 0.0), clipW: vec4f(0.0, 0.0, 0.0, 1.0),
		frontFacing: true, fragCoord: vec4f(0.5, 0.5, 0.5, 1.0),
	}, b, {}, FLAT).rgb;
}

const FLAT: PhysicalSlopes = {
	along: vec3f(1.0, 0.0, 0.0), across: vec3f(0.0, 1.0, 0.0),
	coatAlong: vec3f(1.0, 0.0, 0.0), coatAcross: vec3f(0.0, 1.0, 0.0), curved: 0.0,
};
const PLAIN: Texture2d = texel(1.0, 1.0, 1.0);

function rough(base: float32): GltfPhysical {
	return { ...defaultPhysical(), baseColor: vec4(base, base, base, 1.0), metallic: 0.0 };
}

// BRDF_Lambert under 1 - F, and BRDF_GGX of roughness 1 head on, with the energy the lobe loses.
function headOn(base: float32): float32 {
	const response = splitSum(1.0, 1.0);
	const fresnel: float32 = schlick(vec3f(0.04), 1.0, 1.0).x;
	const kept: float32 = 1.0 + 0.04 * (1.0 / (response.x + response.y) - 1.0);
	return base / PI * (1.0 - fresnel) + fresnel * 0.25 / PI * kept;
}

test "a plain physical surface head on is Lambert under the dielectric Fresnel plus the rough lobe" {
	assert approxRel(shaded(rough(0.5), PLAIN).x, headOn(0.5), 0.1);
	assert approxRel(shaded(rough(0.0), PLAIN).x, headOn(0.0), 0.1);
	assert near(shaded(rough(0.5), PLAIN, 0.0), 0.0, 0.0, 0.0);
}

test "a role reads its own map's channel, and one with no map reads its factor" {
	let glowing: GltfPhysical = rough(0.0);
	glowing.emissive = vec3(1.0, 0.5, 0.0);
	glowing.emissiveStrength = 4.0;
	assert near(shaded(glowing, PLAIN, 0.0), 4.0, 2.0, 0.0);
	glowing.maps = [
		{ texture: 0, uvSet: 0, transform: IDENTITY_TEXTURE_TRANSFORM },
		{ texture: 1, uvSet: 1, transform: IDENTITY_TEXTURE_TRANSFORM },
	];
	glowing.roles[MapRole.Emissive as int32] = 1;
	const half: float32 = linearToSrgb(vec3f(0.5, 0.5, 0.5)).x;
	assert near(shaded(glowing, texel(half, half, half), 0.0), 2.0, 1.0, 0.0);
	assert Math.abs(srgbToLinear(vec3f(half, half, half)).x - 0.5) < 1.0e-5;

	let clear: GltfPhysical = rough(0.5);
	clear.transmission = 1.0;
	clear.transmits = true;
	clear.maps = glowing.maps;
	clear.roles[MapRole.Transmission as int32] = 1;
	assert approxRel(shaded(clear, texel(0.0, 1.0, 1.0)).x, headOn(0.5), 0.1);
}

test "a clearcoat takes light from the base and gives back its own highlight, and sheen only adds a rim" {
	let coated: GltfPhysical = rough(0.5);
	coated.clearcoat = 1.0;
	coated.clearcoatRoughness = 1.0;
	const f: float32 = schlick(vec3f(0.04), 1.0, 1.0).x;
	assert approxRel(shaded(coated, PLAIN).x, headOn(0.5) * (1.0 - f) + f * 0.25 / PI, 0.1);
	let cloth: GltfPhysical = rough(0.5);
	cloth.sheenColor = vec3(1.0, 0.0, 0.0);
	cloth.sheenRoughness = 0.5;
	const worn = shaded(cloth, PLAIN);
	assert worn.y < headOn(0.5) && approxRel(worn.y, headOn(0.5) * (1.0 - sheenAlbedo(1.0, 0.5)), 0.1);
}
