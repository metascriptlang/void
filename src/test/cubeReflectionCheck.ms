// The cube-map key: the surface colour times a cube texel along the normal, or along the view
// reflected in it, run on the CPU through the fragment stages of both presets.

import { Mat4x4f, Texture2d, TextureCube, Vec3f, Vec4f, mat4x4f, vec2f, vec3f, vec4f } from "../shader/std";
import {
	Preset,
	Program,
	ProgramError,
	ProgramKey,
	REFLECTION_SAMPLER_SLOT,
	REFLECTION_VIEW_SLOT,
	castIn,
	declares,
	drawnIn,
} from "../void3d/gpu3d";
import { Material, Phase, rawSampler, rawView } from "../void3d/material";
import { RenderState } from "../gpu/state";
import {
	LitBindings, LitKey, UnlitBindings, litFs, litTexturedFs, unlitTexturedFs,
} from "../void3d/shader3d";
import {
	pixelArtLitFs, pixelArtLitTexturedFs, pixelArtUnlitTexturedFs,
} from "../void3d/pixelArt3d";
import { oneCascade, oneLayer } from "./shadowHelpers";
import { SceneLights, sceneLights } from "./lightHelpers";

function identity(): Mat4x4f {
	return mat4x4f(
		vec4f(1.0, 0.0, 0.0, 0.0), vec4f(0.0, 1.0, 0.0, 0.0),
		vec4f(0.0, 0.0, 1.0, 0.0), vec4f(0.0, 0.0, 0.0, 1.0),
	);
}

function none(): Vec4f {
	return vec4f(0.0, 0.0, 0.0, 0.0);
}

function white(): Texture2d {
	return { width: 1, height: 1, texels: [1.0, 1.0, 1.0, 1.0] };
}

const BASE: Vec4f = vec4f(0.8, 0.6, 0.9, 0.75);
const POSITION: Vec3f = vec3f(0.5, 0.5, 0.5);
const NORMAL: Vec3f = vec3f(1.0, 0.0, 0.0);

// A 1x1 cube: faces +X, -X, +Y, -Y, +Z, -Z, each one texel.
const CUBE: TextureCube = {
	size: 1,
	texels: [
		0.5, 0.25, 0.125, 1.0,
		0.25, 0.5, 0.75, 1.0,
		0.0, 1.0, 0.5, 1.0,
		1.0, 0.0, 0.5, 1.0,
		0.75, 0.75, 0.25, 1.0,
		0.125, 0.5, 1.0, 1.0,
	],
};
const FACE_X: Vec3f = vec3f(0.5, 0.25, 0.125);
const FACE_BACK: Vec3f = vec3f(0.125, 0.5, 1.0);

function same(a: Vec4f, b: Vec4f): boolean {
	return a.x == b.x && a.y == b.y && a.z == b.z && a.w == b.w;
}

function litBindings(): LitBindings {
	const lights: SceneLights = sceneLights(vec4f(1.0, 1.0, 1.0, 0.0), none(), none(), []);
	return {
		materialParams: {
			material: vec4f(0.0, 0.0, 0.0, 0.5),
			materialColor: vec4f(1.0, 1.0, 1.0, 1.0),
		},
		pbrMaterialParams: {
			material: none(), materialColor: vec4f(1.0, 1.0, 1.0, 1.0), pbr: vec4f(0.0, 0.5, 1.0, 0.0),
			uvMatrix: none(), uvMotion: none(), parallax: none(), specular: none(),
		},
		lightParams: lights.lightParams,
		lightRecords: lights.lightRecords,
		clusterRecords: lights.clusterRecords,
		clusterIndices: lights.clusterIndices,
		frameParams: {
			frame: vec4f(0.0, 1.0, 0.0, 0.0),
			cameraPosition: vec4f(0.5, 0.0, 2.0, 0.0),
		},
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
		reflectionTexture: CUBE,
		specularTexture: { width: 0, height: 0, texels: [] },
		mapTexture6: { width: 0, height: 0, texels: [] },
		reflectionSampler: { nearest: true },
	};
}

function lit(key: LitKey, base: Vec4f): Vec4f {
	return litFs({
		worldPosition: POSITION, worldNormal: NORMAL, baseColor: base, frontFacing: true,
	}, litBindings(), key).color;
}

function litTextured(key: LitKey, base: Vec4f): Vec4f {
	return litTexturedFs({
		worldPosition: POSITION, worldNormal: NORMAL, surfaceUv: vec2f(0.5, 0.5),
		baseColor: base, frontFacing: true,
	}, litBindings(), key).color;
}

function unlitBindings(texel: Vec4f): UnlitBindings {
	const lit: LitBindings = litBindings();
	return {
		unlitMaterialParams: {
			material: lit.materialParams.material, materialColor: lit.materialParams.materialColor,
		},
		frameParams: lit.frameParams,
		shadowParams: lit.shadowParams, shadowMap: lit.shadowMap, shadowDepthMap: lit.shadowDepthMap,
		baseTexture: { width: 1, height: 1, texels: [texel.x, texel.y, texel.z, texel.w] },
		baseSampler: { nearest: true }, backTexture: white(), dissolveTexture: white(),
		dissolveSampler: { nearest: true }, reflectionTexture: CUBE,
		reflectionSampler: { nearest: true },
	};
}

function unlit(key: LitKey, texel: Vec4f): Vec4f {
	return unlitTexturedFs({
		worldPosition: POSITION, worldNormal: NORMAL, surfaceUv: vec2f(0.5, 0.5),
		baseColor: vec4f(1.0, 1.0, 1.0, 1.0), frontFacing: true,
	}, unlitBindings(texel), key).color;
}

// Colour of each pixel-art stage: lit, textured, then unlit, whose colour is its texel.
function pixelArt(key: LitKey, base: Vec4f): Vec4f[] {
	const at = vec2f(0.5, 0.5);
	return [
		pixelArtLitFs({
			worldPosition: POSITION, worldNormal: NORMAL, baseColor: base, depth01: 0.5,
			frontFacing: true,
		}, litBindings(), key).color,
		pixelArtLitTexturedFs({
			worldTangent: none(), worldPosition: POSITION, worldNormal: NORMAL, surfaceUv: at,
			baseColor: base, depth01: 0.5, frontFacing: true,
		}, litBindings(), key).color,
		pixelArtUnlitTexturedFs({
			worldPosition: POSITION, worldNormal: NORMAL, surfaceUv: at,
			baseColor: vec4f(1.0, 1.0, 1.0, 1.0), depth01: 0.5, frontFacing: true,
		}, unlitBindings(base), key).color,
	];
}

function times(base: Vec4f, face: Vec3f): Vec4f {
	return vec4f(base.x * face.x, base.y * face.y, base.z * face.z, base.w);
}

test "a cube-map surface lights its colour times the texel along the normal" {
	assert same(lit({ cubeMap: true }, BASE), lit({}, times(BASE, FACE_X)));
	assert same(litTextured({ cubeMap: true }, BASE), litTextured({}, times(BASE, FACE_X)));
	assert !same(lit({ cubeMap: true }, BASE), lit({}, BASE));
}

test "a reflecting cube map reads the view reflected in the normal, which a plain one does not" {
	const reflected: Vec4f = lit({ cubeMap: true, cubeReflection: true }, BASE);
	assert same(reflected, lit({}, times(BASE, FACE_BACK)));
	assert same(litTextured({ cubeMap: true, cubeReflection: true }, BASE),
		litTextured({}, times(BASE, FACE_BACK)));
	assert !same(reflected, lit({ cubeMap: true }, BASE));
}

test "an unlit surface and every pixel-art one multiply their colour by the same texel" {
	const along: LitKey = { cubeMap: true };
	const reflected: LitKey = { cubeMap: true, cubeReflection: true };
	assert same(unlit(along, BASE), unlit({}, times(BASE, FACE_X)));
	assert same(unlit(reflected, BASE), unlit({}, times(BASE, FACE_BACK)));
	assert !same(unlit(along, BASE), unlit({}, BASE));
	const bare: Vec4f[] = pixelArt({}, BASE);
	const alongReference: Vec4f[] = pixelArt({}, times(BASE, FACE_X));
	const reflectedReference: Vec4f[] = pixelArt({}, times(BASE, FACE_BACK));
	for (let stage = 0; stage < bare.length; stage++) {
		assert same(pixelArt(along, BASE)[stage], alongReference[stage]);
		assert same(pixelArt(reflected, BASE)[stage], reflectedReference[stage]);
		assert !same(alongReference[stage], bare[stage]);
	}
}

test "a pbr surface multiplies its base colour by the cube texel, as Heaps' pixelColor" {
	const pbr: LitKey = { pbr: true };
	assert same(lit({ ...pbr, cubeMap: true }, BASE), lit(pbr, times(BASE, FACE_X)));
	assert same(litTextured({ ...pbr, cubeMap: true, cubeReflection: true }, BASE),
		litTextured(pbr, times(BASE, FACE_BACK)));
	assert !same(lit({ ...pbr, cubeMap: true }, BASE), lit(pbr, BASE));
	for (const program of [Program.Lit, Program.LitTextured]) {
		const key: ProgramKey = ProgramKey.of(program).withPbr().withCubeMap(true);
		assert declares(key) && declares({ ...key, shadowed: true });
		assert declares({ ...key, shadowed: true, shadowPcf5: true });
	}
}

test "a cube-map key is declared in the lit and unlit programs, in both presets and with a normal target, and casts as its plain caster" {
	for (const program of [Program.Lit, Program.LitTextured, Program.UnlitTextured]) {
		const plain: ProgramKey = ProgramKey.of(program);
		for (const reflection of [false, true]) {
			for (const shadowed of [false, true]) {
				const base: ProgramKey = shadowed ? plain.withShadowed() : plain;
				const key: ProgramKey = base.withCubeMap(reflection);
				assert declares(key) && key.cubeMap && key.cubeReflection == reflection;
				assert key.bits() == (base.bits() | (1 << 22) | (reflection ? 1 << 23 : 0));
				assert key.describe().includes(reflection ? "cube-reflection" : "cube-map");
				assert drawnIn(key, Preset.Core, shadowed).ok;
				assert drawnIn(key, Preset.PixelArt, shadowed, false, true).ok;
				assert drawnIn(key, Preset.Core, shadowed, true, true).ok;
				const cast: Result<ProgramKey, ProgramError> = castIn(key);
				assert cast.ok && !cast.value.cubeMap && !cast.value.cubeReflection;
			}
		}
	}
}

test "a material names its cube as the raw view and sampler of the last slots" {
	assert REFLECTION_VIEW_SLOT == 15 && REFLECTION_SAMPLER_SLOT == 8;
	let material: Material = Material.keyed(
		ProgramKey.of(Program.Lit).withCubeMap(false), RenderState.defaults(), Phase.Opaque,
	);
	assert material.rawView(REFLECTION_VIEW_SLOT) == 0 && material.rawSampler(REFLECTION_SAMPLER_SLOT) == 0;
	material.texture15 = 21;
	material.sampler8 = 22;
	assert material.rawView(REFLECTION_VIEW_SLOT) == 21 && material.rawSampler(REFLECTION_SAMPLER_SLOT) == 22;
	assert material.rawView(5) == 0 && material.rawSampler(1) == 0;
}
