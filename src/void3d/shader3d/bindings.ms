import {
	Sampler,
	SamplerComparison,
	Texture2d,
	Texture2dArray,
	Texture2dU32,
	TextureCube,
	TextureDepth2dArray,
	Vec4f,
	access,
	binding,
	feature,
	location,
	sampleType,
} from "../../shader/std";
import { PhysicalParams } from "../physicalParams";
import { FrameParams, LightParams, ShadowParams, VertexParams } from "./sceneBlocks";
import {
	ColorTransformMaterialParams,
	EmissiveMaterialParams,
	ForwardSpecularMaterialParams,
	LodBiasMaterialParams,
	MaterialParams,
	MovingEmissiveMaterialParams,
	MovingMaterialParams,
	MovingUnlitMaterialParams,
	PbrColorTransformMaterialParams,
	PbrEmissiveMaterialParams,
	PbrMaterialParams,
	UnlitMaterialParams,
} from "./materialBlocks";

export struct SkinParams {
	skinRows: Vec4f[192];
}

export struct KeptRow {
	row0: Vec4f;
	row1: Vec4f;
	row2: Vec4f;
	color: Vec4f;
}

export struct JointRow {
	row0: Vec4f;
	row1: Vec4f;
	row2: Vec4f;
}

// morphStore.ms MORPH_DESCRIPTOR_WORDS and MORPH_OFFSET_FLOATS.
export struct MorphDescriptor {
	firstWeight: uint32;
	firstOffset: uint32;
	vertexCount: uint32;
	targetCount: uint32;
}

export struct MorphWeight {
	weight: float32;
}

export struct MorphOffset {
	position: Vec4f;
	normal: Vec4f;
	tangent: Vec4f;
}

export struct VertexBindings {
	@binding(0) vertexParams: VertexParams;
	@binding(7) skinParams: SkinParams;
	@binding(3) outlineParams: OutlineParams;
	@binding(14) @access(read) keptRows: KeptRow[];
	@binding(14) @access(read) jointRows: JointRow[];
	@binding(16) @access(read) morphWeights: MorphWeight[];
	@binding(17) @access(read) morphOffsets: MorphOffset[];
	@binding(18) @access(read) morphDescriptors: MorphDescriptor[];
}

// The blocks at one binding are the layouts a program key chooses between.
export struct LitBindings {
	@binding(3) materialParams: MaterialParams;
	@binding(3) movingMaterialParams: MovingMaterialParams;
	@binding(3) emissiveMaterialParams: EmissiveMaterialParams;
	@binding(3) movingEmissiveMaterialParams: MovingEmissiveMaterialParams;
	@binding(3) pbrMaterialParams: PbrMaterialParams;
	@binding(3) pbrEmissiveMaterialParams: PbrEmissiveMaterialParams;
	@binding(3) colorTransformMaterialParams: ColorTransformMaterialParams;
	@binding(3) pbrColorTransformMaterialParams: PbrColorTransformMaterialParams;
	@binding(3) lodBiasMaterialParams: LodBiasMaterialParams;
	@binding(3) forwardSpecularMaterialParams: ForwardSpecularMaterialParams;
	@binding(1) lightParams: LightParams;
	@binding(6) frameParams: FrameParams;
	@binding(5) shadowParams: ShadowParams;
	@binding(4) @sampleType(unfilterable_float) shadowMap: Texture2dArray;
	@binding(4) shadowDepthMap: TextureDepth2dArray;
	@binding(2) shadowCompareSampler: SamplerComparison;
	@binding(6) @sampleType(unfilterable_float) spotShadowMap: Texture2dArray;
	@binding(12) @sampleType(unfilterable_float) cubeShadowMap: Texture2dArray;
	@binding(13) cookieTexture: Texture2d;
	@binding(6) cookieSampler: Sampler;
	@binding(11) ambientOcclusion: Texture2d;
	@binding(0) baseTexture: Texture2d;
	@binding(0) baseSampler: Sampler;
	@binding(1) backTexture: Texture2d;
	@binding(2) dissolveTexture: Texture2d;
	@binding(1) dissolveSampler: Sampler;
	@binding(3) emissiveTexture: Texture2d;
	@binding(5) normalTexture: Texture2d;
	@binding(1) metalRoughTexture: Texture2d;
	@binding(2) occlusionTexture: Texture2d;
	@binding(7) envDiffuse: TextureCube;
	@binding(8) envSpecular: TextureCube;
	@binding(4) envSampler: Sampler;
	@binding(9) @sampleType(unfilterable_float) lightRecords: Texture2d;
	@binding(10) clusterRecords: Texture2dU32;
	@binding(15) reflectionTexture: TextureCube;
	@binding(15) specularTexture: Texture2d;
	@binding(8) reflectionSampler: Sampler;
	// physicalShader.ms alone reads these: its block, and a sampler for each of its maps 2 to 7,
	// which lie in the slots of the pbr maps, the emissive, normal and specular textures, and in
	// slot 14.
	@binding(4) physicalParams: PhysicalParams;
	@binding(1) mapSampler2: Sampler;
	@binding(7) mapSampler3: Sampler;
	@binding(8) mapSampler4: Sampler;
	@binding(9) mapSampler5: Sampler;
	@binding(14) mapTexture6: Texture2d;
	@binding(10) mapSampler6: Sampler;
	@binding(11) mapSampler7: Sampler;
}

export struct UnlitBindings {
	@binding(1) lightParams: LightParams;
	@binding(3) unlitMaterialParams: UnlitMaterialParams;
	@binding(3) movingUnlitMaterialParams: MovingUnlitMaterialParams;
	@binding(3) colorTransformUnlitMaterialParams: ColorTransformMaterialParams;
	@binding(3) lodBiasUnlitMaterialParams: LodBiasMaterialParams;
	@binding(6) frameParams: FrameParams;
	@binding(5) shadowParams: ShadowParams;
	@binding(4) @sampleType(unfilterable_float) shadowMap: Texture2dArray;
	@binding(4) shadowDepthMap: TextureDepth2dArray;
	@binding(2) shadowCompareSampler: SamplerComparison;
	@binding(0) baseTexture: Texture2d;
	@binding(0) baseSampler: Sampler;
	@binding(1) backTexture: Texture2d;
	@binding(2) dissolveTexture: Texture2d;
	@binding(1) dissolveSampler: Sampler;
	@binding(15) reflectionTexture: TextureCube;
	@binding(8) reflectionSampler: Sampler;
}

export struct LitKey {
	@feature(CUTOUT) cutout: boolean;
	@feature(SHADOWED) shadowed: boolean;
	@feature(SHADOW_PCF5) shadowPcf5: boolean;
	@feature(NO_RECORD_MAPS) noRecordMaps: boolean;
	@feature(POINT_LIGHTS_ONLY) pointLightsOnly: boolean;
	@feature(NORMAL_MRT) normalMrt: boolean;
	@feature(SKINNED) skinned: boolean;
	@feature(JOINT_STORAGE) jointStorage: boolean;
	@feature(MORPHED) morphed: boolean;
	@feature(PREMULTIPLIED) premultiplied: boolean;
	@feature(UV_TRANSFORM) uvTransform: boolean;
	@feature(BACK_TEXTURE) backTexture: boolean;
	@feature(DISSOLVE) dissolve: boolean;
	@feature(EMISSIVE) emissive: boolean;
	@feature(NORMAL_MAP) normalMap: boolean;
	@feature(PBR) pbr: boolean;
	@feature(PBR_MAPS) pbrMaps: boolean;
	@feature(OCCLUSION_UV_B) occlusionUvB: boolean;
	@feature(PARALLAX) parallax: boolean;
	@feature(COLOR_TRANSFORM) colorTransform: boolean;
	@feature(CUBE_MAP) cubeMap: boolean;
	@feature(CUBE_REFLECTION) cubeReflection: boolean;
	@feature(LOD_BIAS) lodBias: boolean;
	@feature(SPECULAR_TEXTURE) specularTexture: boolean;
	@feature(FORWARD_SPECULAR) forwardSpecular: boolean;
}

export struct LitOutput {
	@location(0) color: Vec4f;
	@location(1) @feature(NORMAL_MRT) normal: Vec4f;
}

export struct OutlineParams {
	outlineShape: Vec4f;
	outlineColor: Vec4f;
}

// gpu3d.ms DECAL_*: the tint, then fadeStart, fadeEnd, fadePower and emissive, then CENTERED,
// GAMMA_CORRECT, AUTO_ALPHA and the tone map as 1 or 0, then normalFadeStart, normalFadeEnd and
// USE_NORMAL_FADE.
export struct DecalParams {
	decalColor: Vec4f;
	decalFade: Vec4f;
	decalMode: Vec4f;
	decalNormalFade: Vec4f;
}

export struct DecalBindings {
	@binding(1) lightParams: LightParams;
	@binding(3) decalParams: DecalParams;
	@binding(6) frameParams: FrameParams;
	@binding(0) decalTexture: Texture2d;
	@binding(0) decalSampler: Sampler;
	@binding(14) @sampleType(unfilterable_float) sceneDepth: Texture2d;
}
