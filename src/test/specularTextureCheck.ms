// The specular-texture key: a pbr surface's specular tint times a texel of the material's 2d
// texture at the slot a cube map reads, run on the CPU through litTexturedFs.

import { Mat4x4f, Texture2d, Vec3f, Vec4f, mat4x4f, vec2f, vec3f, vec4f } from "../shader/std";
import {
	Preset,
	Program,
	ProgramError,
	ProgramKey,
	SPECULAR_SAMPLER_SLOT,
	SPECULAR_VIEW_SLOT,
	REFLECTION_SAMPLER_SLOT,
	REFLECTION_VIEW_SLOT,
	castIn,
	declares,
	drawnIn,
} from "../void3d/gpu3d";
import { Material, Phase, rawSampler, rawView } from "../void3d/material";
import { RenderState } from "../gpu/state";
import { LitBindings, LitKey, litTexturedFs } from "../void3d/shader3d";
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

const BASE: Vec4f = vec4f(0.9, 0.5, 0.25, 1.0);
const TEXEL: Vec3f = vec3f(0.5, 1.0, 0.25);

function litBindings(specular: Vec4f, texel: Vec3f): LitBindings {
	const lights: SceneLights = sceneLights(vec4f(0.25, 0.3, 0.4, 0.0),
		vec4f(0.6, 0.0, 0.8, 1.0), vec4f(1.0, 1.0, 1.0, 1.0), []);
	return {
		pbrMaterialParams: {
			material: vec4f(0.0, 0.0, 0.0, 0.5),
			materialColor: vec4f(1.0, 1.0, 1.0, 1.0),
			pbr: vec4f(0.0, 0.3, 1.0, 0.0),
			specular: specular,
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
		specularTexture: { width: 1, height: 1, texels: [texel.x, texel.y, texel.z, 1.0] },
		mapTexture6: { width: 0, height: 0, texels: [] },
		reflectionSampler: { nearest: true },
	};
}

function shaded(key: LitKey, specular: Vec4f, texel: Vec3f): Vec4f {
	return litTexturedFs({
		worldPosition: vec3f(0.5, 0.5, 0.5), worldNormal: vec3f(0.0, 0.0, 1.0),
		surfaceUv: vec2f(0.5, 0.5), baseColor: BASE, frontFacing: true,
	}, litBindings(specular, texel), key).color;
}

function same(a: Vec4f, b: Vec4f): boolean {
	return a.x == b.x && a.y == b.y && a.z == b.z && a.w == b.w;
}

test "a specular texel scales the tint as a material tint of that colour does" {
	const white: Vec4f = vec4f(1.0, 1.0, 1.0, 1.0);
	const textured: Vec4f = shaded({ pbr: true, specularTexture: true }, white, TEXEL);
	assert same(textured, shaded({ pbr: true }, vec4f(TEXEL.x, TEXEL.y, TEXEL.z, 1.0), TEXEL));
	assert !same(textured, shaded({ pbr: true }, white, TEXEL));
}

test "a black specular texel leaves no dielectric highlight and a white one the plain surface" {
	const white: Vec4f = vec4f(1.0, 1.0, 1.0, 1.0);
	const black: Vec3f = vec3f(0.0, 0.0, 0.0);
	assert same(shaded({ pbr: true, specularTexture: true }, white, black),
		shaded({ pbr: true }, vec4f(1.0, 1.0, 1.0, 0.0), black));
	assert same(shaded({ pbr: true, specularTexture: true }, white, vec3f(1.0, 1.0, 1.0)),
		shaded({ pbr: true }, white, black));
	assert !same(shaded({ pbr: true, specularTexture: true }, white, black),
		shaded({ pbr: true }, white, black));
}

test "a specular-texture key is declared on the textured pbr programs, draws forward and casts plain" {
	const plain: ProgramKey = ProgramKey.of(Program.LitTextured).withPbr();
	for (const cutout of [false, true]) {
		for (const shadowed of [false, true]) {
			let base: ProgramKey = plain;
			if (cutout) { base = base.withCutout(); }
			if (shadowed) { base = base.withShadowed(); }
			const key: ProgramKey = base.withSpecularTexture();
			assert declares(key) && key.specularTexture && key.pbr;
			assert key.bits() == (base.bits() | (1 << 25));
			assert key.describe().includes("specular-texture");
			assert drawnIn(key, Preset.Core, shadowed).ok;
			assert !drawnIn(key, Preset.PixelArt, shadowed).ok;
			const cast: Result<ProgramKey, ProgramError> = castIn(key);
			assert cast.ok && !cast.value.specularTexture && cast.value.pbr == cutout;
		}
	}
	assert !declares(plain.withNormalMap().withSpecularTexture());
}

test "a specular texture takes the slots a cube map takes, which no pbr key reads" {
	assert SPECULAR_VIEW_SLOT == REFLECTION_VIEW_SLOT && SPECULAR_SAMPLER_SLOT == REFLECTION_SAMPLER_SLOT;
	let material: Material = Material.keyed(
		ProgramKey.of(Program.LitTextured).withPbr().withSpecularTexture(), RenderState.defaults(),
		Phase.Opaque,
	);
	material.texture15 = 31;
	material.sampler8 = 32;
	assert material.rawView(SPECULAR_VIEW_SLOT) == 31 && material.rawSampler(SPECULAR_SAMPLER_SLOT) == 32;
}
