// The lit family run on the CPU, held to the colour functions the engine already trusts
// (src/math/math3d.ms) and to the identities a lit draw must keep.

import { linearToSrgb as channelToSrgb, srgbToLinear as channelToLinear, vec3 } from "../math/math3d";
import {
	Mat4x4f,
	Texture2d,
	Vec2f,
	Vec3f,
	Vec4f,
	mat4x4f,
	vec2f,
	vec3f,
	vec4f,
} from "../shader/std";
import {
	FrameParams,
	LitBindings,
	LitKey,
	SampleUv,
	SurfaceIncoming,
	TexturedAttributes,
	UnlitBindings,
	UvTransformBindings,
	UvTransformKey,
	VertexBindings,
	linearToSrgb,
	litFs,
	litShade,
	litTexturedFs,
	pbrShade,
	litTexturedVs,
	colorKeyed,
	distanceFade,
	flipbookBlend,
	flipbookFrames,
	flipbookUvs,
	litVs,
	movedUv,
	sinusUv,
	saturated,
	srgbToLinear,
	straightTexel,
	toneCurved,
	unlitTexturedFs,
	faceOf,
	unlitTexturedVs,
	uvFlipbook,
} from "../void3d/shader3d";
import { MATERIAL_SOLID, MATERIAL_UNFOGGED } from "../void3d/materialBlock";
import { DistanceFog, FogFalloffKind, hazeOf, writeFog } from "../void3d/fog";
import { FRAME_FOG_COLOR, FRAME_FOG_RANGE, FRAME_UNIFORM_LENGTH } from "../void3d/gpu3d/sceneBlocks";
import { oneCascade, oneLayer } from "./shadowHelpers";
import { SceneLights, sceneLights } from "./lightHelpers";

function within(a: float32, b: float32): boolean {
	return Math.abs(a - b) <= 1e-4;
}

function near(a: Vec3f, b: Vec3f): boolean {
	return within(a.x, b.x) && within(a.y, b.y) && within(a.z, b.z);
}

function identity(): Mat4x4f {
	return mat4x4f(
		vec4f(1.0, 0.0, 0.0, 0.0),
		vec4f(0.0, 1.0, 0.0, 0.0),
		vec4f(0.0, 0.0, 1.0, 0.0),
		vec4f(0.0, 0.0, 0.0, 1.0),
	);
}

function none(): Vec4f {
	return vec4f(0.0, 0.0, 0.0, 0.0);
}

function white(): Texture2d {
	return { width: 1, height: 1, texels: [1.0, 1.0, 1.0, 1.0] };
}

function nearUv(a: Vec2f, b: Vec2f): boolean {
	return within(a.x, b.x) && within(a.y, b.y);
}

// White ambient light, no directional or point light, no saturation, exposure 0, linear curve.
function plainBindings(): LitBindings {
	const lights: SceneLights = sceneLights(vec4f(1.0, 1.0, 1.0, 0.0), none(), none(), []);
	return {
		materialParams: {
			material: vec4f(0.0, 0.0, 0.0, 0.5),
			materialColor: vec4f(1.0, 1.0, 1.0, 1.0),
		},
		lightParams: lights.lightParams,
		lightRecords: lights.lightRecords,
		clusterRecords: lights.clusterRecords,
		clusterIndices: lights.clusterIndices,
		frameParams: { frame: vec4f(0.0, 1.0, 0.0, 0.0) },
		shadowParams: oneCascade(identity(), none(), identity(), none(), 1.0),
		shadowMap: oneLayer(white()),
		spotShadowMap: oneLayer(white()),
		cubeShadowMap: oneLayer(white()),
		shadowDepthMap: { width: 0, height: 0, layers: 0, texels: [] },
		cookieTexture: { width: 0, height: 0, texels: [] },
		ambientOcclusion: { width: 0, height: 0, texels: [] },
		baseTexture: white(),
		baseSampler: { nearest: true },
		backTexture: white(),
		dissolveTexture: white(),
		dissolveSampler: { nearest: true },
		emissiveTexture: white(),
		normalTexture: white(),
		metalRoughTexture: white(),
		occlusionTexture: white(),
		envDiffuse: { size: 0, texels: [] }, envSpecular: { size: 0, texels: [] },
		reflectionTexture: { size: 0, texels: [] },
		specularTexture: { width: 0, height: 0, texels: [] },
		mapTexture6: { width: 0, height: 0, texels: [] },
	};
}

// The unlit counterpart: a white material colour, the same frame.
function plainUnlitBindings(): UnlitBindings {
	return {
		unlitMaterialParams: {
			material: vec4f(0.0, 0.0, 0.0, 0.5),
			materialColor: vec4f(1.0, 1.0, 1.0, 1.0),
		},
		frameParams: { frame: vec4f(0.0, 1.0, 0.0, 0.0) },
		shadowMap: { width: 0, height: 0, layers: 0, texels: [] },
		shadowDepthMap: { width: 0, height: 0, layers: 0, texels: [] },
		baseTexture: white(),
		baseSampler: { nearest: true },
		backTexture: white(),
		dissolveTexture: white(),
		dissolveSampler: { nearest: true },
		reflectionTexture: { size: 0, texels: [] },
	};
}

function plainKey(): LitKey {
	return { cutout: true, shadowed: false, normalMrt: true };
}

test "the colour space pair is the engine's, channel by channel" {
	for (const c of [0.0, 0.02, 0.04045, 0.2, 0.5, 0.9, 1.0]) {
		const v: float32 = c as float32;
		assert within(srgbToLinear(vec3f(v)).x, channelToLinear(v));
		assert within(linearToSrgb(vec3f(v)).y, channelToSrgb(v));
	}
}

test "saturation 0 keeps the colour and -1 leaves its luma" {
	const rgb = vec3f(0.8, 0.4, 0.1);
	assert near(saturated(rgb, 0.0), rgb);
	const luma: float32 = 0.212671 * 0.8 + 0.71516 * 0.4 + 0.072169 * 0.1;
	assert near(saturated(rgb, -1.0), vec3f(luma));
}

test "the tone curves: linear clamps, Reinhard is x over x plus one" {
	assert near(toneCurved(vec3f(2.0, 0.5, -1.0), 0.0), vec3f(1.0, 0.5, 0.0));
	assert near(toneCurved(vec3f(1.0, 3.0, 0.0), 1.0), vec3f(0.5, 0.75, 0.0));
}

test "a vertex under identity matrices lands where it is, its normal and colour carried" {
	const out = litVs(
		{
			position: vec3f(0.25, -0.5, 0.75),
			normal: vec3f(0.0, 1.0, 0.0),
			color: vec4f(1.0, 0.5, 0.25, 1.0),
			instanceRow0: vec4f(1.0, 0.0, 0.0, 0.0), instanceRow1: vec4f(0.0, 1.0, 0.0, 0.0),
			instanceRow2: vec4f(0.0, 0.0, 1.0, 0.0), instanceColor: vec4f(1.0),
		},
		{
			keptRows: [], jointRows: [], morphWeights: [], morphOffsets: [], morphDescriptors: [],
			vertexParams: { viewProj: identity(), cameraRight: none(), cameraUp: none(), cameraPosition: none() },
		},
		plainKey(),
	);
	assert near(out.worldPosition, vec3f(0.25, -0.5, 0.75));
	assert near(out.worldNormal, vec3f(0.0, 1.0, 0.0));
	assert within(out.clip.w, 1.0) && within(out.baseColor.y, 0.5);
}

test "under white ambient light alone a surface keeps its colour; the normal target is encoded" {
	const out = litFs(
		{
			worldPosition: vec3f(0.0, 0.0, 0.0),
			worldNormal: vec3f(0.0, 0.0, 2.0),
			baseColor: vec4f(0.8, 0.4, 0.1, 0.75),
			frontFacing: true,
		},
		plainBindings(),
		plainKey(),
	);
	assert near(out.color.rgb, vec3f(0.8, 0.4, 0.1)) && within(out.color.a, 0.75);
	assert near(out.normal.xyz, vec3f(0.5, 0.5, 1.0)) && within(out.normal.w, 1.0);
}

// Godot's fragment() EMISSION: linear light added after every light, not times the albedo.
test "a surface's emission adds to its lit colour in linear light, black albedo included" {
	const b = plainBindings();
	const dark: SurfaceIncoming = {
		normal: vec3f(0.0, 0.0, 1.0), position: vec3f(0.0, 0.0, -1.0), albedo: vec3f(0.0), alpha: 0.5,
		emission: vec3f(0.25, 0.5, 0.0),
	};
	const glow = litShade(dark, dark.normal, vec2f(0.0), b, plainKey());
	assert near(srgbToLinear(glow.rgb), dark.emission) && within(glow.a, 0.5);
	const lit: SurfaceIncoming = {
		normal: dark.normal, position: dark.position, albedo: vec3f(0.5, 0.25, 0.125), alpha: 1.0,
		emission: dark.emission,
	};
	const plain: SurfaceIncoming = {
		normal: lit.normal, position: lit.position, albedo: lit.albedo, alpha: 1.0,
		emission: vec3f(0.0),
	};
	const both = srgbToLinear(litShade(lit, lit.normal, vec2f(0.0), b, plainKey()).rgb);
	assert near(both, lit.albedo + lit.emission);
	const values = vec3f(0.0, 0.5, 1.0);
	const specular = vec4f(1.0, 1.0, 1.0, 0.5);
	const key: LitKey = { pbr: true };
	const pbrBoth = srgbToLinear(pbrShade(lit, lit.normal, vec2f(0.0), b, key, values, specular).rgb);
	const pbrPlain = srgbToLinear(pbrShade(plain, lit.normal, vec2f(0.0), b, key, values, specular).rgb);
	assert near(pbrBoth - pbrPlain, lit.emission);
}

test "ambient occlusion darkens the light around a surface, never the sun, and the lower occlusion holds" {
	const surface: SurfaceIncoming = {
		normal: vec3f(0.0, 0.0, 1.0), position: vec3f(0.0, 0.0, -1.0), albedo: vec3f(0.5, 0.25, 0.125), alpha: 1.0,
		emission: vec3f(0.0),
	};
	const at = vec2f(1.5, 0.5);
	const specular = vec4f(1.0, 1.0, 1.0, 0.5);
	const texels: float32[] = [1.0, 0.0, 0.0, 1.0, 0.25, 0.0, 0.0, 1.0];
	const shades = (b: LitBindings, own: float32): Vec3f[] => [
		srgbToLinear(litShade(surface, surface.normal, at, b, plainKey()).rgb),
		srgbToLinear(pbrShade(surface, surface.normal, at, b, { pbr: true }, vec3f(0.0, 0.5, own), specular).rgb),
	];
	const open = plainBindings();
	let crowded = plainBindings();
	crowded.ambientOcclusion = { width: 2, height: 1, texels: texels };
	const unread = shades(crowded, 1.0);
	crowded.frameParams.cameraPosition = vec4f(0.0, 0.0, 0.0, 1.0);
	const around = shades(open, 1.0);
	const held = shades(crowded, 1.0);
	const owned = shades(crowded, 0.1);
	for (let k = 0; k < 2; k++) { assert near(unread[k], around[k]) && near(held[k], around[k] * 0.25); }
	assert near(owned[1], around[1] * 0.1);
	const black = vec4f(0.0, 0.0, 0.0, 0.0);
	let sun = open;
	sun.lightParams.ambient = black;
	sun.lightParams.dirLight = vec4f(0.0, 0.0, 1.0, 0.5);
	sun.lightParams.dirColor = vec4f(1.0, 0.5, 0.25, 0.0);
	let crowdedSun = crowded;
	crowdedSun.lightParams = sun.lightParams;
	const direct = shades(sun, 1.0);
	const crowdedDirect = shades(crowdedSun, 1.0);
	for (let k = 0; k < 2; k++) { assert near(crowdedDirect[k], direct[k]) && !near(direct[k], vec3f(0.0)); }
}

test "a fill directional light adds what the same light adds as the sun" {
	const surface: SurfaceIncoming = {
		normal: vec3f(0.0, 0.6, 0.8), position: vec3f(0.0, 0.0, -1.0),
		albedo: vec3f(0.5, 0.25, 0.125), alpha: 1.0, emission: vec3f(0.0),
	};
	const toward = vec4f(0.0, 0.0, 1.0, 0.5);
	const tint = vec4f(1.0, 0.5, 0.25, 0.0);
	let sun = plainBindings();
	sun.lightParams.dirLight = toward;
	sun.lightParams.dirColor = tint;
	let fill = plainBindings();
	fill.lightParams.dirCount = vec4f(1.0, 0.0, 0.0, 0.0);
	fill.lightParams.fillLights[0] = toward;
	fill.lightParams.fillColors[0] = tint;
	const asSun = litShade(surface, surface.normal, vec2f(0.0), sun, plainKey()).rgb;
	const asFill = litShade(surface, surface.normal, vec2f(0.0), fill, plainKey()).rgb;
	const alone = litShade(surface, surface.normal, vec2f(0.0), plainBindings(), plainKey()).rgb;
	assert near(asFill, asSun) && !near(asFill, alone);
	const values = vec3f(0.0, 0.5, 1.0);
	const specular = vec4f(1.0, 1.0, 1.0, 0.5);
	const key: LitKey = { pbr: true };
	assert near(pbrShade(surface, surface.normal, vec2f(0.0), fill, key, values, specular).rgb,
		pbrShade(surface, surface.normal, vec2f(0.0), sun, key, values, specular).rgb);
	let away = fill;
	away.lightParams.fillLights[0] = vec4f(0.0, 0.0, -1.0, 0.5);
	assert near(litShade(surface, surface.normal, vec2f(0.0), away, plainKey()).rgb, alone);
}

test "a white texel leaves the lit and the unlit surface as the vertex colour" {
	const colour = vec4f(0.8, 0.4, 0.1, 0.75);
	const lit = litTexturedFs(
		{
			worldTangent: none(),
			worldPosition: vec3f(0.0, 0.0, 0.0),
			worldNormal: vec3f(0.0, 0.0, 1.0),
			surfaceUv: vec2f(0.5, 0.5),
			baseColor: colour,
			frontFacing: true,
		},
		plainBindings(),
		plainKey(),
	);
	assert near(lit.color.rgb, colour.rgb) && within(lit.color.a, 0.75);
	const unlit = unlitTexturedFs(
		{
			worldNormal: vec3f(0.0, 0.0, 1.0),
			surfaceUv: vec2f(0.5, 0.5),
			baseColor: colour,
			frontFacing: true,
		},
		plainUnlitBindings(),
		plainKey(),
	);
	assert near(unlit.color.rgb, colour.rgb) && within(unlit.color.a, 0.75);
}

test "every surface deep in the fog shows the fog, but one whose material is unfogged" {
	const at = vec3f(0.0, 0.0, 900.0);
	const normal = vec3f(0.0, 0.0, -1.0);
	const surface = vec4f(0.8, 0.4, 0.1, 1.0);
	const fog = DistanceFog.hazeOf(vec3(0.5, 0.6, 0.7), { kind: FogFalloffKind.Exponential, density: 0.1 });
	let values: Vec<float32> = new Array(FRAME_UNIFORM_LENGTH);
	writeFog(values, fog, 1.0);
	const lane = (from: int32): Vec4f => vec4f(values[from], values[from + 1], values[from + 2], values[from + 3]);
	const frame: FrameParams = {
		frame: vec4f(0.0, 1.0, 0.0, 0.0), fogColor: lane(FRAME_FOG_COLOR), fogRange: lane(FRAME_FOG_RANGE),
	};
	for (const flags of [0.0, MATERIAL_UNFOGGED]) {
		let b: LitBindings = plainBindings();
		b.frameParams = frame;
		b.materialParams.material = vec4f(0.0, 0.0, flags, 0.0);
		let bare: UnlitBindings = plainUnlitBindings();
		bare.frameParams = frame;
		bare.unlitMaterialParams.material = vec4f(0.0, 0.0, flags, 0.0);
		const key: LitKey = { cutout: false };
		const shown = [
			litFs({ worldPosition: at, worldNormal: normal, baseColor: surface, frontFacing: true }, b, key),
			litTexturedFs({
				worldTangent: none(), worldPosition: at, worldNormal: normal, surfaceUv: vec2f(0.5, 0.5),
				baseColor: surface, frontFacing: true,
			}, b, key),
			unlitTexturedFs({
				worldNormal: normal, worldPosition: at, surfaceUv: vec2f(0.5, 0.5), baseColor: surface,
				frontFacing: true,
			}, bare, key),
		];
		for (const drawn of shown) {
			assert near(drawn.color.rgb, flags == 0.0 ? vec3f(0.5, 0.6, 0.7) : surface.rgb);
		}
	}
}

test "a solid surface writes alpha 1 past its cut, and any other its own alpha" {
	const colour = vec4f(0.8, 0.4, 0.1, 0.75);
	const normal = vec3f(0.0, 0.0, 1.0);
	const at = vec3f(0.0, 0.0, 0.0);
	for (const cutout of [false, true]) {
		const key: LitKey = { cutout: cutout };
		for (const flags of [0.0, 1.0, MATERIAL_SOLID, 1.0 + MATERIAL_SOLID]) {
			const params = vec4f(0.0, 0.0, flags, 0.5);
			let b: LitBindings = plainBindings();
			b.materialParams.material = params;
			let unlit: UnlitBindings = plainUnlitBindings();
			unlit.unlitMaterialParams.material = params;
			const plain = litFs({
				worldPosition: at, worldNormal: normal, baseColor: colour, frontFacing: true,
			}, b, key);
			const textured = litTexturedFs({
				worldTangent: none(), worldPosition: at, worldNormal: normal, surfaceUv: vec2f(0.5, 0.5),
				baseColor: colour, frontFacing: true,
			}, b, key);
			const bare = unlitTexturedFs({
				worldNormal: normal, surfaceUv: vec2f(0.5, 0.5), baseColor: colour, frontFacing: true,
			}, unlit, key);
			const expected: float32 = flags >= MATERIAL_SOLID ? 1.0 : 0.75;
			assert within(plain.color.a, expected) && within(textured.color.a, expected);
			assert within(bare.color.a, expected) && near(bare.color.rgb, colour.rgb);
		}
	}
	assert faceOf(MATERIAL_SOLID, false) == 1.0 && faceOf(1.0 + MATERIAL_SOLID, false) == -1.0;
	assert faceOf(1.0, false) == -1.0 && faceOf(1.0 + MATERIAL_SOLID, true) == 1.0;
}

test "the material colour multiplies the lit surface, alpha included, textured or not" {
	let tinted: LitBindings = plainBindings();
	tinted.materialParams.materialColor = vec4f(0.5, 1.0, 0.25, 0.8);
	const colour = vec4f(0.8, 0.4, 0.1, 0.75);
	const plain = litFs(
		{
			worldPosition: vec3f(0.0, 0.0, 0.0),
			worldNormal: vec3f(0.0, 0.0, 1.0),
			baseColor: colour,
			frontFacing: true,
		},
		tinted,
		plainKey(),
	);
	assert near(plain.color.rgb, vec3f(0.4, 0.4, 0.025)) && within(plain.color.a, 0.6);
	const textured = litTexturedFs(
		{
			worldTangent: none(),
			worldPosition: vec3f(0.0, 0.0, 0.0),
			worldNormal: vec3f(0.0, 0.0, 1.0),
			surfaceUv: vec2f(0.5, 0.5),
			baseColor: colour,
			frontFacing: true,
		},
		tinted,
		plainKey(),
	);
	assert near(textured.color.rgb, plain.color.rgb) && within(textured.color.a, 0.6);
}

test "a moved uv is the matrix times the uv, then the offset and the motion over time" {
	const swap = vec4f(0.0, 1.0, 1.0, 0.0);
	const offset = vec4f(0.5, 0.0, 0.0, 0.0);
	assert nearUv(movedUv(vec2f(0.25, 0.75), swap, offset, 0.0), vec2f(1.25, 0.25));
	const scroll = vec4f(0.0, 0.0, 0.25, 0.0);
	const identityUv = vec4f(1.0, 0.0, 0.0, 1.0);
	assert nearUv(movedUv(vec2f(0.0, 0.0), identityUv, scroll, 2.0), vec2f(0.5, 0.0));
}

function flipbookGrid(): Vec4f {
	return vec4f(2.0, 2.0, 4.0, 2.0);
}

function middle(): Vec2f {
	return vec2f(0.5, 0.5);
}

test "a flipbook reads the frame its speed reached, row by row, and mixes in the next one" {
	const looping = vec4f(0.0, 0.0, 1.0, 1.0);
	const second = flipbookUvs(middle(), flipbookGrid(), looping, 0.75);
	assert nearUv(second.xy, vec2f(0.75, 0.25)) && nearUv(second.zw, vec2f(0.25, 0.75)),
		"frames at time 0.75";
	assert within(flipbookBlend(flipbookGrid(), looping, 0.75), 0.5), "blend at time 0.75";
	const wrapped = flipbookUvs(middle(), flipbookGrid(), looping, 2.25);
	assert nearUv(wrapped.xy, vec2f(0.25, 0.25)) && nearUv(wrapped.zw, vec2f(0.75, 0.25)),
		"frames wrap past the last frame";
}

test "a flipbook that does not loop holds its last frame, and starts at its start frame and time" {
	const held = flipbookUvs(middle(), flipbookGrid(), vec4f(0.0, 0.0, 0.0, 1.0), 2.25);
	assert nearUv(held.xy, vec2f(0.75, 0.75)) && nearUv(held.zw, vec2f(0.75, 0.75)),
		"both frames hold the last cell";
	const late = vec4f(1.0, 2.7, 1.0, 0.0);
	assert nearUv(flipbookUvs(middle(), flipbookGrid(), late, 1.25).xy, vec2f(0.25, 0.75)),
		"a start frame and start time shift the frame";
	assert flipbookBlend(flipbookGrid(), late, 1.25) == 0.0, "no blend without a loop fraction";
}

function flipbookBindings(grid: Vec4f, play: Vec4f, time: float32): UvTransformBindings {
	const z = vec4f(0.0);
	return {
		movingMaterialParams: {
			material: z, materialColor: z, uvMatrix: z, uvMotion: z, backUvMatrix: z,
			backUvOffset: z, dissolve: z, dissolveEdge: z, flipbookGrid: grid, flipbookPlay: play,
			distanceFade: z, colorKey: z, sinusDeform: z,
		},
		movingEmissiveMaterialParams: {
			material: z, materialColor: z, uvMatrix: z, uvMotion: z, backUvMatrix: z,
			backUvOffset: z, dissolve: z, dissolveEdge: z, flipbookGrid: grid, flipbookPlay: play,
			distanceFade: z, colorKey: z, sinusDeform: z, emissive: z,
		},
		frameParams: { frame: vec4f(time, 0.0, 0.0, 0.0), cameraPosition: z, envParams: z },
	};
}

test "a lit flipbook split across the stages samples what the inline flipbook samples" {
	const grid = flipbookGrid();
	const uv = middle();
	const sample: SampleUv = { baseUv: uv, nextUv: uv, blend: 0.0 };
	const plays = [vec4f(0.0, 0.0, 1.0, 1.0), vec4f(0.0, 0.0, 0.0, 1.0), vec4f(1.0, 2.7, 1.0, 0.0)];
	const times: float32[] = [0.75, 1.25, 2.25];
	for (const emissive of [false, true]) {
		const key: UvTransformKey = { emissive: emissive };
		for (const play of plays) {
			for (const time of times) {
				const b = flipbookBindings(grid, play, time);
				const split = uvFlipbook(sample, b, key, flipbookFrames({ uv: uv }, b, key));
				const inline = flipbookUvs(uv, grid, play, time);
				assert nearUv(split.baseUv, inline.xy) && nearUv(split.nextUv, inline.zw),
					"split frames match the inline frames";
				assert within(split.blend, flipbookBlend(grid, play, time)),
					"split blend matches the inline blend";
			}
		}
		const off = flipbookBindings(vec4f(0.0), plays[0], 1.25);
		const still = uvFlipbook(sample, off, key, flipbookFrames({ uv: uv }, off, key));
		assert nearUv(still.baseUv, uv) && nearUv(still.nextUv, uv) && still.blend == 0.0,
			"an empty grid leaves the uv still";
	}
}

test "a distance fade rises over its near pair, falls over its far pair, and an empty pair is off" {
	const range = vec4f(2.0, 4.0, 10.0, 20.0);
	assert within(distanceFade(1.0, range), 0.0) && within(distanceFade(3.0, range), 0.5),
		"the near pair rises";
	assert within(distanceFade(5.0, range), 1.0) && within(distanceFade(15.0, range), 0.5),
		"full between the pairs, falling over the far pair";
	assert within(distanceFade(25.0, range), 0.0), "gone past the far pair";
	assert distanceFade(0.0, vec4f(0.0)) == 1.0 && distanceFade(100.0, vec4f(0.0)) == 1.0,
		"an empty range is off";
	assert distanceFade(100.0, vec4f(2.0, 4.0, 0.0, 0.0)) == 1.0, "an empty far pair is off";
}

test "a sine wave moves u by its amplitude along v and the time, and no amplitude is still" {
	const deform = vec4f(2.0, 3.0, 0.1, 0.0);
	assert nearUv(sinusUv(vec2f(0.25, 0.0), deform, 0.0), vec2f(0.25, 0.0)), "zero phase";
	assert nearUv(sinusUv(vec2f(0.25, 0.5), deform, 0.0), vec2f(0.25 + 0.1 * 0.997495, 0.5)),
		"phase from v";
	assert nearUv(sinusUv(vec2f(0.25, 0.0), deform, 0.25), vec2f(0.25 + 0.1 * 0.479426, 0.0)),
		"phase from time";
	assert nearUv(sinusUv(vec2f(0.4, 0.7), vec4f(2.0, 3.0, 0.0, 0.0), 5.0), vec2f(0.4, 0.7)),
		"no amplitude";
}

test "a colour key discards only its own texel, and a key with no alpha keys nothing" {
	const magenta = vec4f(1.0, 0.0, 1.0, 1.0);
	assert colorKeyed(vec4f(1.0, 0.0, 1.0, 1.0), magenta), "the exact texel";
	assert colorKeyed(vec4f(1.0, 0.001, 1.0, 1.0), magenta), "within tolerance";
	assert !colorKeyed(vec4f(1.0, 0.01, 1.0, 1.0), magenta), "past tolerance";
	assert !colorKeyed(vec4f(1.0, 0.0, 1.0, 0.5), magenta), "a different alpha";
	assert !colorKeyed(vec4f(0.0), vec4f(0.0)), "a key with no alpha";
}

test "a straight texel divides the colour by its alpha, and a clear texel stays clear" {
	const t = straightTexel(vec4f(0.25, 0.5, 0.125, 0.5));
	assert near(t.rgb, vec3f(0.5, 1.0, 0.25)) && within(t.a, 0.5);
	assert near(straightTexel(vec4f(0.3, 0.2, 0.1, 0.0)).rgb, vec3f(0.0));
}

function skinBindings(): VertexBindings {
	let rows: Vec4f[192] = [vec4f(0.0)];
	for (let i = 0; i < 64; i++) {
		rows[i * 3] = vec4f(1.0, 0.0, 0.0, 0.0);
		rows[i * 3 + 1] = vec4f(0.0, 1.0, 0.0, 0.0);
		rows[i * 3 + 2] = vec4f(0.0, 0.0, 1.0, 0.0);
	}
	rows[0] = vec4f(0.0, -1.0, 0.0, 2.0);
	rows[1] = vec4f(1.0, 0.0, 0.0, 3.0);
	rows[2] = vec4f(0.0, 0.0, 1.0, 4.0);
	rows[3] = vec4f(2.0, 0.0, 0.0, -1.0);
	rows[4] = vec4f(0.0, 3.0, 0.0, 1.0);
	rows[5] = vec4f(0.0, 0.0, 4.0, -2.0);
	return {
		keptRows: [], jointRows: [], morphWeights: [], morphOffsets: [], morphDescriptors: [],
		vertexParams: { viewProj: identity(), cameraRight: none(), cameraUp: none(), cameraPosition: none() },
		skinParams: { skinRows: rows },
	};
}

test "a vertex takes its world from the instance row and its colour times the row's colour" {
	const out = litTexturedVs({
		position: vec3f(1.0, 2.0, 3.0), normal: vec3f(1.0, 0.0, 0.0), uv: vec2f(0.0),
		color: vec4f(1.0, 0.5, 0.25, 1.0), tangent: vec4f(0.0, 1.0, 0.0, 1.0),
		instanceRow0: vec4f(-1.0, 0.0, 0.0, 10.0), instanceRow1: vec4f(0.0, 2.0, 0.0, 20.0),
		instanceRow2: vec4f(0.0, 0.0, 1.0, 30.0), instanceColor: vec4f(0.5, 1.0, 1.0, 0.5),
	}, {
		keptRows: [], jointRows: [], morphWeights: [], morphOffsets: [], morphDescriptors: [],
		vertexParams: {
			viewProj: identity(), cameraRight: none(), cameraUp: none(), cameraPosition: none(),
		},
	}, { ...plainKey(), normalMap: true });
	assert near(out.worldPosition, vec3f(9.0, 24.0, 33.0)) && near(out.clip.xyz, out.worldPosition);
	assert within(out.worldNormal.y, 0.0) && within(out.worldNormal.z, 0.0);
	assert near(out.worldTangent.xyz, vec3f(0.0, 2.0, 0.0)) && within(out.worldTangent.w, -1.0);
	assert near(out.baseColor.rgb, vec3f(0.5, 0.5, 0.25)) && within(out.baseColor.a, 0.5);
}

test "generated skin vertices share weighted rows, cofactor normals and no instance row" {
	const b = skinBindings();
	const key: LitKey = { ...plainKey(), skinned: true, normalMap: true };
	const input: TexturedAttributes = {
		position: vec3f(2.0, -1.0, 0.5), normal: vec3f(1.0, 2.0, 3.0),
		color: vec4f(0.2, 0.4, 0.6, 0.8), uv: vec2f(0.25, 0.75),
		tangent: vec4f(1.0, 0.0, 0.0, -1.0),
		skinJoints: vec4f(0.0, 1.0, 0.0, 0.0), skinWeights: vec4f(0.25, 0.75, 0.0, 0.0),
	};
	const lit = litVs({
		position: input.position, normal: input.normal, color: input.color,
		skinJoints: input.skinJoints, skinWeights: input.skinWeights,
	}, b, key);
	const textured = litTexturedVs(input, b, key);
	for (const normalMrt of [false, true]) {
		const unlit = unlitTexturedVs(input, b, { ...key, normalMrt: normalMrt });
		assert near(unlit.clip.xyz, vec3f(3.0, -0.25, 1.125)) && within(unlit.clip.w, 1.0);
		assert near(unlit.worldNormal, vec3f(5.6875, 10.5625, 10.3125));
		assert nearUv(unlit.surfaceUv, input.uv) && near(unlit.baseColor.rgb, input.color.rgb);
	}
	assert near(lit.worldPosition, vec3f(3.0, -0.25, 1.125));
	assert near(textured.worldPosition, lit.worldPosition) && near(textured.clip.xyz, lit.clip.xyz);
	assert near(lit.worldNormal, vec3f(5.6875, 10.5625, 10.3125));
	assert near(textured.worldNormal, lit.worldNormal);
	assert near(textured.worldTangent.xyz, vec3f(1.5, 0.25, 0.0));
	assert within(textured.worldTangent.w, -1.0) && nearUv(textured.surfaceUv, input.uv);
	assert near(lit.baseColor.rgb, input.color.rgb) && within(lit.baseColor.a, input.color.a);
}

test "generated skin normals keep the determinant sign for a mirrored palette" {
	let b = skinBindings();
	b.skinParams.skinRows[0] = vec4f(-1.0, 0.0, 0.0, 0.0);
	b.skinParams.skinRows[1] = vec4f(0.0, 2.0, 0.0, 0.0);
	b.skinParams.skinRows[2] = vec4f(0.0, 0.0, 3.0, 0.0);
	const out = litVs({
		position: vec3f(2.0, -1.0, 0.5), normal: vec3f(1.0, 0.0, 0.0),
		color: vec4f(1.0), skinJoints: vec4f(0.0), skinWeights: vec4f(1.0, 0.0, 0.0, 0.0),
	}, b, { ...plainKey(), skinned: true });
	assert near(out.worldPosition, vec3f(-2.0, -2.0, 1.5));
	assert near(out.worldNormal, vec3f(-6.0, 0.0, 0.0));
	const textured = litTexturedVs({
		position: vec3f(2.0, -1.0, 0.5), normal: vec3f(1.0, 0.0, 0.0),
		uv: vec2f(0.0), color: vec4f(1.0), tangent: vec4f(0.0, 1.0, 0.0, 1.0),
		skinJoints: vec4f(0.0), skinWeights: vec4f(1.0, 0.0, 0.0, 0.0),
	}, b, { ...plainKey(), skinned: true, normalMap: true });
	assert near(textured.worldNormal, out.worldNormal);
	assert near(textured.worldTangent.xyz, vec3f(0.0, 2.0, 0.0));
	assert within(textured.worldTangent.w, -1.0);
}
