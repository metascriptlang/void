// The colour-transform key: Heaps' ColorMatrix and ColorAdd on the surface colour of the lit,
// unlit and pixel-art programs, run on the CPU against colorMatrixPass.ms materialColorMatrixRaw.

import { Mat4, Vec4, identity as identityMat4, vec3, vec4 } from "../math/math3d";
import { Mat4x4f, Texture2d, Vec4f, mat4x4f, vec2f, vec3f, vec4f } from "../shader/std";
import {
	COLOR_TRANSFORM_ADD,
	COLOR_TRANSFORM_LENGTH,
	COLOR_TRANSFORM_MATRIX,
	EMISSIVE_LENGTH,
	MATERIAL_UNIFORM_LENGTH,
	MATERIAL_UNIFORM_SLOT,
	PBR_MATERIAL_UNIFORM_LENGTH,
	Preset,
	Program,
	ProgramError,
	ProgramKey,
	UNLIT_MATERIAL_UNIFORM_LENGTH,
	castIn,
	colorTransformBase,
	declares,
	drawnIn,
	uniformBlockLength,
} from "../void3d/gpu3d";
import { appendColorTransform, pbrBlock } from "../void3d/material";
import { materialColorMatrixRaw } from "../void3d/colorMatrixPass";
import {
	LitBindings,
	LitKey,
	UnlitBindings,
	colorTransformed,
	litFs,
	litTexturedFs,
	toneMapped,
	unlitShade,
	unlitTexturedFs,
} from "../void3d/shader3d";
import { pixelArtLitFs } from "../void3d/pixelArt3d";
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

function same(a: Vec4f, b: Vec4f): boolean {
	return a.x == b.x && a.y == b.y && a.z == b.z && a.w == b.w;
}

function close(a: Vec4f, b: Vec4): boolean {
	return Math.abs(a.x - b.x) < 0.000002 && Math.abs(a.y - b.y) < 0.000002 &&
		Math.abs(a.z - b.z) < 0.000002 && Math.abs(a.w - b.w) < 0.000002;
}

// The block floats appendColorTransform writes, read back as the shader's uniform reads them.
function transformOf(matrix: Mat4, add: Vec4f): Mat4x4f {
	const key: ProgramKey = ProgramKey.of(Program.Lit).withColorTransform();
	let values: Vec<float32> = new Array(MATERIAL_UNIFORM_LENGTH);
	appendColorTransform(values, key, matrix, vec3(add.x, add.y, add.z));
	const at: int32 = MATERIAL_UNIFORM_LENGTH + COLOR_TRANSFORM_MATRIX;
	return mat4x4f(
		vec4f(values[at], values[at + 1], values[at + 2], values[at + 3]),
		vec4f(values[at + 4], values[at + 5], values[at + 6], values[at + 7]),
		vec4f(values[at + 8], values[at + 9], values[at + 10], values[at + 11]),
		vec4f(values[at + 12], values[at + 13], values[at + 14], values[at + 15]),
	);
}

function saturation(): Mat4 {
	return identityMat4().colorSaturated(-0.6);
}

const ADD: Vec4f = vec4f(0.1, -0.05, 0.2, 0.0);
const BASE: Vec4f = vec4f(0.8, 0.4, 0.1, 0.75);
const NO_ADD: Vec4f = vec4f(0.0, 0.0, 0.0, 0.0);

function litBindings(matrix: Mat4x4f, add: Vec4f): LitBindings {
	const lights: SceneLights = sceneLights(vec4f(1.0, 1.0, 1.0, 0.0), none(), none(), []);
	return {
		materialParams: {
			material: vec4f(0.0, 0.0, 0.0, 0.5),
			materialColor: vec4f(1.0, 1.0, 1.0, 1.0),
		},
		colorTransformMaterialParams: {
			material: vec4f(0.0, 0.0, 0.0, 0.5),
			materialColor: vec4f(1.0, 1.0, 1.0, 1.0),
			colorMatrix: matrix,
			colorAdd: add,
		},
		pbrMaterialParams: {
			material: vec4f(0.0, 0.0, 0.0, 0.5),
			materialColor: vec4f(1.0, 1.0, 1.0, 1.0),
			pbr: vec4f(0.0, 0.6, 1.0, 0.0),
			specular: vec4f(1.0, 1.0, 1.0, 0.5),
		},
		pbrColorTransformMaterialParams: {
			material: vec4f(0.0, 0.0, 0.0, 0.5),
			materialColor: vec4f(1.0, 1.0, 1.0, 1.0),
			pbr: vec4f(0.0, 0.6, 1.0, 0.0),
			specular: vec4f(1.0, 1.0, 1.0, 0.5),
			colorMatrix: matrix,
			colorAdd: add,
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
		reflectionTexture: { size: 0, texels: [] },
		specularTexture: { width: 0, height: 0, texels: [] },
		mapTexture6: { width: 0, height: 0, texels: [] },
	};
}

function unlitBindings(matrix: Mat4x4f, add: Vec4f): UnlitBindings {
	return {
		unlitMaterialParams: {
			material: vec4f(0.0, 0.0, 0.0, 0.5),
			materialColor: vec4f(1.0, 1.0, 1.0, 1.0),
		},
		colorTransformUnlitMaterialParams: {
			material: vec4f(0.0, 0.0, 0.0, 0.5),
			materialColor: vec4f(1.0, 1.0, 1.0, 1.0),
			colorMatrix: matrix,
			colorAdd: add,
		},
		frameParams: { frame: vec4f(0.0, 1.0, 0.0, 0.0) },
		shadowMap: oneLayer(white()),
		shadowDepthMap: { width: 0, height: 0, layers: 0, texels: [] },
		baseTexture: { width: 1, height: 1, texels: [0.9, 0.5, 0.3, 0.8] },
		baseSampler: { nearest: true },
		backTexture: white(),
		dissolveTexture: white(),
		dissolveSampler: { nearest: true },
		reflectionTexture: { size: 0, texels: [] },
	};
}

function lit(key: LitKey, base: Vec4f, b: LitBindings): Vec4f {
	return litFs({
		worldPosition: vec3f(0.5, 0.5, 0.5), worldNormal: vec3f(0.0, 0.0, 1.0),
		baseColor: base, frontFacing: true,
	}, b, key).color;
}

function litTextured(key: LitKey, base: Vec4f, b: LitBindings): Vec4f {
	return litTexturedFs({
		worldPosition: vec3f(0.5, 0.5, 0.5), worldNormal: vec3f(0.0, 0.0, 1.0),
		surfaceUv: vec2f(0.5, 0.5), baseColor: base, frontFacing: true,
	}, b, key).color;
}

function pixelArt(key: LitKey, base: Vec4f, b: LitBindings): Vec4f {
	return pixelArtLitFs({
		worldPosition: vec3f(0.5, 0.5, 0.5), worldNormal: vec3f(0.0, 0.0, 1.0),
		baseColor: base, depth01: 0.5, frontFacing: true,
	}, b, key).color;
}

function unlit(key: LitKey, b: UnlitBindings): Vec4f {
	return unlitTexturedFs({
		worldNormal: vec3f(0.0, 0.0, 1.0), surfaceUv: vec2f(0.5, 0.5), baseColor: BASE,
		frontFacing: true,
	}, b, key).color;
}

test "the colour transform is ColorMatrix then ColorAdd, as the CPU oracle reads them" {
	const matrix: Mat4x4f = transformOf(saturation(), ADD);
	const oracle = materialColorMatrixRaw(vec4(BASE.x, BASE.y, BASE.z, BASE.w), saturation());
	assert oracle.ok;
	if (!oracle.ok) { unreachable; }
	const added: Vec4 = vec4(oracle.value.x + ADD.x, oracle.value.y + ADD.y,
		oracle.value.z + ADD.z, oracle.value.w);
	assert close(colorTransformed(BASE, matrix, ADD), added);
	const skewed: Mat4 = {
		m11: 1.0, m12: 0.5, m13: -0.25, m14: 0.25, m21: -0.5, m22: 1.0, m23: 0.5, m24: -0.125,
		m31: 0.25, m32: -0.25, m33: 1.0, m34: 0.5, m41: 0.125, m42: 0.25, m43: -0.125, m44: 0.75,
	};
	const raw = materialColorMatrixRaw(vec4(BASE.x, BASE.y, BASE.z, BASE.w), skewed);
	assert raw.ok;
	if (raw.ok) { assert close(colorTransformed(BASE, transformOf(skewed, NO_ADD), NO_ADD), raw.value); }
}

test "an identity matrix and no add leave every surface program's colour to the bit" {
	const b: LitBindings = litBindings(transformOf(identityMat4(), NO_ADD), NO_ADD);
	assert same(colorTransformed(BASE, identity(), NO_ADD), BASE);
	assert same(lit({ colorTransform: true }, BASE, b), lit({}, BASE, b));
	assert same(litTextured({ colorTransform: true }, BASE, b), litTextured({}, BASE, b));
	assert same(lit({ pbr: true, colorTransform: true }, BASE, b), lit({ pbr: true }, BASE, b));
	assert same(pixelArt({ colorTransform: true }, BASE, b), pixelArt({}, BASE, b));
	const u: UnlitBindings = unlitBindings(identity(), NO_ADD);
	assert same(unlit({ colorTransform: true }, u), unlit({}, u));
}

test "a lit, pbr and pixel-art surface lights the transformed colour, before the light" {
	const matrix: Mat4x4f = transformOf(saturation(), ADD);
	const b: LitBindings = litBindings(matrix, ADD);
	const moved: Vec4f = colorTransformed(BASE, matrix, ADD);
	assert !same(moved, BASE);
	assert same(lit({ colorTransform: true }, BASE, b), lit({}, moved, b));
	assert same(litTextured({ colorTransform: true }, BASE, b), litTextured({}, moved, b));
	assert same(lit({ pbr: true, colorTransform: true }, BASE, b), lit({ pbr: true }, moved, b));
	assert same(pixelArt({ colorTransform: true }, BASE, b), pixelArt({}, moved, b));
	assert !same(lit({ colorTransform: true }, BASE, b), lit({}, BASE, b));
}

test "an unlit surface takes the transform on its shaded colour, before the tone map" {
	const matrix: Mat4x4f = transformOf(saturation(), ADD);
	const u: UnlitBindings = unlitBindings(matrix, ADD);
	const shaded: Vec4f = unlitShade(vec4f(0.9, 0.5, 0.3, 0.8), BASE, vec4f(1.0, 1.0, 1.0, 1.0), 1.0);
	const moved: Vec4f = colorTransformed(shaded, matrix, ADD);
	const expected: Vec4f = vec4f(toneMapped(moved.rgb, vec4f(0.0, 1.0, 0.0, 0.0)), moved.a);
	assert same(unlit({ colorTransform: true }, u), expected);
	assert !same(unlit({ colorTransform: true }, u), unlit({}, u));
}

test "the transform's floats follow the key's own block, which keeps its offsets" {
	const plain: ProgramKey = ProgramKey.of(Program.Lit).withColorTransform();
	assert plain.bits() == (ProgramKey.of(Program.Lit).bits() | (1 << 21));
	assert plain.describe().includes("colour-transform");
	assert colorTransformBase(plain) == MATERIAL_UNIFORM_LENGTH;
	const pbr: ProgramKey = ProgramKey.of(Program.LitTextured).withPbr().withColorTransform();
	assert colorTransformBase(pbr) == PBR_MATERIAL_UNIFORM_LENGTH;
	const unlitKey: ProgramKey = ProgramKey.of(Program.UnlitTextured).withColorTransform();
	assert colorTransformBase(unlitKey) == UNLIT_MATERIAL_UNIFORM_LENGTH;
	assert COLOR_TRANSFORM_ADD == COLOR_TRANSFORM_MATRIX + 16 &&
		COLOR_TRANSFORM_LENGTH == COLOR_TRANSFORM_ADD + 4 && EMISSIVE_LENGTH == 4;
	const block = pbrBlock(pbr, { metalness: 0.0, roughness: 0.5, occlusion: 1.0 });
	assert block.ok;
	if (!block.ok) { unreachable; }
	let values: Vec<float32> = block.value;
	appendColorTransform(values, pbr, saturation(), vec3(0.1, -0.05, 0.2));
	assert (values.length as int32) == PBR_MATERIAL_UNIFORM_LENGTH + COLOR_TRANSFORM_LENGTH;
	assert values[PBR_MATERIAL_UNIFORM_LENGTH + COLOR_TRANSFORM_ADD + 1] == -0.05;
	for (const key of [plain, pbr, unlitKey]) {
		assert declares(key);
		assert uniformBlockLength(key, MATERIAL_UNIFORM_SLOT) ==
			colorTransformBase(key) + COLOR_TRANSFORM_LENGTH;
	}
}

test "a colour-transform key draws in both presets and casts as its plain caster" {
	for (const program of [Program.Lit, Program.LitTextured, Program.UnlitTextured]) {
		const key: ProgramKey = ProgramKey.of(program).withColorTransform();
		const forward: Result<ProgramKey, ProgramError> = drawnIn(key, Preset.Core, false, true);
		assert forward.ok && forward.value.colorTransform && forward.value.normalMrt;
		const art: Result<ProgramKey, ProgramError> = drawnIn(key, Preset.PixelArt, false);
		assert art.ok && art.value.colorTransform;
		const cast: Result<ProgramKey, ProgramError> = castIn(key);
		assert cast.ok && !cast.value.colorTransform;
	}
	const shadowed: ProgramKey = ProgramKey.of(Program.Lit).withShadowed().withColorTransform();
	assert drawnIn(shadowed, Preset.Core, true).ok && drawnIn(shadowed, Preset.PixelArt, true).ok;
	const pbr: ProgramKey = ProgramKey.of(Program.Lit).withPbr().withColorTransform();
	assert drawnIn(pbr, Preset.Core, false).ok && drawnIn(pbr.withShadowed(), Preset.Core, true).ok;
}
