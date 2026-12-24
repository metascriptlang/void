// void3d's programs written as MetaScript shader functions. tools/irPrograms.ms prints them
// into programModules.ms for scripts/regen-shaders.sh; the native gate runs them on the CPU.

import {
	Mat4x4f,
	Sampler,
	SamplerComparison,
	Texture2d,
	Texture2dArray,
	TextureDepth2dArray,
	Texture2dU32,
	TextureCube,
	Vec2f,
	Vec2i,
	Vec3f,
	Vec4f,
	Vec4i,
	abs,
	access,
	acos,
	atan2,
	binding,
	builtin,
	clamp,
	cos,
	cross,
	determinant,
	discard,
	dot,
	dpdx,
	dpdy,
	exp2,
	feature,
	floor,
	exp,
	fract,
	hook,
	inverse,
	length,
	location,
	mat2x2f,
	mat4x4f,
	max,
	min,
	mix,
	normalize,
	pow,
	reflect,
	sampleType,
	sin,
	sqrt,
	textureDimensions,
	textureLoad,
	textureSample,
	textureSampleBias,
	textureSampleCompareLevel,
	textureSampleLevel,
	transpose,
	trunc,
	upperLeft3x3,
	vec2f,
	vec2i,
	vec3f,
	vec4f,
	vec4i,
} from "../shader/std";
import {
	CUBE_PCF_OFFSETS,
	CUBE_PCF_SAMPLES,
	PCF_SAMPLES,
	mapCoord,
	mapLit,
	pcfTexelOf,
	poissonOffset,
	poissonRotation,
} from "./shadowLookup";
import {
	cascadeBlendOf,
	cascadeCountOf,
	cascadeDepthOf,
	cascadeIndexOf,
	cascadeLitOf,
	cascadeReceiverOf,
	cascadeTexelOf,
} from "./cascadeShadow";
import {
	dataTexelOf, fragmentClusterOf, indexOfWord, indexTexelOf, recordTexelOf,
} from "./clusterLookup";
import { PhysicalParams } from "./physicalParams";

export struct CopyInput {
	@builtin(position) position: Vec4f;
}

export struct CopyBindings {
	@binding(0) sourceTexture: Texture2d;
}

// h3d.pass.Copy: the scene target onto the swapchain, one texel per pixel.
export function copyFs(input: CopyInput, b: CopyBindings): Vec4f {
	const size = textureDimensions(b.sourceTexture, 0);
	const p = clamp(vec2i(input.position.xy), vec2i(0, 0), size - vec2i(1, 1));
	return textureLoad(b.sourceTexture, p, 0);
}

export const PARTICLE_CORNERS: Vec2f[6] = [
	vec2f(-0.5, -0.5), vec2f(0.5, -0.5), vec2f(0.5, 0.5),
	vec2f(-0.5, -0.5), vec2f(0.5, 0.5), vec2f(-0.5, 0.5),
];

export struct ParticleVisualAttributes {
	root: Vec4f;
	shape: Vec4f;
	tile: Vec4f;
	color: Vec4f;
	velocity: Vec3f;
	look: Vec4f;
	scale: Vec4f;
	pull: Vec3f;
	emitterRight: Vec3f;
	emitterUp: Vec3f;
	@builtin(vertexIndex) index: uint32;
}

export struct ParticleVisualVaryings {
	worldPosition: Vec3f;
	towardCamera: Vec3f;
	uv: Vec2f;
	instanceColor: Vec4f;
	@builtin(position) clip: Vec4f;
}

// ParticleVisualVaryings with the corner's softDepthLine.
export struct SoftParticleVaryings {
	worldPosition: Vec3f;
	towardCamera: Vec3f;
	uv: Vec2f;
	instanceColor: Vec4f;
	depthLine: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct ParticleVisualPixelArtVaryings {
	uv: Vec2f;
	rootPosition: Vec3f;
	instanceColor: Vec4f;
	depth01: float32;
	@builtin(position) clip: Vec4f;
}

export struct LitAttributes {
	position: Vec3f;
	normal: Vec3f;
	color: Vec4f;
	@feature(MORPHED) @builtin(vertexIndex) vertexIndex: uint32;
	@feature(SKINNED) skinJoints: Vec4f;
	@feature(SKINNED) skinWeights: Vec4f;
	instanceRow0: Vec4f;
	instanceRow1: Vec4f;
	instanceRow2: Vec4f;
	instanceColor: Vec4f;
}

export struct LitResidentAttributes {
	position: Vec3f;
	normal: Vec3f;
	color: Vec4f;
	rowSlot: uint32;
}

export struct LitVaryings {
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	baseColor: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct LitFragmentInput {
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	baseColor: Vec4f;
	@builtin(frontFacing) frontFacing: boolean;
	@builtin(position) fragCoord: Vec4f;
}

export struct TexturedAttributes {
	position: Vec3f;
	normal: Vec3f;
	uv: Vec2f;
	color: Vec4f;
	@feature(NORMAL_MAP) tangent: Vec4f;
	@feature(OCCLUSION_UV_B) uvB: Vec2f;
	@feature(MORPHED) @builtin(vertexIndex) vertexIndex: uint32;
	@feature(SKINNED) skinJoints: Vec4f;
	@feature(SKINNED) skinWeights: Vec4f;
	instanceRow0: Vec4f;
	instanceRow1: Vec4f;
	instanceRow2: Vec4f;
	instanceColor: Vec4f;
}

export struct LitTexturedVaryings {
	@feature(NORMAL_MAP) worldTangent: Vec4f;
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	surfaceUv: Vec2f;
	@feature(OCCLUSION_UV_B) surfaceUvB: Vec2f;
	baseColor: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct LitTexturedFragmentInput {
	@feature(NORMAL_MAP) worldTangent: Vec4f;
	worldPosition: Vec3f;
	worldNormal: Vec3f;
	surfaceUv: Vec2f;
	@feature(OCCLUSION_UV_B) surfaceUvB: Vec2f;
	baseColor: Vec4f;
	@builtin(frontFacing) frontFacing: boolean;
	@builtin(position) fragCoord: Vec4f;
}

export struct UnlitTexturedVaryings {
	@feature(NORMAL_MRT, SHADOWED, CUBE_MAP) worldNormal: Vec3f;
	worldPosition: Vec3f;
	surfaceUv: Vec2f;
	baseColor: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct UnlitTexturedFragmentInput {
	@feature(NORMAL_MRT, SHADOWED, CUBE_MAP) worldNormal: Vec3f;
	worldPosition: Vec3f;
	surfaceUv: Vec2f;
	baseColor: Vec4f;
	@builtin(frontFacing) frontFacing: boolean;
}

export struct VertexParams {
	viewProj: Mat4x4f;
	cameraRight: Vec4f;
	cameraUp: Vec4f;
	cameraPosition: Vec4f;
}

export struct MaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
}

// gpu3d.ms MOVING_*: materialParams, then what a key with a UV transform, a back texture, a
// dissolve or a flipbook reads; the emissive blocks add the emissive vec4 (gpu3d.ms emissiveBase).
export struct MovingMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	uvMatrix: Vec4f;
	uvMotion: Vec4f;
	backUvMatrix: Vec4f;
	backUvOffset: Vec4f;
	dissolve: Vec4f;
	dissolveEdge: Vec4f;
	flipbookGrid: Vec4f;
	flipbookPlay: Vec4f;
	distanceFade: Vec4f;
	colorKey: Vec4f;
	sinusDeform: Vec4f;
}

// gpu3d.ms PBR_*: materialParams, then metalness, roughness and occlusion in x, y and z, then the
// UV transform every pbr key reads, then a parallax key's step count in x, then the specular tint
// in rgb and the reflectance in w.
export struct PbrMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	pbr: Vec4f;
	uvMatrix: Vec4f;
	uvMotion: Vec4f;
	parallax: Vec4f;
	specular: Vec4f;
}

// gpu3d.ms PBR_* then EMISSIVE_*: a pbr key that emits holds the emissive vec4 after the pbr one.
export struct PbrEmissiveMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	pbr: Vec4f;
	uvMatrix: Vec4f;
	uvMotion: Vec4f;
	parallax: Vec4f;
	specular: Vec4f;
	emissive: Vec4f;
}

// gpu3d.ms LOD_BIAS_*: a mip-bias key's block, the plain one and then the bias.
export struct LodBiasMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	lodBias: Vec4f;
}

// gpu3d.ms FORWARD_SPECULAR_*: a forward-specular key's block, the plain one and then the specular.
export struct ForwardSpecularMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	specular: Vec4f;
}

// gpu3d.ms COLOR_TRANSFORM_*: a colour-transform key's own block, then the transform's floats.
export struct ColorTransformMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	colorMatrix: Mat4x4f;
	colorAdd: Vec4f;
}

export struct PbrColorTransformMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	pbr: Vec4f;
	uvMatrix: Vec4f;
	uvMotion: Vec4f;
	parallax: Vec4f;
	specular: Vec4f;
	colorMatrix: Mat4x4f;
	colorAdd: Vec4f;
}

export struct EmissiveMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	emissive: Vec4f;
}

export struct MovingEmissiveMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	uvMatrix: Vec4f;
	uvMotion: Vec4f;
	backUvMatrix: Vec4f;
	backUvOffset: Vec4f;
	dissolve: Vec4f;
	dissolveEdge: Vec4f;
	flipbookGrid: Vec4f;
	flipbookPlay: Vec4f;
	distanceFade: Vec4f;
	colorKey: Vec4f;
	sinusDeform: Vec4f;
	emissive: Vec4f;
}

export struct UnlitMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
}

export struct MovingUnlitMaterialParams {
	material: Vec4f;
	materialColor: Vec4f;
	uvMatrix: Vec4f;
	uvMotion: Vec4f;
	backUvMatrix: Vec4f;
	backUvOffset: Vec4f;
	dissolve: Vec4f;
	dissolveEdge: Vec4f;
	flipbookGrid: Vec4f;
	flipbookPlay: Vec4f;
	distanceFade: Vec4f;
	colorKey: Vec4f;
	sinusDeform: Vec4f;
}

export struct LightParams {
	ambient: Vec4f;
	dirLight: Vec4f;
	dirColor: Vec4f;
	clusterGrid: Vec4f;
	clusterFactors: Vec4f;
	clusterView: Vec4f;
	clusterScreen: Vec4f;
	cookie: Vec4f;
	cookieMatrix: Mat4x4f;
	// The directional lights after the sun, unshadowed, Godot's DirectionalLights array
	// (scene_forward_clustered_inc.glsl:226 @cafc17a): dirCount.x of them, each a direction
	// toward the light and power, then a colour.
	dirCount: Vec4f;
	fillLights: Vec4f[7];
	fillColors: Vec4f[7];
	// gpu3d.ms LIGHT_SPOT_CASTERS and LIGHT_CUBE_CASTERS.
	spotCasters: Vec4f;
	cubeCasters: Vec4f;
}

export struct FrameParams {
	frame: Vec4f;
	cameraPosition: Vec4f;
	envParams: Vec4f;
	// gpu3d.ms FRAME_FOG_*: the distance fog, off at fogRange.w 0.
	fogColor: Vec4f;
	fogGlow: Vec4f;
	fogRange: Vec4f;
	fogInscattering: Vec4f;
}

export struct ShadowParams {
	cascadeMatrices: Mat4x4f[4];
	cascadeFar: Vec4f;
	cascadeInfo: Vec4f;
	cascadeView: Vec4f;
	cascadeFilter: Vec4f;
	spotMatrices: Mat4x4f[4];
	spotReceivers: Vec4f[4];
	spotShadow: Vec4f;
	cubeLights: Vec4f[4];
	cubeRanges: Vec4f[4];
	cubeShadow: Vec4f;
}

// The blocks at one binding are the layouts a program key chooses between.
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
	@binding(16) ambientOcclusion: Texture2d;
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
	@binding(11) clusterIndices: Texture2dU32;
	@binding(15) reflectionTexture: TextureCube;
	@binding(15) specularTexture: Texture2d;
	@binding(8) reflectionSampler: Sampler;
	// physicalShader.ms alone reads these: its block, and a sampler for each of its maps 2 to 7, which
	// lie in the slots of the pbr maps, the emissive, normal and specular textures, and in slot 14.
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

export struct SurfaceUv {
	uv: Vec2f;
}

export struct VertexUv {
	uv: Vec2f;
}

export struct FlipbookFrames {
	animatedUv: Vec2f;
	animatedUv2: Vec2f;
	blend: float32;
}

export struct SampleUv {
	baseUv: Vec2f;
	nextUv: Vec2f;
	blend: float32;
}

export struct SurfaceTexel {
	texel: Vec4f;
	surfaceUv: Vec2f;
	noise: float32;
}

export struct LitShaded {
	color: Vec4f;
	uv: Vec2f;
	noise: float32;
}

export struct LitFaded {
	color: Vec4f;
	worldPosition: Vec3f;
}

export struct EmissiveBindings {
	emissiveMaterialParams: EmissiveMaterialParams;
	movingEmissiveMaterialParams: MovingEmissiveMaterialParams;
	pbrEmissiveMaterialParams: PbrEmissiveMaterialParams;
	emissiveTexture: Texture2d;
	baseSampler: Sampler;
}

export struct EmissiveKey {
	@feature(PBR) pbr: boolean;
	@feature(UV_TRANSFORM) uvTransform: boolean;
	@feature(BACK_TEXTURE) backTexture: boolean;
	@feature(DISSOLVE) dissolve: boolean;
}

export struct DissolveBindings {
	movingMaterialParams: MovingMaterialParams;
	movingEmissiveMaterialParams: MovingEmissiveMaterialParams;
	dissolveTexture: Texture2d;
	dissolveSampler: Sampler;
}

export struct DissolveKey {
	@feature(EMISSIVE) emissive: boolean;
}

export struct UvTransformBindings {
	movingMaterialParams: MovingMaterialParams;
	movingEmissiveMaterialParams: MovingEmissiveMaterialParams;
	frameParams: FrameParams;
}

export struct UvTransformKey {
	@feature(EMISSIVE) emissive: boolean;
}

function skinRow(b: VertexBindings, joints: Vec4f, weights: Vec4f, column: int32): Vec4f {
	return b.skinParams.skinRows[(joints.x as int32) * 3 + column] * weights.x +
		b.skinParams.skinRows[(joints.y as int32) * 3 + column] * weights.y +
		b.skinParams.skinRows[(joints.z as int32) * 3 + column] * weights.z +
		b.skinParams.skinRows[(joints.w as int32) * 3 + column] * weights.w;
}

function jointStoredRow(b: VertexBindings, base: int32, joints: Vec4f, weights: Vec4f, column: int32): Vec4f {
	const x = b.jointRows[base + (joints.x as int32)];
	const y = b.jointRows[base + (joints.y as int32)];
	const z = b.jointRows[base + (joints.z as int32)];
	const w = b.jointRows[base + (joints.w as int32)];
	if (column == 0) { return x.row0 * weights.x + y.row0 * weights.y + z.row0 * weights.z + w.row0 * weights.w; }
	if (column == 1) { return x.row1 * weights.x + y.row1 * weights.y + z.row1 * weights.z + w.row1 * weights.w; }
	return x.row2 * weights.x + y.row2 * weights.y + z.row2 * weights.z + w.row2 * weights.w;
}

// A joint-storage instance carries its skin's first joint in the x of its row's first vec4, where
// a rigid instance carries its world matrix's first row.
export function skinWorld(
	b: VertexBindings, key: LitKey, row0: Vec4f, joints: Vec4f, weights: Vec4f,
): Mat4x4f {
	if (key.jointStorage) {
		const base = row0.x as int32;
		return transpose(mat4x4f(
			jointStoredRow(b, base, joints, weights, 0), jointStoredRow(b, base, joints, weights, 1),
			jointStoredRow(b, base, joints, weights, 2), vec4f(0.0, 0.0, 0.0, 1.0),
		));
	}
	return transpose(mat4x4f(
		skinRow(b, joints, weights, 0), skinRow(b, joints, weights, 1),
		skinRow(b, joints, weights, 2), vec4f(0.0, 0.0, 0.0, 1.0),
	));
}

// The vectors of a vertex a morph moves, each target's offset times its weight added before the skin
// (Bevy's mesh.wesl morph_vertex). A morphed instance names its descriptor in the x of its row's
// colour, which is white for every other instance of a node.
export struct MorphedVertex {
	position: Vec3f;
	normal: Vec3f;
	tangent: Vec3f;
}

export function morphVertex(
	b: VertexBindings, descriptor: float32, vertex: uint32, base: MorphedVertex,
): MorphedVertex {
	const named = b.morphDescriptors[descriptor as int32];
	let moved = base;
	let offsetRow: uint32 = named.firstOffset + vertex;
	const end: uint32 = named.firstWeight + named.targetCount;
	for (let at: uint32 = named.firstWeight; at < end; at++) {
		const weight = b.morphWeights[at].weight;
		if (weight != 0.0) {
			const offset = b.morphOffsets[offsetRow];
			moved.position = moved.position + offset.position.xyz * weight;
			moved.normal = moved.normal + offset.normal.xyz * weight;
			moved.tangent = moved.tangent + offset.tangent.xyz * weight;
		}
		offsetRow = offsetRow + named.vertexCount;
	}
	return moved;
}

export function instanceWorld(row0: Vec4f, row1: Vec4f, row2: Vec4f): Mat4x4f {
	return transpose(mat4x4f(
		row0, row1, row2, vec4f(0.0, 0.0, 0.0, 1.0),
	));
}

export function skinNormal(world: Mat4x4f, normal: Vec3f): Vec3f {
	const linear = upperLeft3x3(world);
	const a = cross(linear.columns[1], linear.columns[2]);
	const b = cross(linear.columns[2], linear.columns[0]);
	const c = cross(linear.columns[0], linear.columns[1]);
	const direction: float32 = dot(linear.columns[0], a) < 0.0 ? -1.0 : 1.0;
	return (a * normal.x + b * normal.y + c * normal.z) * direction;
}

// A ParticleVisual corner in world space. The instance carries its system's render mode: `look`
// is mode (0 Billboard, 1 Stretch, 2 Horizontal, 3 Vertical), alignment (0 View, 1 World,
// 2 Local, 3 Facing, 4 Velocity), pivot.z and the flags (1 allowRoll off, 2 freeform, 4 rotate
// with the stretch direction, summed); `scale` is lengthScale, velocityScale, the smallest and the
// largest size (0 for none), as fractions of the viewport width at the particle; `pull` is the
// camera's velocity times cameraVelocityScale; the emitter's axes serve Local. A zeroed instance
// is the camera-facing billboard. Each rule is Unity's, measured (docs/PARTICLES-RENDER.md A.2).
function particleVisualPoint(
	input: ParticleVisualAttributes, corner: Vec2f, b: VertexBindings,
): Vec3f {
	const root = input.root;
	const shape = input.shape;
	const velocity = input.velocity;
	const pos = root.xyz;
	const eye = b.vertexParams.cameraPosition.xyz;
	const camRight = b.vertexParams.cameraRight.xyz;
	const camUp = b.vertexParams.cameraUp.xyz;
	const camToward = cross(camRight, camUp);
	const kind = input.look;
	const scale = input.scale;
	const emitterRight = input.emitterRight;
	const emitterUp = input.emitterUp;
	let flags: float32 = kind.w;
	const rotateWith = flags >= 3.5;
	if (rotateWith) { flags = flags - 4.0; }
	const freeform = flags >= 1.5;
	if (freeform) { flags = flags - 2.0; }
	const noRoll = flags >= 0.5;
	const stretch = kind.x == 1.0;
	const pivotX = -shape.y;
	const pivotY = -shape.z;
	const pivotZ = kind.z;
	const theta = shape.w;
	const c = cos(theta);
	const s = sin(theta);
	const root2: float32 = 0.70710678;
	let w = root.w;
	let h = shape.x;
	const clipCentre = b.vertexParams.viewProj * vec4f(pos, 1.0);
	const clipRight = b.vertexParams.viewProj * vec4f(pos + camRight, 1.0);
	const viewportWidth = 2.0 * clipCentre.w / (clipRight.x - clipCentre.x);
	const big = max(w, h);
	let fit: float32 = 1.0;
	if (scale.w > 0.0 && big > scale.w * viewportWidth) {
		fit = scale.w * viewportWidth / big;
	}
	if (scale.z > 0.0 && big > 0.0 && big < scale.z * viewportWidth) {
		fit = scale.z * viewportWidth / big;
	}
	const speed = length(velocity);
	const along = velocity / max(speed, 0.000001);
	const toParticle = pos - eye;
	if (stretch) {
		if (freeform) {
			const f = normalize(toParticle);
			const right = normalize(cross(f, camUp));
			const up = cross(right, f);
			let angle = theta;
			if (rotateWith && speed > 0.000001) {
				angle = angle + atan2(dot(along, up), -dot(along, right));
			}
			const ca = cos(angle);
			const sa = sin(angle);
			const fw = w * fit;
			const fh = h * fit;
			let o = (right * ca - up * sa) * ((corner.x + pivotX) * fw)
				+ (up * ca + right * sa) * ((corner.y + pivotY) * fh) + f * (pivotZ * fw);
			const grow = scale.x + speed * scale.y / max(fh, 0.000001) - 1.0;
			o = o + along * (grow * dot(o, along));
			return pos + o;
		}
		if (speed < 0.000001) {
			return pos;
		}
		const pull = along * (h * scale.x) + velocity * scale.y - input.pull;
		const length3 = length(pull);
		const axis = pull / max(length3, 0.000001);
		const forward = -camToward;
		const across = cross(toParticle, axis);
		const flat = across - forward * dot(across, forward);
		const width = flat / max(length(flat), 0.000001);
		const fw = w * fit;
		const head = pos + width * (pivotX * fw) + axis * (2.0 * pivotY * h);
		return head + width * (corner.y * fw) - axis * ((corner.x + 0.5) * length3);
	}
	w = w * fit;
	h = h * fit;
	if (kind.x == 2.0 || kind.x == 3.0) {
		let right = vec3f(1.0, 0.0, 0.0);
		let up = vec3f(0.0, 0.0, -1.0);
		let normal = vec3f(0.0, 1.0, 0.0);
		if (kind.x == 3.0) {
			right = normalize(vec3f(camToward.z, 0.0, camRight.z));
			up = vec3f(0.0, 1.0, 0.0);
			normal = cross(right, up);
		}
		const x = 2.0 * corner.x;
		const y = 2.0 * corner.y;
		const ox = 0.5 * w * (x * c + y * s) * root2 + pivotX * w * (c - s) * root2;
		const oy = 0.5 * h * (y * c - x * s) * root2 + pivotY * h * (c + s) * root2;
		return pos + right * ox + up * oy + normal * (pivotZ * w);
	}
	let right = camRight;
	let up = camUp;
	let normal = camToward;
	if (kind.y == 0.0 && noRoll) {
		right = normalize(cross(-camToward, vec3f(0.0, 1.0, 0.0)));
		up = cross(right, -camToward);
	}
	if (kind.y == 1.0) {
		right = vec3f(1.0, 0.0, 0.0);
		up = vec3f(0.0, 1.0, 0.0);
		normal = vec3f(0.0, 0.0, -1.0);
	}
	if (kind.y == 2.0) {
		right = emitterRight;
		up = emitterUp;
		normal = -cross(right, up);
	}
	if (kind.y == 3.0) {
		normal = normalize(toParticle);
		right = normalize(cross(normal, camUp));
		up = cross(right, normal);
	}
	if (kind.y == 4.0) {
		normal = along;
		right = normalize(cross(vec3f(0.0, 0.0, 1.0), normal));
		up = cross(right, normal);
	}
	const x = (corner.x + pivotX) * w;
	const y = (corner.y + pivotY) * h;
	return pos + (right * c - up * s) * x + (up * c + right * s) * y + normal * (pivotZ * w);
}

export function particleVisualPixelArtVs(
	input: ParticleVisualAttributes, b: VertexBindings,
): ParticleVisualPixelArtVaryings {
	const corner = PARTICLE_CORNERS[input.index % 6];
	const world = particleVisualPoint(input, corner, b);
	const clip = b.vertexParams.viewProj * vec4f(world, 1.0);
	return {
		uv: vec2f(corner.x > 0.0 ? input.tile.z : input.tile.x,
			corner.y > 0.0 ? input.tile.y : input.tile.w),
		rootPosition: input.root.xyz,
		instanceColor: input.color,
		depth01: clip.z,
		clip: clip,
	};
}

export function particleVisualVs(
	input: ParticleVisualAttributes, b: VertexBindings,
): ParticleVisualVaryings {
	const corner = PARTICLE_CORNERS[input.index % 6];
	const world = particleVisualPoint(input, corner, b);
	return {
		worldPosition: world,
		towardCamera: cross(b.vertexParams.cameraRight.xyz, b.vertexParams.cameraUp.xyz),
		uv: vec2f(corner.x > 0.0 ? input.tile.z : input.tile.x,
			corner.y > 0.0 ? input.tile.y : input.tile.w),
		instanceColor: input.color,
		clip: b.vertexParams.viewProj * vec4f(world, 1.0),
	};
}

export function softParticleVs(
	input: ParticleVisualAttributes, b: VertexBindings,
): SoftParticleVaryings {
	const corner = PARTICLE_CORNERS[input.index % 6];
	const world = particleVisualPoint(input, corner, b);
	const toward = cross(b.vertexParams.cameraRight.xyz, b.vertexParams.cameraUp.xyz);
	const clip = b.vertexParams.viewProj * vec4f(world, 1.0);
	return {
		worldPosition: world,
		towardCamera: toward,
		uv: vec2f(corner.x > 0.0 ? input.tile.z : input.tile.x,
			corner.y > 0.0 ? input.tile.y : input.tile.w),
		instanceColor: input.color,
		depthLine: softDepthLine(b.vertexParams.viewProj, clip, toward),
		clip: clip,
	};
}

export struct ParticleAttributes {
	root: Vec4f;
	color: Vec4f;
	@builtin(vertexIndex) index: uint32;
}

export struct ParticleVaryings {
	particleColor: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct ParticleFragmentInput {
	particleColor: Vec4f;
}

export struct ParticleBindings {
	@binding(6) frameParams: FrameParams;
}

export struct ParticleKey {
	@feature(CUTOUT) cutout: boolean;
}

export function particleVs(input: ParticleAttributes, b: VertexBindings): ParticleVaryings {
	const corner = PARTICLE_CORNERS[input.index % 6];
	const right = b.vertexParams.cameraRight.xyz;
	const up = b.vertexParams.cameraUp.xyz;
	const world = input.root.xyz + right * (corner.x * input.root.w) +
		up * (corner.y * input.root.w);
	return { particleColor: input.color, clip: b.vertexParams.viewProj * vec4f(world, 1.0) };
}

export function particleFs(
	input: ParticleFragmentInput, b: ParticleBindings, key: ParticleKey,
): Vec4f {
	const color = input.particleColor;
	if (key.cutout) {
		if (color.a < 0.5) {
			discard();
		}
	}
	return vec4f(toneMapped(color.rgb, b.frameParams.frame), color.a);
}

export struct BillboardAttributes {
	position: Vec3f;
	size: Vec2f;
	anchor: Vec2f;
	tile: Vec4f;
	color: Vec4f;
	@builtin(vertexIndex) index: uint32;
}

export struct BillboardFragmentInput {
	worldPosition: Vec3f;
	towardCamera: Vec3f;
	uv: Vec2f;
	instanceColor: Vec4f;
	@builtin(position) fragCoord: Vec4f;
}

export struct SoftParticleFragmentInput {
	worldPosition: Vec3f;
	towardCamera: Vec3f;
	uv: Vec2f;
	instanceColor: Vec4f;
	depthLine: Vec4f;
	@builtin(position) fragCoord: Vec4f;
}

export struct BillboardParams {
	billboardColor: Vec4f;
	billboard: Vec4f;
}

export struct BillboardBindings {
	@binding(2) billboardParams: BillboardParams;
	@binding(1) lightParams: LightParams;
	@binding(6) frameParams: FrameParams;
	@binding(0) billboardTexture: Texture2d;
	@binding(0) billboardSampler: Sampler;
	@binding(9) @sampleType(unfilterable_float) lightRecords: Texture2d;
	@binding(10) clusterRecords: Texture2dU32;
	@binding(11) clusterIndices: Texture2dU32;
	@binding(14) @sampleType(unfilterable_float) sceneDepth: Texture2d;
}

export struct BillboardKey {
	@feature(CUTOUT) cutout: boolean;
	@feature(PREMULTIPLIED) premultiplied: boolean;
}

export function billboardPoint(
	position: Vec3f, size: Vec2f, anchor: Vec2f, corner: Vec2f, right: Vec3f, up: Vec3f,
): Vec3f {
	const offset = corner - anchor;
	return position + right * (offset.x * size.x) + up * (offset.y * size.y);
}

export function billboardVs(input: BillboardAttributes, b: VertexBindings): ParticleVisualVaryings {
	const corner = PARTICLE_CORNERS[input.index % 6];
	const right = b.vertexParams.cameraRight.xyz;
	const up = b.vertexParams.cameraUp.xyz;
	// PENDING3D: particle-size-world-units
	const world = billboardPoint(input.position, input.size, input.anchor, corner, right, up);
	return {
		worldPosition: world,
		// PENDING3D: billboard-normal-toward-camera
		towardCamera: cross(right, up),
		uv: vec2f(corner.x > 0.0 ? input.tile.z : input.tile.x,
			corner.y > 0.0 ? input.tile.y : input.tile.w),
		instanceColor: input.color,
		clip: b.vertexParams.viewProj * vec4f(world, 1.0),
	};
}

export function billboardFs(
	input: BillboardFragmentInput, b: BillboardBindings, key: BillboardKey,
): Vec4f {
	let texel = textureSample(b.billboardTexture, b.billboardSampler, input.uv);
	if (key.premultiplied) {
		texel = straightTexel(texel);
	}
	let pixel = b.billboardParams.billboardColor * texel * input.instanceColor;
	if (key.cutout) {
		if (pixel.a < 0.5) {
			discard();
		}
	}
	pixel = billboardShaded(pixel, input.worldPosition, input.towardCamera, input.fragCoord.xy, b);
	if (key.premultiplied) {
		pixel = vec4f(pixel.rgb * pixel.a, pixel.a);
	}
	return pixel;
}

// A billboard's straight-alpha pixel, lit when its material takes the lights, then exposed and
// encoded for the target.
function billboardShaded(
	color: Vec4f, worldPosition: Vec3f, towardCamera: Vec3f, frag: Vec2f, b: BillboardBindings,
): Vec4f {
	let rgb = color.rgb;
	if (b.billboardParams.billboard.y != 0.0) {
		const n = normalize(towardCamera);
		const dir = b.lightParams.dirLight;
		const lambert = max(dot(n, dir.xyz), 0.0) * dir.w;
		let light = srgbToLinear(b.lightParams.ambient.rgb) +
			srgbToLinear(b.lightParams.dirColor.rgb) * lambert;
		for (let k = 0; k < (b.lightParams.dirCount.x as int32); k++) {
			const fill = b.lightParams.fillLights[k];
			light = light + srgbToLinear(b.lightParams.fillColors[k].rgb) *
				(max(dot(n, fill.xyz), 0.0) * fill.w);
		}
		const cluster = billboardClusterOf(frag, worldPosition, b);
		for (let k = 0; k < cluster.y + cluster.z; k++) {
			const i = billboardLightOf(b, cluster, k);
			light = light + lightAt(worldPosition, n, billboardTexelOf(b, i, 0),
				billboardTexelOf(b, i, 1), billboardTexelOf(b, i, 2), billboardTexelOf(b, i, 3),
				billboardTexelOf(b, i, 4), billboardTexelOf(b, i, 5));
		}
		rgb = linearToSrgb(srgbToLinear(rgb) * light);
	}
	return vec4f(toneMapped(rgb, b.frameParams.frame), color.a);
}

// A point's clip z and w, then how much each grows per world unit away from the camera: `d` units
// behind it the NDC depth is (z + d * dz) / (w + d * dw), for a perspective and an orthographic
// camera, so a stored depth gives `d` with neither an inverse matrix nor the camera's planes.
export function softDepthLine(viewProj: Mat4x4f, clip: Vec4f, towardCamera: Vec3f): Vec4f {
	const deeper = viewProj * vec4f(-towardCamera, 0.0);
	return vec4f(clip.z, clip.w, deeper.z, deeper.w);
}

// URP's SoftParticles (ShaderLibrary/Particles.hlsl:104-120): 0 up to `near` world units in front
// of the scene, 1 from `near` + 1 / `inverseLength` on.
export function softParticleFade(
	line: Vec4f, sceneNdc: float32, near: float32, inverseLength: float32,
): float32 {
	const behind = (sceneNdc * line.y - line.x) / (line.z - sceneNdc * line.w);
	return clamp((behind - near) * inverseLength, 0.0, 1.0);
}

// The fade scales the alpha, and a premultiplied colour with it (URP's SOFT_PARTICLE_MUL_ALBEDO,
// Particles.hlsl:51-57).
export function softParticleFs(
	input: SoftParticleFragmentInput, b: BillboardBindings, key: BillboardKey,
): Vec4f {
	let texel = textureSample(b.billboardTexture, b.billboardSampler, input.uv);
	if (key.premultiplied) {
		texel = straightTexel(texel);
	}
	let pixel = b.billboardParams.billboardColor * texel * input.instanceColor;
	pixel = billboardShaded(pixel, input.worldPosition, input.towardCamera, input.fragCoord.xy, b);
	const fade = softParticleFade(
		input.depthLine, textureLoad(b.sceneDepth, vec2i(input.fragCoord.xy), 0).x,
		b.billboardParams.billboard.z, b.billboardParams.billboard.w,
	);
	pixel = vec4f(pixel.rgb, pixel.a * fade);
	if (key.premultiplied) {
		pixel = vec4f(pixel.rgb * pixel.a, pixel.a);
	}
	return pixel;
}

// The hook site an app segment moves a vertex at (appMaterial.ms): Godot's vertex(), in world
// space after skinning or instancing and before projection. `local` is the model-space position,
// read only.
export struct VertexWorld {
	local: Vec3f;
	position: Vec3f;
	normal: Vec3f;
}

function placedIn(matrix: Mat4x4f, shape: MorphedVertex): VertexWorld {
	return {
		local: shape.position,
		position: (matrix * vec4f(shape.position, 1.0)).xyz,
		normal: skinNormal(matrix, shape.normal),
	};
}

export function litVs(input: LitAttributes, b: VertexBindings, key: LitKey): LitVaryings {
	let matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
	let color = input.color * input.instanceColor;
	if (key.skinned) {
		matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		color = input.color;
	}
	let placed: VertexWorld = {
		local: input.position,
		position: (matrix * vec4f(input.position, 1.0)).xyz,
		normal: skinNormal(matrix, input.normal),
	};
	if (key.morphed) {
		const shape = morphVertex(b, input.instanceColor.x, input.vertexIndex,
			{ position: input.position, normal: input.normal, tangent: vec3f(0.0) });
		placed = placedIn(matrix, shape);
		color = input.color;
	}
	const moved = hook(placed);
	return {
		worldPosition: moved.position,
		worldNormal: moved.normal,
		baseColor: color,
		clip: b.vertexParams.viewProj * vec4f(moved.position, 1.0),
	};
}

export function litResidentVs(input: LitResidentAttributes, b: VertexBindings): LitVaryings {
	const row = b.keptRows[input.rowSlot];
	const matrix = instanceWorld(row.row0, row.row1, row.row2);
	const world = matrix * vec4f(input.position, 1.0);
	return {
		worldPosition: world.xyz,
		worldNormal: skinNormal(matrix, input.normal),
		baseColor: input.color * row.color,
		clip: b.vertexParams.viewProj * world,
	};
}

// -1 for a world matrix that mirrors, whose tangent frame flips with it.
export function handednessOf(matrix: Mat4x4f): float32 {
	return determinant(upperLeft3x3(matrix)) < 0.0 ? -1.0 : 1.0;
}

export function litTexturedVs(
	input: TexturedAttributes, b: VertexBindings, key: LitKey,
): LitTexturedVaryings {
	const vertexUv: VertexUv = { uv: input.uv };
	const surfaceUv = hook(vertexUv).uv;
	let matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
	let color = input.color * input.instanceColor;
	if (key.skinned) {
		matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		color = input.color;
	}
	let tangent = vec3f(0.0);
	if (key.normalMap) { tangent = input.tangent.xyz; }
	let placed: VertexWorld = {
		local: input.position,
		position: (matrix * vec4f(input.position, 1.0)).xyz,
		normal: skinNormal(matrix, input.normal),
	};
	if (key.morphed) {
		const shape = morphVertex(b, input.instanceColor.x, input.vertexIndex,
			{ position: input.position, normal: input.normal, tangent: tangent });
		placed = placedIn(matrix, shape);
		tangent = shape.tangent;
		color = input.color;
	}
	const moved = hook(placed);
	return {
		worldPosition: moved.position,
		worldNormal: moved.normal,
		worldTangent: vec4f(
			upperLeft3x3(matrix) * tangent, input.tangent.w * handednessOf(matrix),
		),
		surfaceUv: surfaceUv,
		surfaceUvB: input.uvB,
		baseColor: color,
		clip: b.vertexParams.viewProj * vec4f(moved.position, 1.0),
	};
}

export function unlitTexturedVs(
	input: TexturedAttributes,
	b: VertexBindings,
	key: LitKey,
): UnlitTexturedVaryings {
	if (key.morphed) {
		let matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
		if (key.skinned) {
			matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		}
		const placed = placedIn(matrix, morphVertex(b, input.instanceColor.x, input.vertexIndex,
			{ position: input.position, normal: input.normal, tangent: vec3f(0.0) }));
		return {
			clip: b.vertexParams.viewProj * vec4f(placed.position, 1.0),
			worldNormal: placed.normal,
			worldPosition: placed.position,
			surfaceUv: input.uv,
			baseColor: input.color,
		};
	} else if (key.skinned) {
		const matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		const world = matrix * vec4f(input.position, 1.0);
		return {
			clip: b.vertexParams.viewProj * world,
			worldNormal: skinNormal(matrix, input.normal),
			worldPosition: world.xyz,
			surfaceUv: input.uv,
			baseColor: input.color,
		};
	} else {
		const matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
		const world = matrix * vec4f(input.position, 1.0);
		return {
			clip: b.vertexParams.viewProj * world,
			worldNormal: skinNormal(matrix, input.normal),
			worldPosition: world.xyz,
			surfaceUv: input.uv,
			baseColor: input.color * input.instanceColor,
		};
	}
}

// h3d.shader.LineShader, the screen-space line of h3d.scene.Graphics: the unit direction a world
// direction runs on screen. LineShader projects the view-space direction as if it were a point;
// void3d's projections add nothing to x or y from depth or translation, so that is the direction
// along the camera's right and up times projectionX and projectionY (their w).
export function lineScreenDirection(direction: Vec3f, right: Vec4f, up: Vec4f): Vec2f {
	const projected = vec2f(dot(direction, right.xyz) * right.w, dot(direction, up.xyz) * up.w);
	return projected * (1.0 / length(projected));
}

// LineShader.linearize with reverseDepth off: the view depth of a projected depth in [0, 1].
export function lineViewDepth(depth: float32, zNear: float32, zFar: float32): float32 {
	return (2.0 * zNear * zFar) / (zFar + zNear - (2.0 * depth - 1.0) * (zFar - zNear));
}

// LineShader.vertex: what a corner on `side` (its uv.y, 0 or 1) adds to its clip xy, across the
// screen direction by half `width` pixels, scaled by the view depth the clip divide takes off.
export function lineClipOffset(
	screenDirection: Vec2f, side: float32, viewDepth: float32, pixelSize: Vec2f, width: float32,
): Vec2f {
	return vec2f(screenDirection.y, -screenDirection.x) * pixelSize *
		((side - 0.5) * viewDepth * width);
}

// gpu3d.ms LINE_*: width, lengthScale and pixelSize, then the camera's near and far, then the
// material colour. The vertex stage reads the whole block.
export struct LineParams {
	lineShape: Vec4f;
	lineDepth: Vec4f;
	lineColor: Vec4f;
}

export struct LineVertexBindings {
	@binding(0) vertexParams: VertexParams;
	@binding(1) lightParams: LightParams;
	@binding(3) lineParams: LineParams;
}

export struct LineBindings {
	@binding(6) frameParams: FrameParams;
}

export struct LineVaryings {
	baseColor: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct LineFragmentInput {
	baseColor: Vec4f;
}

// LineShader over the roots graphics3d.ms writes: the delta in the normal, uv.x 1 at the end and
// uv.y the side. VertexColorAlpha's colour is shaded as unlitShade shades an untextured one.
export function lineVs(input: TexturedAttributes, b: LineVertexBindings): LineVaryings {
	const matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
	const shape = b.lineParams.lineShape;
	const depthRange = b.lineParams.lineDepth;
	const direction = upperLeft3x3(matrix) * input.normal;
	const root = matrix * vec4f(input.position, 1.0);
	const world = root.xyz + direction * (input.uv.x * shape.y);
	const clip = b.vertexParams.viewProj * vec4f(world, 1.0);
	let offset = vec2f(0.0, 0.0);
	// A block with no pixel size is a glTF primitive's (gltfLines.ms): it takes the view's, and a point,
	// which has no way to go, is a square of the line's width.
	if (shape.z == 0.0) {
		const rows = b.lightParams.clusterScreen.y;
		const pixel = vec2f(b.vertexParams.cameraRight.w / b.vertexParams.cameraUp.w, 1.0) *
			(2.0 / (rows > 0.0 ? rows : 1080.0));
		if (dot(direction, direction) == 0.0) {
			offset = (input.uv - vec2f(0.5, 0.5)) * pixel * (clip.w * shape.x);
		} else {
			const across = lineScreenDirection(direction, b.vertexParams.cameraRight,
				b.vertexParams.cameraUp);
			offset = lineClipOffset(across, input.uv.y, clip.w, pixel, shape.x);
		}
	} else {
		const across = lineScreenDirection(direction, b.vertexParams.cameraRight,
			b.vertexParams.cameraUp);
		const depth = lineViewDepth(clip.z / clip.w, depthRange.x, depthRange.y);
		offset = lineClipOffset(across, input.uv.y, depth, shape.zw, shape.x);
	}
	const color = input.color * input.instanceColor;
	return {
		baseColor: unlitShade(vec4f(1.0, 1.0, 1.0, 1.0), color, b.lineParams.lineColor, 1.0),
		clip: vec4f(clip.xy + offset, clip.z, clip.w),
	};
}

export function lineFs(input: LineFragmentInput, b: LineBindings): Vec4f {
	return vec4f(toneMapped(input.baseColor.rgb, b.frameParams.frame), input.baseColor.a);
}

export struct OutlineParams {
	outlineShape: Vec4f;
	outlineColor: Vec4f;
}

export struct OutlineBindings {
	@binding(6) frameParams: FrameParams;
}

export struct OutlineVaryings {
	flatColor: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct OutlineFragmentInput {
	flatColor: Vec4f;
}

export function outlinePosition(world: Vec3f, normal: Vec3f, size: float32): Vec4f {
	return vec4f(world + normalize(normal) * size, 1.0);
}

export function outlineDepth(clip: Vec4f, distance: float32): Vec4f {
	return vec4f(clip.x, clip.y, clip.z - distance * clip.w, clip.w);
}

export function outlineVs(input: LitAttributes, b: VertexBindings, key: LitKey): OutlineVaryings {
	const shape = b.outlineParams.outlineShape;
	if (key.morphed) {
		let matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
		if (key.skinned) {
			matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		}
		const placed = placedIn(matrix, morphVertex(b, input.instanceColor.x, input.vertexIndex,
			{ position: input.position, normal: input.normal, tangent: vec3f(0.0) }));
		const pushed = outlinePosition(placed.position, placed.normal, shape.x);
		return {
			flatColor: b.outlineParams.outlineColor,
			clip: outlineDepth(b.vertexParams.viewProj * pushed, shape.y),
		};
	} else if (key.skinned) {
		const matrix = skinWorld(b, key, input.instanceRow0, input.skinJoints, input.skinWeights);
		const world = matrix * vec4f(input.position, 1.0);
		const pushed = outlinePosition(world.xyz, skinNormal(matrix, input.normal), shape.x);
		return {
			flatColor: b.outlineParams.outlineColor,
			clip: outlineDepth(b.vertexParams.viewProj * pushed, shape.y),
		};
	} else {
		const matrix = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
		const world = matrix * vec4f(input.position, 1.0);
		const pushed = outlinePosition(world.xyz, skinNormal(matrix, input.normal), shape.x);
		return {
			flatColor: b.outlineParams.outlineColor,
			clip: outlineDepth(b.vertexParams.viewProj * pushed, shape.y),
		};
	}
}

export function outlineFs(input: OutlineFragmentInput, b: OutlineBindings): Vec4f {
	return vec4f(toneMapped(input.flatColor.rgb, b.frameParams.frame), input.flatColor.a);
}

// h3d.shader.ColorSpaces' exact pair (ColorSpaces.hx:56-76); bevy_color's gamma_function carries
// the same constants. Colour inputs and stored targets stay gamma-encoded. The pow operands clamp
// at 0 only to keep fxc's X3571 out of consumer stdout: output-neutral, the selects route every
// input a matrix can make negative to the linear branch.
export function srgbToLinear(srgb: Vec3f): Vec3f {
	const low = srgb * 0.0773993808;
	const high = pow(max(srgb * 0.9478672986 + vec3f(0.0521327014), vec3f(0.0)), vec3f(2.4));
	return vec3f(
		srgb.x <= 0.04045 ? low.x : high.x,
		srgb.y <= 0.04045 ? low.y : high.y,
		srgb.z <= 0.04045 ? low.z : high.z,
	);
}

export function linearToSrgb(rgb: Vec3f): Vec3f {
	const low = rgb * 12.92;
	const high = vec3f(1.055) * pow(max(rgb, vec3f(0.0)), vec3f(0.41666)) - vec3f(0.055);
	return vec3f(
		rgb.x <= 0.0031308 ? low.x : high.x,
		rgb.y <= 0.0031308 ? low.y : high.y,
		rgb.z <= 0.0031308 ? low.z : high.z,
	);
}

// h3d.shader.pbr.ToneMapping's `mode` switch over an exposed linear colour: 0 linear, 1 Reinhard,
// 2 Filmic at Heaps' default a..e, 3 Khronos PBR Neutral.
export function toneCurved(exposed: Vec3f, mode: float32): Vec3f {
	if (mode == 1.0) {
		return exposed / (exposed + vec3f(1.0));
	}
	if (mode == 2.0) {
		const a = exposed * (2.51 * exposed + 0.03);
		const b = exposed * (2.43 * exposed + 0.59) + 0.14;
		return clamp(a / b, vec3f(0.0), vec3f(1.0));
	}
	if (mode == 3.0) {
		const startCompression: float32 = 0.8 - 0.04;
		const desaturation: float32 = 0.15;
		const x = min(exposed.x, min(exposed.y, exposed.z));
		const offset: float32 = x < 0.08 ? x - 6.25 * x * x : 0.04;
		let color = exposed - offset;
		const peak = max(color.x, max(color.y, color.z));
		if (peak >= startCompression) {
			const d = 1.0 - startCompression;
			const newPeak = 1.0 - d * d / (peak + d - startCompression);
			color = color * (newPeak / peak);
			const g = 1.0 - 1.0 / (desaturation * (peak - newPeak) + 1.0);
			color = mix(color, vec3f(newPeak), g);
		}
		return color;
	}
	return clamp(exposed, vec3f(0.0), vec3f(1.0));
}

// h3d.shader.pbr.ToneMapping per fragment: the decoded colour times frame.y, through the curve
// frame.w names, encoded again. At exposure 0 (frame.y exactly 1) and the linear curve the colour
// is left alone. frame.z is 1 when the pass draws into an HDR target: the colour is decoded and
// left unclamped, and the preset's toneMapFs exposes and curves it after blending, as Heaps' pbr
// Renderer does.
export function toneMapped(rgb: Vec3f, tone: Vec4f): Vec3f {
	if (tone.z == 1.0) {
		return srgbToLinear(rgb);
	}
	if (tone.y == 1.0 && tone.w == 0.0) {
		return rgb;
	}
	return linearToSrgb(toneCurved(srgbToLinear(rgb) * tone.y, tone.w));
}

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
export function fogged(rgb: Vec3f, position: Vec3f, flags: float32, b: LitBindings, key: LitKey): Vec3f {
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
			glow = glow + fogGlowOf(ray, b.lightParams.fillLights[k], b.lightParams.fillColors[k], tint.w);
		}
	}
	return linearToSrgb(fogOver(srgbToLinear(rgb), distance, b.frameParams.fogColor, glow * tint.rgb,
		range, b.frameParams.fogInscattering.xyz));
}

export function fogged(rgb: Vec3f, position: Vec3f, flags: float32, b: UnlitBindings, key: LitKey): Vec3f {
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
			glow = glow + fogGlowOf(ray, b.lightParams.fillLights[k], b.lightParams.fillColors[k], tint.w);
		}
	}
	return linearToSrgb(fogOver(srgbToLinear(rgb), distance, b.frameParams.fogColor, glow * tint.rgb,
		range, b.frameParams.fogInscattering.xyz));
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
			glow = glow + fogGlowOf(ray, b.lightParams.fillLights[k], b.lightParams.fillColors[k], tint.w);
		}
	}
	return linearToSrgb(fogOver(srgbToLinear(rgb), distance, b.frameParams.fogColor, glow * tint.rgb,
		range, b.frameParams.fogInscattering.xyz));
}

export function pointLightAt(position: Vec3f, normal: Vec3f, at: Vec4f, tint: Vec4f): Vec3f {
	const toLight = at.xyz - position;
	const distance = length(toLight);
	const facing = max(dot(normal, toLight / max(distance, 0.0001)), 0.0);
	return srgbToLinear(tint.rgb) * (lightWindow(distance, tint.a) * facing * at.w);
}

// Heaps' forward specular for one light (DirLight.hx, PointLight.hx calcLighting with
// enableSpecular): pow(max(dot(reflect(-l, n), v), 0), power) times the material's specular
// colour, `toward` the unit vector to the light and v the unit vector to the camera.
export function forwardSpecularAt(
	normal: Vec3f, toward: Vec3f, position: Vec3f, b: LitBindings,
): Vec3f {
	const specular = b.forwardSpecularMaterialParams.specular;
	const r = normalize(reflect(-toward, normal));
	const view = normalize(b.frameParams.cameraPosition.xyz - position);
	return specular.rgb * pow(max(dot(r, view), 0.0), specular.w);
}

// One light slot's shape, in shapeA.w: 0 point, 1 spot, 2 rectangle, 3 capsule. A shaped light
// keeps the point light's window, (1 - d / range)^2 with d to the point the shape stands for
// (a spot's position, a rectangle's or capsule's closest point), and multiplies its own angular
// term in; pbr/Light.hx's pointLightIntensity is the 1 / (d^2 + 1) curve the point light here
// already replaces. The sample is xyz toward the light, w the window times the cone, and a ray
// or segment the shape cannot place (a surface seen edge on, a receiver on the light) gives w 0
// where Heaps divides by zero.
// A negative range is that of a light with `inverseSquare` (scene.ms LightInstance): three 61de141
// lights_pars_begin.glsl.js getDistanceAttenuation at its decay of 2.
export function lightWindow(distance: float32, range: float32): float32 {
	if (range < 0.0) {
		const near = distance / range;
		const kept = clamp(1.0 - near * near * near * near, 0.0, 1.0);
		return kept * kept / max(distance * distance, 0.01);
	}
	const window = clamp(1.0 - distance / range, 0.0, 1.0);
	return window * window;
}

// pbr/Light.hx spotLightIntensity's angular half (60-62): theta = dot(delta.normalize(),
// -spotDir), clamp((theta - angle) / (fallOff - angle)). a: forward, b: cos(angle / 2), cos(inner),
// then 0 and its full angle (spotShadow.ms).
export function spotSample(position: Vec3f, at: Vec4f, tint: Vec4f, a: Vec4f, b: Vec4f): Vec4f {
	const delta = at.xyz - position;
	const distance = length(delta);
	if (distance < 0.0001) {
		return vec4f(0.0);
	}
	const toLight = delta / distance;
	const cone = clamp((dot(toLight, -a.xyz) - b.x) / (b.y - b.x), 0.0, 1.0);
	// three 61de141 lights_pars_begin.glsl.js getSpotAttenuation, for a glTF spot (lightWindow).
	const soft = tint.a < 0.0 ? cone * cone * (3.0 - 2.0 * cone) : cone;
	return vec4f(toLight, lightWindow(distance, tint.a) * soft);
}

// The cookie spot's sample: pbr/Light.hx multiplies the cookie in where a spot without one takes
// its angular falloff (153-161), so only the window is left here, and the light reaches the whole
// square pyramid SpotLight draws (spotLightPrim, SpotLight.hx:52-86), past the cone's angle.
export function cookieSpotSample(position: Vec3f, at: Vec4f, tint: Vec4f): Vec4f {
	const delta = at.xyz - position;
	const distance = length(delta);
	if (distance < 0.0001) {
		return vec4f(0.0);
	}
	return vec4f(delta / distance, lightWindow(distance, tint.a));
}

// pbr/Light.hx rectangleLightIntensity (67-84), one axis: the delta and the inverse light
// direction projected off `excluded`, their cosine against the outer and inner cosines with
// Heaps' 0.00001 widening.
export function rectangleAxisCone(
	delta: Vec3f, forward: Vec3f, excluded: Vec3f, outer: float32, inner: float32,
): float32 {
	const projectedDelta = delta - excluded * dot(delta, excluded);
	const projectedLight = -forward - excluded * dot(-forward, excluded);
	const deltaLength = length(projectedDelta);
	const lightLength = length(projectedLight);
	if (deltaLength < 0.0001 || lightLength < 0.0001) {
		return 0.0;
	}
	const theta = dot(projectedDelta, projectedLight) / (deltaLength * lightLength);
	return clamp((theta - outer) / (inner - outer + 0.00001), 0.0, 1.0);
}

// pbr/Light.hx closestPointOnRectangle (28-32) over tracePlane (23-26): `ray` traced to the
// light's plane, clamped to the half sizes. a: forward, b: right and half width, c: up and half
// height.
export function rectanglePoint(
	position: Vec3f, ray: Vec3f, at: Vec4f, a: Vec4f, b: Vec4f, c: Vec4f,
): Vec3f {
	const along = dot(a.xyz, at.xyz - position) / dot(a.xyz, ray);
	const offset = position + ray * along - at.xyz;
	return at.xyz + b.xyz * clamp(dot(offset, b.xyz), -b.w, b.w) +
		c.xyz * clamp(dot(offset, c.xyz), -c.w, c.w);
}

// pbr/Light.hx rectangleLightDiffuse (101-105), the light's own direction as the ray. d: cos
// outer and inner of the horizontal angle, then of the vertical.
export function rectangleSample(
	position: Vec3f, at: Vec4f, tint: Vec4f, a: Vec4f, b: Vec4f, c: Vec4f, d: Vec4f,
): Vec4f {
	const delta = rectanglePoint(position, a.xyz, at, a, b, c) - position;
	const distance = length(delta);
	if (distance < 0.0001) {
		return vec4f(0.0);
	}
	const cone = rectangleAxisCone(delta, a.xyz, c.xyz, d.x, d.y) *
		rectangleAxisCone(delta, a.xyz, b.xyz, d.z, d.w);
	return vec4f(delta / distance, lightWindow(distance, tint.a) * cone);
}

// pbr/Light.hx capsuleLightDiffuse (86-90) over closestPointLineToPoint (8-12). a: axis, b: half
// length.
export function capsuleSample(position: Vec3f, at: Vec4f, tint: Vec4f, a: Vec4f, b: Vec4f): Vec4f {
	const start = at.xyz - a.xyz * b.x;
	const segment = a.xyz * (2.0 * b.x);
	const along = clamp(dot(position - start, segment) / dot(segment, segment), 0.0, 1.0);
	const delta = start + segment * along - position;
	const distance = length(delta);
	if (distance < 0.0001) {
		return vec4f(0.0);
	}
	return vec4f(delta / distance, lightWindow(distance, tint.a));
}

// pbr/Light.hx rectangleLightSpecularDir (107-109): the plane point along the reflected view
// ray. A ray in the plane keeps the diffuse direction.
export function rectangleSpecularDir(
	position: Vec3f, reflected: Vec3f, diffuse: Vec3f, at: Vec4f, a: Vec4f, b: Vec4f, c: Vec4f,
): Vec3f {
	if (abs(dot(a.xyz, reflected)) < 0.000001) {
		return diffuse;
	}
	return normalize(rectanglePoint(position, reflected, at, a, b, c) - position);
}

// pbr/Light.hx capsuleLightSpecularDir (92-99) over closestPointLineToRay (14-21). b.y is the
// radius, capped at the range (CapsuleLight.hx:68). A ray along the segment, or through it,
// keeps the diffuse direction where Heaps divides by zero.
export function capsuleSpecularDir(
	position: Vec3f, reflected: Vec3f, diffuse: Vec3f, at: Vec4f, a: Vec4f, b: Vec4f,
): Vec3f {
	const l0 = at.xyz - a.xyz * b.x - position;
	const l01 = a.xyz * (2.0 * b.x);
	const squared = dot(l01, l01);
	const alongRay = dot(reflected, l01);
	const denominator = squared - alongRay * alongRay;
	if (denominator <= 0.000001) {
		return diffuse;
	}
	const closest = l0 + l01 * clamp(dot(l0, reflected * alongRay - l01) / denominator, 0.0, 1.0);
	const centerToRay = reflected * dot(closest, reflected) - closest;
	const offset = length(centerToRay);
	if (offset < 0.000001) {
		return normalize(closest);
	}
	return normalize(closest + centerToRay * clamp(b.y / offset, 0.0, 1.0));
}

export function shapedSample(
	position: Vec3f, at: Vec4f, tint: Vec4f, a: Vec4f, b: Vec4f, c: Vec4f, d: Vec4f,
): Vec4f {
	if (a.w > 2.5) {
		return capsuleSample(position, at, tint, a, b);
	}
	if (a.w > 1.5) {
		return rectangleSample(position, at, tint, a, b, c, d);
	}
	return spotSample(position, at, tint, a, b);
}

export function shapedSpecularDir(
	position: Vec3f, reflected: Vec3f, diffuse: Vec3f, at: Vec4f, a: Vec4f, b: Vec4f, c: Vec4f,
): Vec3f {
	if (a.w > 2.5) {
		return capsuleSpecularDir(position, reflected, diffuse, at, a, b);
	}
	if (a.w > 1.5) {
		return rectangleSpecularDir(position, reflected, diffuse, at, a, b, c);
	}
	return diffuse;
}

// pbr/Light.hx SpotLight with useCookie (153-159): the position through lightProj
// (cookieMatrix, which the renderer writes with screenToUv folded in), nothing outside the map,
// else the texel's colour times its alpha. The level is 0 because the clustered loop around it is
// not uniform control flow, where WGSL samples without derivatives only.
export function cookieAt(position: Vec3f, b: LitBindings): Vec3f {
	const q = b.lightParams.cookieMatrix * vec4f(position, 1.0);
	if (q.w <= 0.0) {
		return vec3f(0.0);
	}
	const uv = q.xy / q.w;
	if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
		return vec3f(0.0);
	}
	const texel = textureSampleLevel(b.cookieTexture, b.cookieSampler, uv, 0.0);
	return texel.rgb * texel.a;
}

// The cookie's colour for record `i` and 1 in w when the light block names it as the cookie spot
// (gpu3d.ms LIGHT_COOKIE), else white and 0.
export function recordCookieAt(position: Vec3f, b: LitBindings, key: LitKey, i: int32): Vec4f {
	if (key.noRecordMaps) {
		return vec4f(1.0, 1.0, 1.0, 0.0);
	}
	const named = (i + 1) as float32;
	if (b.lightParams.cookie.x == named) {
		return vec4f(cookieAt(position, b), 1.0);
	}
	return vec4f(1.0, 1.0, 1.0, 0.0);
}

// PENDING3D: light-shape-range-window
// PENDING3D: light-shape-degenerate-black
// pointLightAt for a slot of any shape: a point light is pointLightAt untouched.
export function lightAt(
	position: Vec3f, normal: Vec3f, at: Vec4f, tint: Vec4f, a: Vec4f, b: Vec4f, c: Vec4f, d: Vec4f,
): Vec3f {
	let lit: Vec3f = vec3f(0.0);
	if (a.w < 0.5) {
		lit = pointLightAt(position, normal, at, tint);
	} else {
		const sample = shapedSample(position, at, tint, a, b, c, d);
		lit = srgbToLinear(tint.rgb) * (sample.w * max(dot(normal, sample.xyz), 0.0) * at.w);
	}
	return lit;
}

// A record's forward specular toward the point its shape stands for, times its colour, power and
// the window its diffuse takes.
// PENDING3D: forward-specular-every-light
export function recordSpecularAt(
	position: Vec3f, normal: Vec3f, at: Vec4f, tint: Vec4f, shapeA: Vec4f, shapeB: Vec4f,
	shapeC: Vec4f, shapeD: Vec4f, b: LitBindings,
): Vec3f {
	let toward = at.xyz - position;
	let reach = lightWindow(length(toward), tint.a);
	if (shapeA.w > 0.5) {
		const sample = shapedSample(position, at, tint, shapeA, shapeB, shapeC, shapeD);
		toward = sample.xyz;
		reach = sample.w;
	}
	if (reach <= 0.0) {
		return vec3f(0.0);
	}
	return srgbToLinear(tint.rgb) * forwardSpecularAt(normal, normalize(toward), position, b) *
		(reach * at.w);
}

// h3d.Matrix.colorSaturate in scalar form; campfireGreyCpuCapture holds it to colorSaturated.
export function saturated(rgb: Vec3f, amount: float32): Vec3f {
	if (amount == 0.0) {
		return rgb;
	}
	const luma = dot(rgb, vec3f(0.212671, 0.71516, 0.072169));
	const keep = amount + 1.0;
	return rgb * keep + vec3f(luma * (1.0 - keep));
}

// h3d.shader.FlipBackFaceNormal, on when the material says so (glTF doubleSided).
// `flags` is the float at MATERIAL_DOUBLE_SIDED: 1 for double sided, plus MATERIAL_SOLID.
export function facingNormal(normal: Vec3f, flags: float32, frontFacing: boolean): Vec3f {
	return faceOf(flags, frontFacing) < 0.0 ? -normal : normal;
}

export function faceOf(flags: float32, frontFacing: boolean): float32 {
	return fract(flags * 0.5) > 0.25 && !frontFacing ? -1.0 : 1.0;
}

// The alpha a surface writes: 1 for a solid one, whatever its texture holds (Bevy
// pbr_functions.wesl alpha_discard; Babylon pbrBlockAlbedoOpacity.fx:98-109).
export function writtenAlpha(flags: float32, alpha: float32): float32 {
	return fract(flags * 0.25) > 0.375 ? 1.0 : alpha;
}

export function unfogged(flags: float32): boolean {
	return flags > 3.5;
}

// Unpremultiply before srgbToLinear, never after: three d4ea9b9 RenderOutputNode.js:115-137.
export function straightTexel(texel: Vec4f): Vec4f {
	return texel.a > 0.0 ? vec4f(texel.rgb / texel.a, texel.a) : vec4f(0.0);
}

// h3d.shader.UVDelta's transform as Bevy's uv_transform (an Affine2), then UVScroll's
// `uvSpeed * global.time`.
export function movedUv(uv: Vec2f, matrix: Vec4f, motion: Vec4f, time: float32): Vec2f {
	return mat2x2f(matrix.xy, matrix.zw) * uv + motion.xy + motion.zw * time;
}

// h3d.shader.SinusDeform on the moved UV, `deform` holding its speed, frequency and amplitude in
// x, y and z (gpu3d.ms MOVING_SINUS_*).
export function sinusUv(uv: Vec2f, deform: Vec4f, time: float32): Vec2f {
	return vec2f(uv.x + sin(uv.y * deform.y + time * deform.x) * deform.z, uv.y);
}

// h3d.shader.AnimatedTexture over `uv`: the frame `grid.w` frames a second after `play.x`, from
// frame `play.y`, looped over `grid.z` frames when `play.z` is 1, else held on the last, read
// from a `grid.x` by `grid.y` grid; xy is that frame's UV and zw the next frame's.
export function flipbookUvs(uv: Vec2f, grid: Vec4f, play: Vec4f, time: float32): Vec4f {
	const cell = uv / grid.xy;
	const cells = flipbookCells(grid, play, time);
	return vec4f(cell + cells.xy, cell + cells.zw);
}

export function flipbookCells(grid: Vec4f, play: Vec4f, time: float32): Vec4f {
	const frame = floor((time - play.x) * grid.w + trunc(play.y));
	const looped = frame - grid.z * floor(frame / grid.z);
	const nextLooped = (looped + 1.0) - grid.z * floor((looped + 1.0) / grid.z);
	const at = play.z == 1.0 ? looped : min(frame, grid.z - 1.0);
	const next = play.z == 1.0 ? nextLooped : min(frame + 1.0, grid.z - 1.0);
	const atCell = vec2f(at - grid.x * floor(at / grid.x), trunc(at / grid.x)) / grid.xy;
	const nextCell = vec2f(next - grid.x * floor(next / grid.x), trunc(next / grid.x)) / grid.xy;
	return vec4f(atCell, nextCell);
}

// How far AnimatedTexture's blendBetweenFrames mixes the next frame in: the elapsed fraction of
// the current frame when `play.w` is 1, else 0.
export function flipbookBlend(grid: Vec4f, play: Vec4f, time: float32): float32 {
	return play.w == 1.0 ? fract((time - play.x) * grid.w + trunc(play.y)) : 0.0;
}

// h3d.shader.DistanceFade: Heaps' nearFadeEnabled and farFadeEnabled are each side's end lying
// past its start (gpu3d.ms MOVING_FADE_*).
export function distanceFade(distance: float32, range: Vec4f): float32 {
	let near: float32 = 1.0;
	let far: float32 = 1.0;
	if (range.y > range.x) {
		near = clamp((distance - range.x) / (range.y - range.x), 0.0, 1.0);
	}
	if (range.w > range.z) {
		far = 1.0 - clamp((distance - range.z) / (range.w - range.z), 0.0, 1.0);
	}
	return min(near, far);
}

// h3d.shader.ColorKey on the texture's texel; its consumer, h2d.Drawable.colorKey, keys only
// opaque colours, so a key whose alpha is 0 keys nothing (gpu3d.ms MOVING_COLOR_KEY).
export function colorKeyed(texel: Vec4f, colorKey: Vec4f): boolean {
	const difference = texel - colorKey;
	return colorKey.w > 0.0 && dot(difference, difference) < 0.00001;
}

// The back texture is read on back faces through its own transform.
export function backUv(uv: Vec2f, matrix: Vec4f, offset: Vec4f): Vec2f {
	return mat2x2f(matrix.xy, matrix.zw) * uv + offset.xy;
}

// Heaps' AlphaMap read as KillAlpha reads its threshold: a pixel whose noise is below dissolve.x
// is discarded; above it, a band dissolve.y wide takes the edge colour, mixed by its alpha, while
// the threshold is above 0.
export function dissolveEdgeOver(
	color: Vec4f,
	noise: float32,
	dissolve: Vec4f,
	edge: Vec4f,
): Vec4f {
	const onEdge = dissolve.x > 0.0 && noise < dissolve.x + dissolve.y;
	return onEdge ? vec4f(mix(color.rgb, edge.rgb, edge.a), color.a) : color;
}

// three d4ea9b9 meshphong.glsl.js:94 and emissivemap_fragment: the emissive colour times the
// decoded map, added to the lit colour in linear light.
export function emittedOver(color: Vec4f, texel: Vec3f, emissive: Vec4f): Vec4f {
	const emitted = srgbToLinear(emissive.rgb) * srgbToLinear(texel) * emissive.a;
	return vec4f(linearToSrgb(srgbToLinear(color.rgb) + emitted), color.a);
}

// three d4ea9b9 normal_vertex.glsl.js:9 and normal_fragment_begin/maps: glTF's tangent, w the
// bitangent's sign, and on a flipped back face the whole frame turns with the normal.
export function mappedNormal(normal: Vec3f, tangent: Vec4f, face: float32, texel: Vec3f): Vec3f {
	const t = normalize(tangent.xyz);
	const sign: float32 = tangent.w < 0.0 ? -1.0 : 1.0;
	const bitangent = normalize(cross(normal, t)) * sign;
	const mapped = unpackedNormal(texel);
	return normalize(mapped.x * t + mapped.y * bitangent + mapped.z * normal) * face;
}

// A map of two channels (BC5, EAC RG11) reads 0 in blue on every backend, which glTF 2.0 §3.9.3
// keeps no tangent-space normal at, so its z is the one that makes a unit vector: three 61de141
// normal_fragment_maps.glsl.js USE_PACKED_NORMALMAP.
export function unpackedNormal(texel: Vec3f): Vec3f {
	const mapped = texel * 2.0 - 1.0;
	const z: float32 = texel.z > 0.0 ? mapped.z : sqrt(max(1.0 - dot(mapped.xy, mapped.xy), 0.0));
	return vec3f(mapped.x, mapped.y, z);
}

// What the material block holds, from the layout the key gives it.
function moving(b: LitBindings, key: LitKey): boolean {
	return key.uvTransform || key.backTexture || key.dissolve;
}

// The material block's layout follows the key: the moving layouts when a UV transform, a back
// texture or a dissolve reads them, the emissive ones when the key emits. Each reader below
// picks the member from the block the program declares.
export function materialOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.forwardSpecular) {
		return b.forwardSpecularMaterialParams.material;
	}
	if (key.lodBias) {
		return b.lodBiasMaterialParams.material;
	} else {
		if (key.pbr) {
			if (key.emissive) {
				return b.pbrEmissiveMaterialParams.material;
			} else {
				if (key.colorTransform) {
					return b.pbrColorTransformMaterialParams.material;
				} else {
					return b.pbrMaterialParams.material;
				}
			}
		} else {
			if (key.uvTransform || key.backTexture || key.dissolve) {
				if (key.emissive) {
					return b.movingEmissiveMaterialParams.material;
				} else {
					return b.movingMaterialParams.material;
				}
			} else {
				if (key.emissive) {
					return b.emissiveMaterialParams.material;
				} else {
					if (key.colorTransform) {
						return b.colorTransformMaterialParams.material;
					} else {
						return b.materialParams.material;
					}
				}
			}
		}
	}
}

export function materialColorOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.forwardSpecular) {
		return b.forwardSpecularMaterialParams.materialColor;
	}
	if (key.lodBias) {
		return b.lodBiasMaterialParams.materialColor;
	} else {
		if (key.pbr) {
			if (key.emissive) {
				return b.pbrEmissiveMaterialParams.materialColor;
			} else {
				if (key.colorTransform) {
					return b.pbrColorTransformMaterialParams.materialColor;
				} else {
					return b.pbrMaterialParams.materialColor;
				}
			}
		} else {
			if (key.uvTransform || key.backTexture || key.dissolve) {
				if (key.emissive) {
					return b.movingEmissiveMaterialParams.materialColor;
				} else {
					return b.movingMaterialParams.materialColor;
				}
			} else {
				if (key.emissive) {
					return b.emissiveMaterialParams.materialColor;
				} else {
					if (key.colorTransform) {
						return b.colorTransformMaterialParams.materialColor;
					} else {
						return b.materialParams.materialColor;
					}
				}
			}
		}
	}
}

// h3d.shader.ColorMatrix (ColorMatrix.hx:8-14) then h3d.shader.ColorAdd (ColorAdd.hx:8-12) on
// the surface colour, before the lights multiply it in, where Heaps runs a pass's own shaders.
export function colorTransformed(color: Vec4f, matrix: Mat4x4f, add: Vec4f): Vec4f {
	const rgb = (matrix * vec4f(color.rgb, 1.0)).rgb + add.rgb;
	return vec4f(rgb, (matrix * color).a);
}

export function colorMatrixOf(b: LitBindings, key: LitKey): Mat4x4f {
	if (key.pbr) {
		return b.pbrColorTransformMaterialParams.colorMatrix;
	} else {
		return b.colorTransformMaterialParams.colorMatrix;
	}
}

export function colorAddOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.pbr) {
		return b.pbrColorTransformMaterialParams.colorAdd;
	} else {
		return b.colorTransformMaterialParams.colorAdd;
	}
}

// The surface a lit program shades: `color` (the vertex colour, times the texel when textured)
// times the material's colour, as Heaps' BaseMesh multiplies its `color` param in.
export function tintedSurface(b: LitBindings, key: LitKey, color: Vec4f): Vec4f {
	return color * materialColorOf(b, key);
}

export function emissiveOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.pbr) {
		return b.pbrEmissiveMaterialParams.emissive;
	} else {
		if (key.uvTransform || key.backTexture || key.dissolve) {
			return b.movingEmissiveMaterialParams.emissive;
		} else {
			return b.emissiveMaterialParams.emissive;
		}
	}
}

function emissionOf(b: EmissiveBindings, key: EmissiveKey): Vec4f {
	if (key.pbr) {
		return b.pbrEmissiveMaterialParams.emissive;
	} else {
		if (key.uvTransform || key.backTexture || key.dissolve) {
			return b.movingEmissiveMaterialParams.emissive;
		} else {
			return b.emissiveMaterialParams.emissive;
		}
	}
}

export function emissive(lit: LitShaded, b: EmissiveBindings, key: EmissiveKey): LitShaded {
	const glow = textureSample(b.emissiveTexture, b.baseSampler, lit.uv).rgb;
	const color = emittedOver(lit.color, glow, emissionOf(b, key));
	return { color: color, uv: lit.uv, noise: lit.noise };
}

function dissolveParamsOf(b: DissolveBindings, key: DissolveKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.dissolve;
	} else {
		return b.movingMaterialParams.dissolve;
	}
}

function dissolveEdgeColorOf(b: DissolveBindings, key: DissolveKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.dissolveEdge;
	} else {
		return b.movingMaterialParams.dissolveEdge;
	}
}

export function dissolveDiscard(
	surface: SurfaceTexel,
	b: DissolveBindings,
	key: DissolveKey,
): SurfaceTexel {
	const noise = textureSample(b.dissolveTexture, b.dissolveSampler, surface.surfaceUv).x;
	if (noise < dissolveParamsOf(b, key).x) {
		discard();
	}
	return { texel: surface.texel, surfaceUv: surface.surfaceUv, noise: noise };
}

export function dissolveEdge(lit: LitShaded, b: DissolveBindings, key: DissolveKey): LitShaded {
	const color = dissolveEdgeOver(lit.color, lit.noise, dissolveParamsOf(b, key),
		dissolveEdgeColorOf(b, key));
	return { color: color, uv: lit.uv, noise: lit.noise };
}

function uvSinusDeformOf(b: UvTransformBindings, key: UvTransformKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.sinusDeform;
	} else {
		return b.movingMaterialParams.sinusDeform;
	}
}

function uvFlipbookGridOf(b: UvTransformBindings, key: UvTransformKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.flipbookGrid;
	} else {
		return b.movingMaterialParams.flipbookGrid;
	}
}

function uvFlipbookPlayOf(b: UvTransformBindings, key: UvTransformKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.flipbookPlay;
	} else {
		return b.movingMaterialParams.flipbookPlay;
	}
}

function uvColorKeyOf(b: UvTransformBindings, key: UvTransformKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.colorKey;
	} else {
		return b.movingMaterialParams.colorKey;
	}
}

function uvDistanceFadeOf(b: UvTransformBindings, key: UvTransformKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.distanceFade;
	} else {
		return b.movingMaterialParams.distanceFade;
	}
}

export function uvSinus(
	surface: SurfaceUv,
	b: UvTransformBindings,
	key: UvTransformKey,
): SurfaceUv {
	return { uv: sinusUv(surface.uv, uvSinusDeformOf(b, key), b.frameParams.frame.x) };
}

export function flipbookFrames(
	vertex: VertexUv,
	b: UvTransformBindings,
	key: UvTransformKey,
): FlipbookFrames {
	const grid = uvFlipbookGridOf(b, key);
	const play = uvFlipbookPlayOf(b, key);
	let frames: FlipbookFrames = { animatedUv: vec2f(0.0), animatedUv2: vec2f(0.0), blend: 0.0 };
	if (grid.z > 0.0) {
		const time = b.frameParams.frame.x;
		const cells = flipbookCells(grid, play, time);
		frames = {
			animatedUv: cells.xy,
			animatedUv2: cells.zw,
			blend: flipbookBlend(grid, play, time),
		};
	}
	return frames;
}

export function uvFlipbook(
	sample: SampleUv,
	b: UvTransformBindings,
	key: UvTransformKey,
	frames: FlipbookFrames,
): SampleUv {
	const grid = uvFlipbookGridOf(b, key);
	let flipped = sample;
	if (grid.z > 0.0) {
		const cell = sample.baseUv / grid.xy;
		flipped = {
			baseUv: cell + frames.animatedUv,
			nextUv: cell + frames.animatedUv2,
			blend: frames.blend,
		};
	}
	return flipped;
}

export function uvColorKey(
	surface: SurfaceTexel,
	b: UvTransformBindings,
	key: UvTransformKey,
): SurfaceTexel {
	if (colorKeyed(surface.texel, uvColorKeyOf(b, key))) {
		discard();
	}
	return surface;
}

export function uvDistanceFade(
	faded: LitFaded,
	b: UvTransformBindings,
	key: UvTransformKey,
): LitFaded {
	const eye = b.frameParams.cameraPosition.xyz;
	const fade = distanceFade(length(faded.worldPosition - eye), uvDistanceFadeOf(b, key));
	return {
		color: vec4f(faded.color.rgb, faded.color.a * fade),
		worldPosition: faded.worldPosition,
	};
}

export function pbrOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.pbrEmissiveMaterialParams.pbr;
	} else {
		if (key.colorTransform) {
			return b.pbrColorTransformMaterialParams.pbr;
		} else {
			return b.pbrMaterialParams.pbr;
		}
	}
}

export function specularOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.pbrEmissiveMaterialParams.specular;
	} else {
		if (key.colorTransform) {
			return b.pbrColorTransformMaterialParams.specular;
		} else {
			return b.pbrMaterialParams.specular;
		}
	}
}

// Bevy's calculate_F0_dielectric (pbr_functions.wesl:278-280) over its reflectance uniform, the
// specular tint times the reflectance (pbr_material.rs:1221): 0.04 at white and 0.5.
export function dielectricF0(specular: Vec4f): Vec3f {
	const reflectance = specular.rgb * specular.w;
	return reflectance * reflectance * 0.16;
}

export function parallaxStepsOf(b: LitBindings, key: LitKey): float32 {
	if (key.emissive) {
		return b.pbrEmissiveMaterialParams.parallax.x;
	} else {
		if (key.colorTransform) {
			return b.pbrColorTransformMaterialParams.parallax.x;
		} else {
			return b.pbrMaterialParams.parallax.x;
		}
	}
}

export function uvMatrixOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.pbr) {
		if (key.emissive) {
			return b.pbrEmissiveMaterialParams.uvMatrix;
		} else {
			if (key.colorTransform) {
				return b.pbrColorTransformMaterialParams.uvMatrix;
			} else {
				return b.pbrMaterialParams.uvMatrix;
			}
		}
	} else {
		if (key.emissive) {
			return b.movingEmissiveMaterialParams.uvMatrix;
		} else {
			return b.movingMaterialParams.uvMatrix;
		}
	}
}

export function uvMotionOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.pbr) {
		if (key.emissive) {
			return b.pbrEmissiveMaterialParams.uvMotion;
		} else {
			if (key.colorTransform) {
				return b.pbrColorTransformMaterialParams.uvMotion;
			} else {
				return b.pbrMaterialParams.uvMotion;
			}
		}
	} else {
		if (key.emissive) {
			return b.movingEmissiveMaterialParams.uvMotion;
		} else {
			return b.movingMaterialParams.uvMotion;
		}
	}
}

export function backUvMatrixOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.backUvMatrix;
	} else {
		return b.movingMaterialParams.backUvMatrix;
	}
}

export function backUvOffsetOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.backUvOffset;
	} else {
		return b.movingMaterialParams.backUvOffset;
	}
}

export function dissolveOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.dissolve;
	} else {
		return b.movingMaterialParams.dissolve;
	}
}

export function flipbookGridOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.flipbookGrid;
	} else {
		return b.movingMaterialParams.flipbookGrid;
	}
}

export function flipbookPlayOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.flipbookPlay;
	} else {
		return b.movingMaterialParams.flipbookPlay;
	}
}

export function distanceFadeOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.distanceFade;
	} else {
		return b.movingMaterialParams.distanceFade;
	}
}

export function sinusDeformOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.sinusDeform;
	} else {
		return b.movingMaterialParams.sinusDeform;
	}
}

export function colorKeyOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.colorKey;
	} else {
		return b.movingMaterialParams.colorKey;
	}
}

export function dissolveEdgeOf(b: LitBindings, key: LitKey): Vec4f {
	if (key.emissive) {
		return b.movingEmissiveMaterialParams.dissolveEdge;
	} else {
		return b.movingMaterialParams.dissolveEdge;
	}
}

// h3d.shader.ShadowSampling.sampleShadow with SAMPLING_NONE, on the maps dirShadowMap.ms draws. A
// spot's matrix is perspective, so the product is divided by w (ShadowSampling.hx:49-53); a
// position behind the spot (w <= 0), like a half of the block nobody wrote, reads lit.
// PENDING3D: spot-shadow-behind-lit
export function dirShadowAt(position: Vec3f, normal: Vec3f, b: LitBindings, key: LitKey): float32 {
	const depth = cascadeDepthOf(position, b.frameParams.cameraPosition.xyz,
		b.shadowParams.cascadeView);
	const count = cascadeCountOf(b.shadowParams.cascadeInfo);
	// A cascade known when the shader compiles: indexing the matrices by a value costs a Mali-G615 0.6 ms a frame.
	if (count == 1) {
		if (depth >= b.shadowParams.cascadeFar.x) {
			return 1.0;
		}
		return cascadeShadowAt(position, normal, b, 0, key);
	}
	const cascade = cascadeIndexOf(depth, b.shadowParams.cascadeFar, b.shadowParams.cascadeInfo);
	if (cascade >= count) {
		return 1.0;
	}
	const lit = cascadeShadowAt(position, normal, b, cascade, key);
	const blend = cascadeBlendOf(depth, cascade, b.shadowParams.cascadeFar,
		b.shadowParams.cascadeInfo);
	if (blend > 0.0) {
		return mix(lit, cascadeShadowAt(position, normal, b, cascade + 1, key), blend);
	}
	return lit;
}

export function cascadeShadowAt(
	position: Vec3f,
	normal: Vec3f,
	b: LitBindings,
	cascade: int32,
	key: LitKey,
): float32 {
	const at = cascadeReceiverOf(position, normal, b.shadowParams.cascadeMatrices[cascade],
		b.shadowParams.cascadeView, b.shadowParams.cascadeFilter.y);
	if (key.shadowPcf5) {
		return cascadePcf5At(mapCoord(at, b.shadowParams.cascadeMatrices[cascade]), b, cascade);
	}
	const texel = cascadeTexelOf(at, b.shadowParams.cascadeMatrices[cascade],
		b.shadowParams.cascadeView);
	const scale = b.shadowParams.cascadeFilter.x;
	let lit: float32 = 0.0;
	if (texel.w < 0.5 || scale <= 0.0) {
		const stored = textureLoad(b.shadowMap, vec2i(texel.xy), cascade, 0).x;
		lit = cascadeLitOf(texel, stored, b.shadowParams.cascadeInfo);
	} else {
		const uv = mapCoord(at, b.shadowParams.cascadeMatrices[cascade]);
		const size = (b.shadowParams.cascadeView.w + 0.5) as int32;
		const rotation = poissonRotation(at);
		for (let tap = 0; tap < PCF_SAMPLES; tap++) {
			const at = pcfTexelOf(uv, size, poissonOffset(tap, rotation, scale));
			const stored = textureLoad(b.shadowMap, at, cascade, 0).x;
			lit = lit + cascadeLitOf(texel, stored, b.shadowParams.cascadeInfo);
		}
		lit = lit / (PCF_SAMPLES as float32);
	}
	return lit;
}

// Godot's gl_compatibility SHADOW_MODE_PCF_5 (drivers/gles3/shaders/scene.glsl:1192-1199, Godot
// 4.5): the receiver's point and four axial points a filter step away, each a bilinear hardware
// comparison of 2x2 texels, where Pcf reads and compares PCF_SAMPLES texels in the shader.
export function cascadePcf5At(at: Vec4f, b: LitBindings, cascade: int32): float32 {
	if (at.w < 0.5) {
		return 1.0;
	}
	const uv = at.xy;
	const step = b.shadowParams.cascadeFilter.x / b.shadowParams.cascadeView.w;
	const reference = clamp(at.z, 0.0, 1.0) - b.shadowParams.cascadeInfo.z;
	let lit: float32 = textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler, uv,
		cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv + vec2f(step, 0.0), cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv - vec2f(step, 0.0), cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv + vec2f(0.0, step), cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv - vec2f(0.0, step), cascade, reference);
	return mix(1.0, lit / 5.0, b.shadowParams.cascadeInfo.w);
}

export function dirShadowAt(position: Vec3f, normal: Vec3f, b: UnlitBindings, key: LitKey): float32 {
	const depth = cascadeDepthOf(position, b.frameParams.cameraPosition.xyz,
		b.shadowParams.cascadeView);
	const count = cascadeCountOf(b.shadowParams.cascadeInfo);
	// A cascade known when the shader compiles: indexing the matrices by a value costs a Mali-G615 0.6 ms a frame.
	if (count == 1) {
		if (depth >= b.shadowParams.cascadeFar.x) {
			return 1.0;
		}
		return cascadeShadowAt(position, normal, b, 0, key);
	}
	const cascade = cascadeIndexOf(depth, b.shadowParams.cascadeFar, b.shadowParams.cascadeInfo);
	if (cascade >= count) {
		return 1.0;
	}
	const lit = cascadeShadowAt(position, normal, b, cascade, key);
	const blend = cascadeBlendOf(depth, cascade, b.shadowParams.cascadeFar,
		b.shadowParams.cascadeInfo);
	if (blend > 0.0) {
		return mix(lit, cascadeShadowAt(position, normal, b, cascade + 1, key), blend);
	}
	return lit;
}

export function cascadeShadowAt(
	position: Vec3f,
	normal: Vec3f,
	b: UnlitBindings,
	cascade: int32,
	key: LitKey,
): float32 {
	const at = cascadeReceiverOf(position, normal, b.shadowParams.cascadeMatrices[cascade],
		b.shadowParams.cascadeView, b.shadowParams.cascadeFilter.y);
	if (key.shadowPcf5) {
		return cascadePcf5At(mapCoord(at, b.shadowParams.cascadeMatrices[cascade]), b, cascade);
	}
	const texel = cascadeTexelOf(at, b.shadowParams.cascadeMatrices[cascade],
		b.shadowParams.cascadeView);
	const scale = b.shadowParams.cascadeFilter.x;
	let lit: float32 = 0.0;
	if (texel.w < 0.5 || scale <= 0.0) {
		const stored = textureLoad(b.shadowMap, vec2i(texel.xy), cascade, 0).x;
		lit = cascadeLitOf(texel, stored, b.shadowParams.cascadeInfo);
	} else {
		const uv = mapCoord(at, b.shadowParams.cascadeMatrices[cascade]);
		const size = (b.shadowParams.cascadeView.w + 0.5) as int32;
		const rotation = poissonRotation(at);
		for (let tap = 0; tap < PCF_SAMPLES; tap++) {
			const at = pcfTexelOf(uv, size, poissonOffset(tap, rotation, scale));
			const stored = textureLoad(b.shadowMap, at, cascade, 0).x;
			lit = lit + cascadeLitOf(texel, stored, b.shadowParams.cascadeInfo);
		}
		lit = lit / (PCF_SAMPLES as float32);
	}
	return lit;
}

export function cascadePcf5At(at: Vec4f, b: UnlitBindings, cascade: int32): float32 {
	if (at.w < 0.5) {
		return 1.0;
	}
	const uv = at.xy;
	const step = b.shadowParams.cascadeFilter.x / b.shadowParams.cascadeView.w;
	const reference = clamp(at.z, 0.0, 1.0) - b.shadowParams.cascadeInfo.z;
	let lit: float32 = textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler, uv,
		cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv + vec2f(step, 0.0), cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv - vec2f(step, 0.0), cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv + vec2f(0.0, step), cascade, reference);
	lit = lit + textureSampleCompareLevel(b.shadowDepthMap, b.shadowCompareSampler,
		uv - vec2f(0.0, step), cascade, reference);
	return mix(1.0, lit / 5.0, b.shadowParams.cascadeInfo.w);
}

export function spotShadowAt(position: Vec3f, normal: Vec3f, b: LitBindings, caster: int32): float32 {
	const receiver = b.shadowParams.spotReceivers[caster];
	const biased = position + normal * (receiver.x * length(position - receiver.yzw));
	const p = mapCoord(biased, b.shadowParams.spotMatrices[caster]);
	if (p.w < 0.5) {
		return 1.0;
	}
	const size = (b.shadowParams.spotShadow.z + 0.5) as int32;
	const scale = b.shadowParams.spotShadow.w;
	if (scale <= 0.0) {
		const depth = textureLoad(b.spotShadowMap, pcfTexelOf(p, size, vec2f(0.0)), caster, 0).x;
		return mapLit(p.z, depth, b.shadowParams.spotShadow.x, b.shadowParams.spotShadow.y);
	}
	const rotation = poissonRotation(biased);
	let lit: float32 = 0.0;
	for (let tap = 0; tap < PCF_SAMPLES; tap++) {
		const at = pcfTexelOf(p, size, poissonOffset(tap, rotation, scale));
		const depth = textureLoad(b.spotShadowMap, at, caster, 0).x;
		lit = lit + mapLit(p.z, depth, b.shadowParams.spotShadow.x, b.shadowParams.spotShadow.y);
	}
	return lit / (PCF_SAMPLES as float32);
}

export function cubeFaceOf(toPosition: Vec3f): int32 {
	const axes = abs(toPosition);
	if (axes.x >= axes.y && axes.x >= axes.z) {
		return toPosition.x > 0.0 ? 0 : 1;
	}
	if (axes.y >= axes.z) {
		return toPosition.y > 0.0 ? 2 : 3;
	}
	return toPosition.z > 0.0 ? 4 : 5;
}

// Where `toPosition` falls on the map of the face it points into, from the map's first row, by the
// right and up of that face (cubeShadow.ms faceForward and faceUp, 90 degrees).
export function cubeFaceUv(toPosition: Vec3f, face: int32): Vec2f {
	const p = toPosition;
	let across = vec2f(p.x, -p.y);
	if (face == 0) {
		across = vec2f(p.z, -p.y);
	} else if (face == 1) {
		across = vec2f(-p.z, -p.y);
	} else if (face == 2) {
		across = vec2f(-p.x, p.z);
	} else if (face == 3) {
		across = vec2f(-p.x, -p.z);
	} else if (face == 4) {
		across = vec2f(-p.x, -p.y);
	}
	const axes = abs(p);
	return across / max(axes.x, max(axes.y, axes.z)) * 0.5 + 0.5;
}

// Unlike the spot's, CubeShadowMap compares world distances with a world-unit bias
// (isUsingWorldDist, ShadowSampling.compareDepth), so the stored depth is turned back into one.
function cubeTapAt(position: Vec3f, b: LitBindings, caster: int32): float32 {
	const toPosition = position - b.shadowParams.cubeLights[caster].xyz;
	const near = b.shadowParams.cubeLights[caster].w;
	const far = b.shadowParams.cubeRanges[caster].x;
	const axes = abs(toPosition);
	const axis = max(axes.x, max(axes.y, axes.z));
	if (axis <= 0.0) {
		return 1.0;
	}
	const face = cubeFaceOf(toPosition);
	const size = (b.shadowParams.cubeShadow.z + 0.5) as int32;
	const at = pcfTexelOf(vec4f(cubeFaceUv(toPosition, face), 0.0, 1.0), size, vec2f(0.0));
	const depth = textureLoad(b.cubeShadowMap, at, caster * 6 + face, 0).x;
	const distance = length(toPosition);
	const along = near * far / (far - depth * (far - near)) * (distance / axis);
	return mapLit(distance / far, along / far, b.shadowParams.cubeShadow.x / far,
		b.shadowParams.cubeShadow.y);
}

// cubeShadowPcf's taps turn the light-to-receiver direction and keep its distance, each read
// from the face it then points into.
export function cubeShadowAt(position: Vec3f, normal: Vec3f, b: LitBindings, caster: int32): float32 {
	const scale = b.shadowParams.cubeShadow.w / b.shadowParams.cubeShadow.z;
	const light = b.shadowParams.cubeLights[caster].xyz;
	const at = position + normal * (b.shadowParams.cubeRanges[caster].y * length(position - light));
	const toPosition = at - light;
	const distance = length(toPosition);
	let lit: float32 = 0.0;
	if (!(scale > 0.0) || !(distance > 0.0)) {
		lit = cubeTapAt(at, b, caster);
	} else {
		const direction = toPosition / distance;
		for (let tap = 0; tap < CUBE_PCF_SAMPLES; tap++) {
			const turned = normalize(direction + CUBE_PCF_OFFSETS[tap] * scale);
			lit = lit + cubeTapAt(light + turned * distance, b, caster);
		}
		lit = lit / (CUBE_PCF_SAMPLES as float32);
	}
	return lit;
}

// Which of a map's casters is named `named`, -1 for none of them.
export function casterOf(casters: Vec4f, named: float32): int32 {
	if (casters.x == named) {
		return 0;
	}
	if (casters.y == named) {
		return 1;
	}
	if (casters.z == named) {
		return 2;
	}
	return casters.w == named ? 3 : -1;
}

// A positioned light's shadow (SpotShadow's sampleShadow, DefaultForward.hx:179-191): 1 unless the
// light block names record `i` as one of the spot map's or the cube map's casters.
export function recordShadowAt(
	position: Vec3f,
	normal: Vec3f,
	b: LitBindings,
	key: LitKey,
	i: int32,
): float32 {
	let lit: float32 = 1.0;
	if (key.shadowed) {
		if (key.noRecordMaps) {
			return lit;
		} else {
			const named = (i + 1) as float32;
			const spot = casterOf(b.lightParams.spotCasters, named);
			const cube = casterOf(b.lightParams.cubeCasters, named);
			if (spot >= 0) {
				lit = spotShadowAt(position, normal, b, spot);
			} else if (cube >= 0) {
				lit = cubeShadowAt(position, normal, b, cube);
			}
		}
	}
	return lit;
}

// The record of the fragment's cluster: the offset into the index list, the point light count,
// the spot count.
export function litClusterOf(frag: Vec2f, position: Vec3f, b: LitBindings): Vec4i {
	const cluster = fragmentClusterOf(frag, position, b.lightParams.clusterGrid,
		b.lightParams.clusterFactors, b.lightParams.clusterView, b.lightParams.clusterScreen);
	return vec4i(textureLoad(b.clusterRecords, dataTexelOf(cluster), 0));
}

export function litLightOf(b: LitBindings, cluster: Vec4i, k: int32): int32 {
	const j = cluster.x + k;
	return indexOfWord(textureLoad(b.clusterIndices, indexTexelOf(j), 0), j);
}

export function litTexelOf(b: LitBindings, light: int32, texel: int32): Vec4f {
	return textureLoad(b.lightRecords, recordTexelOf(light, texel), 0);
}

// Texel 2 of record `light`, whose w is the light's kind: 0, a point, in a program linked for a
// frame that holds no other kind.
export function litShapeOf(b: LitBindings, key: LitKey, light: int32): Vec4f {
	if (key.pointLightsOnly) {
		return vec4f(0.0);
	}
	return litTexelOf(b, light, 2);
}

export function billboardClusterOf(frag: Vec2f, position: Vec3f, b: BillboardBindings): Vec4i {
	const cluster = fragmentClusterOf(frag, position, b.lightParams.clusterGrid,
		b.lightParams.clusterFactors, b.lightParams.clusterView, b.lightParams.clusterScreen);
	return vec4i(textureLoad(b.clusterRecords, dataTexelOf(cluster), 0));
}

export function billboardLightOf(b: BillboardBindings, cluster: Vec4i, k: int32): int32 {
	const j = cluster.x + k;
	return indexOfWord(textureLoad(b.clusterIndices, indexTexelOf(j), 0), j);
}

export function billboardTexelOf(b: BillboardBindings, light: int32, texel: int32): Vec4f {
	return textureLoad(b.lightRecords, recordTexelOf(light, texel), 0);
}

// h3d.shader.pbr.Direct (Lighting.hx:125-145) for one light, in linear light: Cook-Torrance GGX
// with Schlick-GGX visibility and the exp2 Fresnel (BRDF.hx:40-63), F0 = mix(dielectric, albedo,
// metalness) (PropsImport.hx:74). `radiance` excludes N.L and the shadow; `occlusionFactor` is
// pbrOcclusionFactor, whose Heaps default is 0 (Light.hx:10), so glTF's ambient-only occlusion
// holds. pbrResponse.ms is its CPU oracle, minus the validation a shader cannot report: roughness 0
// has no guard in Heaps either, so a material never carries it (material.ms pbrValues).
export function pbrDirect(
	albedo: Vec3f,
	metalness: float32,
	dielectric: Vec3f,
	roughness: float32,
	normal: Vec3f,
	view: Vec3f,
	light: Vec3f,
	radiance: Vec3f,
	shadow: float32,
	occlusionFactor: float32,
	occlusion: float32,
): Vec3f {
	return pbrDirectSpecular(albedo, metalness, dielectric, roughness, normal, view, light, light,
		radiance, shadow, occlusionFactor, occlusion);
}

// pbrDirect with Direct's pbrSpecularLightDirection (Lighting.hx:119-121): `specularLight` only
// feeds the half vector, as a rectangle or capsule light's representative point does, while N.L
// and the geometry term keep the diffuse `light`.
export function pbrDirectSpecular(
	albedo: Vec3f,
	metalness: float32,
	dielectric: Vec3f,
	roughness: float32,
	normal: Vec3f,
	view: Vec3f,
	light: Vec3f,
	specularLight: Vec3f,
	radiance: Vec3f,
	shadow: float32,
	occlusionFactor: float32,
	occlusion: float32,
): Vec3f {
	if (dot(radiance, radiance) <= 0.0001) {
		return vec3f(0.0);
	}
	const n = normalize(normal);
	const v = normalize(view);
	const l = normalize(light);
	const nl = clamp(dot(n, l), 0.0, 1.0);
	if (nl <= 0.0) {
		return vec3f(0.0);
	}
	const h = normalize(normalize(specularLight) + v);
	const nh = clamp(dot(n, h), 0.0, 1.0);
	const vh = clamp(dot(v, h), 0.0, 1.0);
	const nv = clamp(dot(n, v), 0.0, 1.0);
	const alpha = roughness * roughness;
	const alpha2 = alpha * alpha;
	const denominator = nh * nh * (alpha2 - 1.0) + 1.0;
	const distribution = alpha2 / (3.14159265358979 * denominator * denominator);
	const remapped = roughness + 1.0;
	const k = remapped * remapped * 0.125;
	const visibility = (1.0 / (nv * (1.0 - k) + k)) * (1.0 / (nl * (1.0 - k) + k)) * 0.25;
	const f0 = mix(dielectric, albedo, metalness);
	const fresnel = f0 + (1.0 - f0) * exp2((-5.55473 * vh - 6.98316) * vh);
	const specular = max(fresnel * (distribution * visibility), vec3f(0.0));
	const diffuse = albedo * (1.0 / 3.14159265358979) * (1.0 - metalness) * (1.0 - fresnel);
	const reach = nl * shadow * mix(1.0, occlusion, occlusionFactor);
	return (diffuse + specular) * radiance * reach;
}

// How much of the light around it reaches the surface at pixel `frag` of a frame with ambient
// occlusion, 1 in one without; it takes the place of a material's own occlusion where it is the
// lower, as Filament's diffuseAO does (surface_light_indirect.fs evaluateIBL) and Bevy's.
export function occlusionAt(b: LitBindings, frag: Vec2f): float32 {
	if (b.frameParams.cameraPosition.w != 1.0) {
		return 1.0;
	}
	return textureLoad(b.ambientOcclusion, vec2i(frag), 0).x;
}

// Bevy pbr_lighting.wesl:527-538, the analytic split sum standing in for Heaps' irrLut: the
// scale and bias of F0 in the specular response.
export function splitSum(roughness: float32, nv: float32): Vec2f {
	const rx = 1.0 - roughness;
	const ry = 0.0425 - 0.0275 * roughness;
	const a004 = min(rx * rx, exp2(-9.28 * nv)) * rx + ry;
	return max(
		vec2f(-1.04 * a004 + 1.04 - 0.572 * roughness, 1.04 * a004 - 0.04 + 0.022 * roughness),
		vec2f(0.00005),
	);
}

// Renderer.hx:716 irrRotation turned about this frame's up axis, Heaps' z.
function envTurned(d: Vec3f, turn: Vec4f): Vec3f {
	return vec3f(d.x * turn.z - d.z * turn.w, d.y, d.x * turn.w + d.z * turn.z);
}

// h3d.shader.pbr.Indirect without the sky and emissive terms (Lighting.hx:85-99): `irradiance`
// falls about the normal, `radiance` comes along the reflection.
export function pbrIndirectLight(
	albedo: Vec3f,
	metalness: float32,
	dielectric: Vec3f,
	roughness: float32,
	nv: float32,
	irradiance: Vec3f,
	radiance: Vec3f,
): Vec3f {
	const f0 = mix(dielectric, albedo, metalness);
	const fresnel =
		f0 + (max(vec3f(1.0 - roughness), f0) - f0) * exp2((-5.55473 * nv - 6.98316) * nv);
	const lut = splitSum(roughness, nv);
	return irradiance * albedo * (1.0 - metalness) * (1.0 - fresnel) +
		radiance * (fresnel * lut.x + lut.y);
}

// The flat ambient as an environment of one colour, so a metal reflects it.
export function pbrAmbient(
	albedo: Vec3f,
	metalness: float32,
	dielectric: Vec3f,
	roughness: float32,
	normal: Vec3f,
	view: Vec3f,
	ambient: Vec3f,
	occlusion: float32,
): Vec3f {
	const nv = max(dot(normalize(normal), normalize(view)), 0.0);
	return pbrIndirectLight(albedo, metalness, dielectric, roughness, nv, ambient, ambient) *
		occlusion;
}

// pbrIndirectLight under an environment: the baked irradiance and the specular cube at
// roughness * irrSpecularLevels, both turned, times irrPower and the occlusion. envParams holds
// irrPower, irrSpecularLevels and the turn's cosine and sine.
export function pbrEnvironmentLight(
	albedo: Vec3f,
	metalness: float32,
	dielectric: Vec3f,
	roughness: float32,
	normal: Vec3f,
	view: Vec3f,
	occlusion: float32,
	b: LitBindings,
): Vec3f {
	const n = normalize(normal);
	const v = normalize(view);
	const nv = max(dot(n, v), 0.0);
	const turn = b.frameParams.envParams;
	const irradiance = textureSampleLevel(b.envDiffuse, b.envSampler, envTurned(n, turn), 0.0).rgb;
	const radiance = textureSampleLevel(b.envSpecular, b.envSampler,
		envTurned(reflect(-v, n), turn), roughness * turn.y).rgb;
	return pbrIndirectLight(albedo, metalness, dielectric, roughness, nv, irradiance, radiance) *
		(turn.x * occlusion);
}

// Heaps' Parallax layer count (Parallax.hx:40): `steps` at a grazing view down to MIN_LAYERS 6
// head-on, where PbrMaterial turns a step count of 0 into MAX_LAYERS 24 (PbrMaterial.hx:361).
export function parallaxLayers(viewZ: float32, steps: float32): float32 {
	const most: float32 = steps > 0.0 ? steps : 24.0;
	return mix(most, 6.0, clamp(abs(viewZ), 0.0, 1.0));
}

// Heaps' Parallax (h3d/shader/Parallax.hx) at the material's step count, reading the height
// from the pbr-maps texture's alpha as PbrMaterial hands it its props texture. Its bitangent is
// n x t where NormalMap's is n x t * -w, so it is mappedNormal's negated: the tangent's w still
// turns it on a mirrored island, where Heaps leaves that to invertBasis.
export function parallaxUv(
	b: LitBindings,
	uv: Vec2f,
	view: Vec3f,
	normal: Vec3f,
	tangent: Vec4f,
	amount: float32,
	steps: float32,
): Vec2f {
	const t = normalize(tangent.xyz);
	const sign: float32 = tangent.w < 0.0 ? -1.0 : 1.0;
	const bitangent = normalize(cross(normal, t)) * -sign;
	const viewNs = normalize(vec3f(dot(view, t), dot(view, bitangent), dot(view, normal)));
	const layers = parallaxLayers(viewNs.z, steps);
	const layerDepth = 1.0 / layers;
	const delta = viewNs.xy * (-amount / (viewNs.z * layers));
	let at = uv;
	let depth = 1.0 - textureSampleLevel(b.metalRoughTexture, b.baseSampler, at, 0.0).a;
	let layer: float32 = 0.0;
	while (layer < depth) {
		at = at + delta;
		depth = 1.0 - textureSampleLevel(b.metalRoughTexture, b.baseSampler, at, 0.0).a;
		layer = layer + layerDepth;
	}
	const previous = at - delta;
	const after = depth - layer;
	const before = 1.0 - textureSample(b.metalRoughTexture, b.baseSampler, previous).a - layer +
		layerDepth;
	return mix(at, previous, after / (after - before));
}

// Roughness floors at 0.089 as Bevy's clampedPerceptualRoughness (pbr_lighting.wesl:550): a
// texel of 0 has no BRDF response, and a texture cannot be refused per pixel.
export function pbrMapped(b: LitBindings, key: LitKey, uv: Vec2f, occlusionUv: Vec2f): Vec3f {
	const metalRoughTexel = textureSample(b.metalRoughTexture, b.baseSampler, uv);
	const occluded = textureSample(b.occlusionTexture, b.baseSampler, occlusionUv).r;
	const values = pbrOf(b, key);
	return vec3f(
		values.x * metalRoughTexel.b,
		max(values.y * metalRoughTexel.g, 0.089),
		values.z * (1.0 + values.w * (occluded - 1.0)),
	);
}

// The lit surface under the PBR path: the material's albedo (linear, saturated as the material
// says) under the same ambient, directional and point lights litShade reads, from the camera
// frame.cameraPosition names. The sun is shadowed, as Heaps' `shadow` scales every light of a
// pass; a positioned light's own is recordShadowAt's. `specular` is the
// material's specular tint and reflectance, its tint times the texel under Heaps' SpecularTexture
// (h3d/shader/SpecularTexture.hx:11), as Bevy carries one specular_tint (pbr_fragment.wgsl:300-325).
// The hook site an app segment shapes a surface at (appMaterial.ms), Godot's fragment(), once
// per fragment before any light: `albedo` is the linear surface colour every light is multiplied
// by, `alpha` its coverage, and `emission` is linear light added after the lights, not times the
// albedo (scene_forward_clustered.glsl:3183 @cafc17a). Each field the segment returns is the one
// the lights read, `normal` also the one written to the normal target.
export struct SurfaceIncoming {
	normal: Vec3f;
	position: Vec3f;
	albedo: Vec3f;
	alpha: float32;
	emission: Vec3f;
}

export function surfaceOf(
	n: Vec3f,
	position: Vec3f,
	surfaceColor: Vec4f,
	b: LitBindings,
	key: LitKey,
): SurfaceIncoming {
	const incoming: SurfaceIncoming = {
		normal: n, position: position,
		albedo: srgbToLinear(saturated(surfaceColor.rgb, materialOf(b, key).y)),
		alpha: surfaceColor.a, emission: vec3f(0.0),
	};
	return hook(incoming);
}

export function pbrShade(
	surface: SurfaceIncoming,
	surfaceNormal: Vec3f,
	frag: Vec2f,
	b: LitBindings,
	key: LitKey,
	values: Vec3f,
	specular: Vec4f,
): Vec4f {
	const n = surface.normal;
	const position = surface.position;
	const albedo = surface.albedo;
	const dielectric = dielectricF0(specular);
	const view = b.frameParams.cameraPosition.xyz - position;
	const dir = b.lightParams.dirLight;
	let shadow: float32 = 1.0;
	if (key.shadowed) {
		shadow = dirShadowAt(position, surfaceNormal, b, key);
	}
	const sun = srgbToLinear(b.lightParams.dirColor.rgb) * dir.w;
	const occlusion = min(values.z, occlusionAt(b, frag));
	let light = vec3f(0.0);
	if (b.frameParams.envParams.x > 0.0) {
		light = pbrEnvironmentLight(albedo, values.x, dielectric, values.y, n, view, occlusion,
			b);
	} else {
		light = pbrAmbient(albedo, values.x, dielectric, values.y, n, view,
			srgbToLinear(b.lightParams.ambient.rgb), occlusion);
	}
	light = light + pbrDirect(albedo, values.x, dielectric, values.y, n, view, dir.xyz, sun,
		shadow, 0.0, values.z);
	for (let k = 0; k < (b.lightParams.dirCount.x as int32); k++) {
		const fill = b.lightParams.fillLights[k];
		light = light + pbrDirect(albedo, values.x, dielectric, values.y, n, view, fill.xyz,
			srgbToLinear(b.lightParams.fillColors[k].rgb) * fill.w, 1.0, 0.0, values.z);
	}
	const eye = normalize(view);
	const reflected = -eye - n * (2.0 * dot(-eye, n));
	const cluster = litClusterOf(frag, position, b);
	for (let k = 0; k < cluster.y + cluster.z; k++) {
		const i = litLightOf(b, cluster, k);
		const at = litTexelOf(b, i, 0);
		const tint = litTexelOf(b, i, 1);
		const a = litShapeOf(b, key, i);
		const bb = litTexelOf(b, i, 3);
		const cookie = recordCookieAt(position, b, key, i);
		if (cookie.w > 0.5) {
			const sample = cookieSpotSample(position, at, tint);
			const radiance = srgbToLinear(tint.rgb) * cookie.rgb * (sample.w * at.w);
			light = light + pbrDirectSpecular(albedo, values.x, dielectric, values.y, n, view,
				sample.xyz, sample.xyz, radiance,
				recordShadowAt(position, surfaceNormal, b, key, i), 0.0, values.z);
		} else if (a.w < 0.5) {
			const toLight = at.xyz - position;
			const radiance = srgbToLinear(tint.rgb) * (lightWindow(length(toLight), tint.a) * at.w);
			light = light + pbrDirect(albedo, values.x, dielectric, values.y, n, view, toLight,
				radiance, recordShadowAt(position, surfaceNormal, b, key, i), 0.0, values.z);
		} else {
			const cc = litTexelOf(b, i, 4);
			const sample = shapedSample(position, at, tint, a, bb, cc, litTexelOf(b, i, 5));
			const radiance = srgbToLinear(tint.rgb) * (sample.w * at.w);
			const specular = shapedSpecularDir(position, reflected, sample.xyz, at, a, bb, cc);
			light = light + pbrDirectSpecular(albedo, values.x, dielectric, values.y, n, view,
				sample.xyz, specular, radiance,
				recordShadowAt(position, surfaceNormal, b, key, i), 0.0, values.z);
		}
	}
	return vec4f(linearToSrgb(light + surface.emission), surface.alpha);
}

// The lit surface: its colour (the vertex colour, times the texel when textured) under the
// ambient, directional and point lights, saturated as the material says.
// The hook site an app segment lights a surface at (appMaterial.ms), Godot's light(), once for the
// sun and once per light record: `direction` points toward the light, `color` is linear and
// carries the light's power, `attenuation` is the shadow factor, `albedo` is the linear surface
// colour the sum is multiplied by, and `diffuse` is Void's term, which a segment replaces. A
// record gives its raw `lightPosition` and `range` (0 for the sun), so a segment applies its own
// falloff; a spot's cone and a cookie are in Void's `diffuse` only.
export struct LightIncoming {
	normal: Vec3f;
	position: Vec3f;
	albedo: Vec3f;
	direction: Vec3f;
	color: Vec3f;
	attenuation: float32;
	lightPosition: Vec3f;
	range: float32;
	diffuse: Vec3f;
}

function lightDiffuse(incoming: LightIncoming): Vec3f {
	return hook(incoming).diffuse;
}

// A light record's term: `diffuse` is Void's, already times `shadow`.
export function recordDiffuse(
	n: Vec3f,
	position: Vec3f,
	albedo: Vec3f,
	at: Vec4f,
	tint: Vec4f,
	shadow: float32,
	diffuse: Vec3f,
): Vec3f {
	const incoming: LightIncoming = {
		normal: n, position: position, albedo: albedo, direction: normalize(at.xyz - position),
		color: srgbToLinear(tint.rgb) * at.w, attenuation: shadow, lightPosition: at.xyz,
		range: abs(tint.a), diffuse: diffuse,
	};
	return lightDiffuse(incoming);
}

// The ambient term before any light is added, linear, per surface point: a segment replaces
// `light` (a hemisphere from the normal, as Godot's fragment() adds to EMISSION).
export struct AmbientIncoming {
	normal: Vec3f;
	position: Vec3f;
	albedo: Vec3f;
	light: Vec3f;
}

// The directional lights after the sun, each through the light hook as the sun is, unshadowed.
export function fillLight(n: Vec3f, position: Vec3f, albedo: Vec3f, b: LitBindings, key: LitKey): Vec3f {
	let light = vec3f(0.0);
	for (let k = 0; k < (b.lightParams.dirCount.x as int32); k++) {
		const fill = b.lightParams.fillLights[k];
		const color = srgbToLinear(b.lightParams.fillColors[k].rgb);
		light = light + sunDiffuse(n, position, albedo, fill.xyz, color, fill.w, 1.0);
		if (key.forwardSpecular) {
			light = light + color * forwardSpecularAt(n, fill.xyz, position, b) * fill.w;
		}
	}
	return light;
}

export function sunDiffuse(
	n: Vec3f,
	position: Vec3f,
	albedo: Vec3f,
	direction: Vec3f,
	color: Vec3f,
	power: float32,
	shadow: float32,
): Vec3f {
	const incoming: LightIncoming = {
		normal: n, position: position, albedo: albedo, direction: direction, color: color * power,
		attenuation: shadow, lightPosition: vec3f(0.0), range: 0.0,
		diffuse: color * (max(dot(n, direction), 0.0) * (power * shadow)),
	};
	return lightDiffuse(incoming);
}

export function ambientLight(n: Vec3f, position: Vec3f, albedo: Vec3f, light: Vec3f): Vec3f {
	const incoming: AmbientIncoming = { normal: n, position: position, albedo: albedo, light: light };
	return hook(incoming).light;
}

export function litShade(
	surface: SurfaceIncoming,
	surfaceNormal: Vec3f,
	frag: Vec2f,
	b: LitBindings,
	key: LitKey,
): Vec4f {
	const n = surface.normal;
	const position = surface.position;
	const albedo = surface.albedo;
	const dir = b.lightParams.dirLight;
	let shadow: float32 = 1.0;
	if (key.shadowed) {
		shadow = dirShadowAt(position, surfaceNormal, b, key);
	}
	const sun = dir.w * shadow;
	let light = ambientLight(n, position, albedo,
		srgbToLinear(b.lightParams.ambient.rgb) * occlusionAt(b, frag)) +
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
		const cookie = recordCookieAt(position, b, key, i);
		let lit = vec3f(0.0);
		if (cookie.w > 0.5) {
			const sample = cookieSpotSample(position, at, tint);
			lit = srgbToLinear(tint.rgb) * cookie.rgb *
				(sample.w * max(dot(n, sample.xyz), 0.0) * at.w);
		} else {
			lit = lightAt(position, n, at, tint, litShapeOf(b, key, i), litTexelOf(b, i, 3),
				litTexelOf(b, i, 4), litTexelOf(b, i, 5));
		}
		const shadow = recordShadowAt(position, surfaceNormal, b, key, i);
		light = light + recordDiffuse(n, position, albedo, at, tint, shadow, lit * shadow);
		if (key.forwardSpecular) {
			const shine = recordSpecularAt(position, n, at, tint, litShapeOf(b, key, i),
				litTexelOf(b, i, 3), litTexelOf(b, i, 4), litTexelOf(b, i, 5), b);
			light = light + (cookie.w > 0.5 ? shine * cookie.rgb : shine) * shadow;
		}
	}
	return vec4f(linearToSrgb(albedo * light + surface.emission), surface.alpha);
}

// Heaps' CubeMap (h3d/shader/CubeMap.hx:10-20): the colour's rgb times the material's cube texel
// along the normal, or along the view reflected in it.
export function cubeMapped(
	b: LitBindings,
	key: LitKey,
	color: Vec4f,
	n: Vec3f,
	position: Vec3f,
): Vec4f {
	const at = cubeDirection(key, n, position, b.frameParams.cameraPosition.xyz);
	return vec4f(color.rgb * textureSample(b.reflectionTexture, b.reflectionSampler, at).rgb,
		color.a);
}

export function cubeMapped(
	b: UnlitBindings,
	key: LitKey,
	color: Vec4f,
	n: Vec3f,
	position: Vec3f,
): Vec4f {
	const at = cubeDirection(key, n, position, b.frameParams.cameraPosition.xyz);
	return vec4f(color.rgb * textureSample(b.reflectionTexture, b.reflectionSampler, at).rgb,
		color.a);
}

function cubeDirection(key: LitKey, n: Vec3f, position: Vec3f, eye: Vec3f): Vec3f {
	if (key.cubeReflection) {
		return reflect(-normalize(eye - position), n);
	}
	return n;
}

// PENDING3D: material-saturation-only
export function litFs(input: LitFragmentInput, b: LitBindings, key: LitKey): LitOutput {
	const params = materialOf(b, key);
	const n = facingNormal(normalize(input.worldNormal), params.z, input.frontFacing);
	const surfaceNormal = n;
	let surfaceColor = tintedSurface(b, key, input.baseColor);
	if (key.cubeMap) {
		surfaceColor = cubeMapped(b, key, surfaceColor, n, input.worldPosition);
	}
	if (key.colorTransform) {
		surfaceColor = colorTransformed(surfaceColor, colorMatrixOf(b, key), colorAddOf(b, key));
	}
	const shaped = surfaceOf(n, input.worldPosition, surfaceColor, b, key);
	let shaded = vec4f(0.0);
	if (key.pbr) {
		const pbrValues = pbrOf(b, key).xyz;
		shaded = pbrShade(shaped, surfaceNormal, input.fragCoord.xy, b, key, pbrValues,
			specularOf(b, key));
	} else {
		shaded = litShade(shaped, surfaceNormal, input.fragCoord.xy, b, key);
	}
	if (key.cutout) {
		if (shaded.a < params.w) {
			discard();
		}
	}
	const rgb = fogged(shaded.rgb, input.worldPosition, params.z, b, key);
	return {
		color: vec4f(toneMapped(rgb, b.frameParams.frame), writtenAlpha(params.z, shaded.a)),
		normal: vec4f(shaped.normal * 0.5 + 0.5, 1.0),
	};
}

export function shadowLitFs(input: LitFragmentInput, b: LitBindings, key: LitKey): void {
	if (key.cutout) {
		if (input.baseColor.a * materialColorOf(b, key).a < materialOf(b, key).w) {
			discard();
		}
	}
}

// PENDING3D: material-saturation-only
export function litTexturedFs(
	input: LitTexturedFragmentInput,
	b: LitBindings,
	key: LitKey,
): LitOutput {
	const params = materialOf(b, key);
	let moved = input.surfaceUv;
	if (key.uvTransform || key.pbr) {
		const time = b.frameParams.frame.x;
		moved = movedUv(input.surfaceUv, uvMatrixOf(b, key), uvMotionOf(b, key), time);
	}
	const surfaceUv: SurfaceUv = { uv: moved };
	let uv = hook(surfaceUv).uv;
	if (key.normalMap && key.parallax) {
		const view = normalize(b.frameParams.cameraPosition.xyz - input.worldPosition);
		uv = parallaxUv(b, uv, view, normalize(input.worldNormal), input.worldTangent,
			materialOf(b, key).x, parallaxStepsOf(b, key));
	}
	const sampleUv: SampleUv = { baseUv: uv, nextUv: uv, blend: 0.0 };
	const sampled = hook(sampleUv);
	let texel = textureSample(b.baseTexture, b.baseSampler, sampled.baseUv);
	if (key.lodBias) {
		texel = textureSampleBias(b.baseTexture, b.baseSampler, sampled.baseUv,
			b.lodBiasMaterialParams.lodBias.x);
	}
	if (sampled.blend > 0.0) {
		texel = mix(texel, textureSample(b.baseTexture, b.baseSampler, sampled.nextUv),
			sampled.blend);
	}
	if (key.backTexture) {
		const backAt = backUv(input.surfaceUv, backUvMatrixOf(b, key), backUvOffsetOf(b, key));
		const backTexel = textureSample(b.backTexture, b.baseSampler, backAt);
		texel = input.frontFacing ? texel : backTexel;
	}
	const surfaceTexel: SurfaceTexel = { texel: texel, surfaceUv: input.surfaceUv, noise: 0.0 };
	const surface = hook(surfaceTexel);
	texel = surface.texel;
	const noise = surface.noise;
	if (key.premultiplied) {
		texel = straightTexel(texel);
	}
	const surfaceNormal = facingNormal(normalize(input.worldNormal), params.z, input.frontFacing);
	let n = surfaceNormal;
	if (key.normalMap) {
		let normalTexel = textureSample(b.normalTexture, b.baseSampler, uv).rgb;
		if (key.lodBias) {
			normalTexel = textureSampleBias(b.normalTexture, b.baseSampler, uv,
				b.lodBiasMaterialParams.lodBias.x).rgb;
		}
		const face = faceOf(params.z, input.frontFacing);
		n = mappedNormal(normalize(input.worldNormal), input.worldTangent, face, normalTexel);
	}
	let surfaceColor = tintedSurface(
		b, key, vec4f(input.baseColor.rgb * texel.rgb, input.baseColor.a * texel.a),
	);
	if (key.cubeMap) {
		surfaceColor = cubeMapped(b, key, surfaceColor, n, input.worldPosition);
	}
	if (key.colorTransform) {
		surfaceColor = colorTransformed(surfaceColor, colorMatrixOf(b, key), colorAddOf(b, key));
	}
	const shaped = surfaceOf(n, input.worldPosition, surfaceColor, b, key);
	let shaded = vec4f(0.0);
	if (key.pbr) {
		let pbrValues = pbrOf(b, key).xyz;
		if (key.pbrMaps) {
			let occlusionUv = uv;
			if (key.occlusionUvB) {
				occlusionUv = movedUv(input.surfaceUvB, uvMatrixOf(b, key), uvMotionOf(b, key),
					b.frameParams.frame.x);
			}
			pbrValues = pbrMapped(b, key, uv, occlusionUv);
		}
		let specular = specularOf(b, key);
		if (key.specularTexture) {
			specular = vec4f(specular.rgb * textureSample(b.specularTexture, b.reflectionSampler, uv).rgb,
				specular.w);
		}
		shaded = pbrShade(shaped, surfaceNormal, input.fragCoord.xy, b, key, pbrValues,
			specular);
	} else {
		shaded = litShade(shaped, surfaceNormal, input.fragCoord.xy, b, key);
	}
	const litShaded: LitShaded = { color: shaded, uv: uv, noise: noise };
	const lit = hook(litShaded);
	shaded = lit.color;
	if (key.cutout) {
		if (shaded.a < params.w) {
			discard();
		}
	}
	const litFaded: LitFaded = { color: shaded, worldPosition: input.worldPosition };
	const faded = hook(litFaded);
	shaded = faded.color;
	const rgb = fogged(shaded.rgb, input.worldPosition, params.z, b, key);
	let color = vec4f(toneMapped(rgb, b.frameParams.frame), writtenAlpha(params.z, shaded.a));
	if (key.premultiplied) {
		color = vec4f(color.rgb * color.a, color.a);
	}
	return { color: color, normal: vec4f(shaped.normal * 0.5 + 0.5, 1.0) };
}

export function shadowLitTexturedFs(
	input: LitTexturedFragmentInput,
	b: LitBindings,
	key: LitKey,
): void {
	let texel = vec4f(1.0);
	if (key.cutout) {
		let uv = input.surfaceUv;
		if (key.uvTransform || key.pbr) {
			uv = movedUv(input.surfaceUv, uvMatrixOf(b, key), uvMotionOf(b, key), b.frameParams.frame.x);
			if (key.uvTransform) {
				uv = sinusUv(uv, b.movingMaterialParams.sinusDeform, b.frameParams.frame.x);
			}
		}
		texel = textureSample(b.baseTexture, b.baseSampler, uv);
	}
	const surfaceTexel: SurfaceTexel = { texel: texel, surfaceUv: input.surfaceUv, noise: 0.0 };
	const surface = hook(surfaceTexel);
	if (key.cutout) {
		const tint = materialColorOf(b, key);
		if (input.baseColor.a * tint.a * surface.texel.a < materialOf(b, key).w) {
			discard();
		}
	}
}

export function materialOf(b: UnlitBindings, key: LitKey): Vec4f {
	if (key.lodBias) {
		return b.lodBiasUnlitMaterialParams.material;
	} else {
		if (key.uvTransform || key.backTexture || key.dissolve) {
			return b.movingUnlitMaterialParams.material;
		} else {
			if (key.colorTransform) {
				return b.colorTransformUnlitMaterialParams.material;
			} else {
				return b.unlitMaterialParams.material;
			}
		}
	}
}

export function materialColorOf(b: UnlitBindings, key: LitKey): Vec4f {
	if (key.lodBias) {
		return b.lodBiasUnlitMaterialParams.materialColor;
	} else {
		if (key.uvTransform || key.backTexture || key.dissolve) {
			return b.movingUnlitMaterialParams.materialColor;
		} else {
			if (key.colorTransform) {
				return b.colorTransformUnlitMaterialParams.materialColor;
			} else {
				return b.unlitMaterialParams.materialColor;
			}
		}
	}
}

// The unlit surface: the vertex colour times the material colour times the texel, in linear light.
export function unlitShade(texel: Vec4f, baseColor: Vec4f, materialColor: Vec4f, shadow: float32): Vec4f {
	let surface = srgbToLinear(baseColor.rgb) * srgbToLinear(materialColor.rgb);
	surface = surface * srgbToLinear(texel.rgb) * shadow;
	return vec4f(linearToSrgb(surface), baseColor.a * materialColor.a * texel.a);
}

// Read for the normal target, a shadow and a cube map.
function unlitNormal(input: UnlitTexturedFragmentInput, params: Vec4f): Vec3f {
	return facingNormal(normalize(input.worldNormal), params.z, input.frontFacing);
}

export function unlitTexturedFs(
	input: UnlitTexturedFragmentInput,
	b: UnlitBindings,
	key: LitKey,
): LitOutput {
	const params = materialOf(b, key);
	let uv = input.surfaceUv;
	if (key.uvTransform) {
		const matrix = b.movingUnlitMaterialParams.uvMatrix;
		const motion = b.movingUnlitMaterialParams.uvMotion;
		uv = movedUv(input.surfaceUv, matrix, motion, b.frameParams.frame.x);
		uv = sinusUv(uv, b.movingUnlitMaterialParams.sinusDeform, b.frameParams.frame.x);
	}
	let baseUv = uv;
	let nextUv = uv;
	let blend: float32 = 0.0;
	if (key.uvTransform) {
		const grid = b.movingUnlitMaterialParams.flipbookGrid;
		const play = b.movingUnlitMaterialParams.flipbookPlay;
		if (grid.z > 0.0) {
			const time = b.frameParams.frame.x;
			const frames = flipbookUvs(uv, grid, play, time);
			baseUv = frames.xy;
			nextUv = frames.zw;
			blend = flipbookBlend(grid, play, time);
		}
	}
	let texel = textureSample(b.baseTexture, b.baseSampler, baseUv);
	if (key.lodBias) {
		texel = textureSampleBias(b.baseTexture, b.baseSampler, baseUv,
			b.lodBiasUnlitMaterialParams.lodBias.x);
	}
	if (blend > 0.0) {
		texel = mix(texel, textureSample(b.baseTexture, b.baseSampler, nextUv), blend);
	}
	if (key.backTexture) {
		const backMatrix = b.movingUnlitMaterialParams.backUvMatrix;
		const backOffset = b.movingUnlitMaterialParams.backUvOffset;
		const backAt = backUv(input.surfaceUv, backMatrix, backOffset);
		const backTexel = textureSample(b.backTexture, b.baseSampler, backAt);
		texel = input.frontFacing ? texel : backTexel;
	}
	const surfaceTexel: SurfaceTexel = { texel: texel, surfaceUv: input.surfaceUv, noise: 0.0 };
	texel = hook(surfaceTexel).texel;
	if (key.uvTransform) {
		if (colorKeyed(texel, b.movingUnlitMaterialParams.colorKey)) {
			discard();
		}
	}
	let noise: float32 = 0.0;
	if (key.dissolve) {
		noise = textureSample(b.dissolveTexture, b.dissolveSampler, input.surfaceUv).x;
		if (noise < b.movingUnlitMaterialParams.dissolve.x) {
			discard();
		}
	}
	if (key.premultiplied) {
		texel = straightTexel(texel);
	}
	if (key.cubeMap) {
		texel = cubeMapped(b, key, texel, unlitNormal(input, params), input.worldPosition);
	}
	let shadow: float32 = 1.0;
	if (key.shadowed) {
		shadow = dirShadowAt(input.worldPosition, unlitNormal(input, params), b, key);
	}
	let shaded = unlitShade(texel, input.baseColor, materialColorOf(b, key), shadow);
	if (key.colorTransform) {
		shaded = colorTransformed(shaded, b.colorTransformUnlitMaterialParams.colorMatrix,
			b.colorTransformUnlitMaterialParams.colorAdd);
	}
	if (key.dissolve) {
		const edge = b.movingUnlitMaterialParams.dissolveEdge;
		shaded = dissolveEdgeOver(shaded, noise, b.movingUnlitMaterialParams.dissolve, edge);
	}
	if (key.cutout) {
		if (shaded.a < params.w) {
			discard();
		}
	}
	if (key.uvTransform) {
		const eye = b.frameParams.cameraPosition.xyz;
		const range = b.movingUnlitMaterialParams.distanceFade;
		const fade = distanceFade(length(input.worldPosition - eye), range);
		shaded = vec4f(shaded.rgb, shaded.a * fade);
	}
	const rgb = fogged(shaded.rgb, input.worldPosition, params.z, b, key);
	let color = vec4f(toneMapped(rgb, b.frameParams.frame), writtenAlpha(params.z, shaded.a));
	if (key.premultiplied) {
		color = vec4f(color.rgb * color.a, color.a);
	}
	return {
		color: color,
		normal: vec4f(unlitNormal(input, params) * 0.5 + 0.5, 1.0),
	};
}

export function shadowUnlitTexturedFs(
	input: UnlitTexturedFragmentInput,
	b: UnlitBindings,
	key: LitKey,
): void {
	if (key.dissolve) {
		const noise = textureSample(b.dissolveTexture, b.dissolveSampler, input.surfaceUv).x;
		if (noise < b.movingUnlitMaterialParams.dissolve.x) {
			discard();
		}
	}
	let texel = vec4f(1.0);
	if (key.cutout) {
		let uv = input.surfaceUv;
		if (key.uvTransform) {
			const matrix = b.movingUnlitMaterialParams.uvMatrix;
			const motion = b.movingUnlitMaterialParams.uvMotion;
			uv = movedUv(input.surfaceUv, matrix, motion, b.frameParams.frame.x);
			uv = sinusUv(uv, b.movingUnlitMaterialParams.sinusDeform, b.frameParams.frame.x);
		}
		texel = textureSample(b.baseTexture, b.baseSampler, uv);
	}
	const surfaceTexel: SurfaceTexel = { texel: texel, surfaceUv: input.surfaceUv, noise: 0.0 };
	const surface = hook(surfaceTexel);
	if (key.cutout) {
		const tint = materialColorOf(b, key);
		if (input.baseColor.a * tint.a * surface.texel.a < materialOf(b, key).w) {
			discard();
		}
	}
}

// Heaps' DecalOverlay (h3d/shader/pbr/VolumeDecal.hx:86-106): the scene depth under a fragment
// back through the camera into the decal's own box, which spans -0.5..0.5 on each axis.
// `screenToLocal` is Heaps' `matrix`, the box's inverse world after the inverse viewProj.
export function decalLocalAt(screen: Vec2f, depth: float32, screenToLocal: Mat4x4f): Vec3f {
	const local = screenToLocal * vec4f(screen.x, screen.y, depth, 1.0);
	return local.xyz / local.w;
}

export function outsideDecal(local: Vec3f): boolean {
	return abs(local.x) > 0.5 || abs(local.y) > 0.5 || abs(local.z) > 0.5;
}

export function decalFade(z: float32, start: float32, end: float32, power: float32): float32 {
	return 1.0 - clamp(pow(max(0.0, abs(z * 2.0) - start) / (end - start), power), 0.0, 1.0);
}

// BaseDecal.getWorldNormal (VolumeDecal.hx:52-58): the surface under the pixel from the world
// points rebuilt at it and one pixel along each screen axis, turned to face `eye`, as Heaps'
// screen axes turn it.
export function decalSurfaceNormal(at: Vec3f, alongX: Vec3f, alongY: Vec3f, eye: Vec3f): Vec3f {
	const n = normalize(cross(alongY - at, alongX - at));
	return dot(n, eye - at) < 0.0 ? n * -1.0 : n;
}

// BaseDecal.normalFade (VolumeDecal.hx:39-44): 1 where the surface faces along the box's z, 0.5
// across it, 0 against it, mapped from normalFadeStart..normalFadeEnd onto 0..1.
export function decalNormalFade(boxZ: Vec3f, normal: Vec3f, start: float32, end: float32): float32 {
	const angle = 1.0 - abs(acos(clamp(dot(boxZ, normal), -1.0, 1.0))) / 3.14159265358979;
	return clamp((angle - start) / (end - start), 0.0, 1.0);
}

// DecalOverlay.fragment (VolumeDecal.hx:108-123): the tint times the texel, squared under
// GAMMA_CORRECT, lifted by the emissive; AUTO_ALPHA takes the alpha from the brightest channel.
export function decalOverlayColor(
	tint: Vec4f,
	texel: Vec4f,
	emissive: float32,
	gammaCorrect: boolean,
	autoAlpha: boolean,
	fade: float32,
): Vec4f {
	let rgb = tint.rgb * texel.rgb;
	if (gammaCorrect) {
		rgb = rgb * rgb;
	}
	rgb = rgb + rgb * emissive;
	const alpha: float32 = autoAlpha ? clamp(max(max(rgb.r, rgb.g), rgb.b), 0.0, 1.0) : texel.a;
	return vec4f(rgb, alpha * fade);
}

// A decal draws its box (a Lit-layout mesh) and reads the scene through it: the box's matrix
// back from the screen is made per vertex, the same at every vertex of the box.
export struct DecalVaryings {
	screenToLocal0: Vec4f;
	screenToLocal1: Vec4f;
	screenToLocal2: Vec4f;
	screenToLocal3: Vec4f;
	boxWorld0: Vec4f;
	boxWorld1: Vec4f;
	boxWorld2: Vec4f;
	boxWorld3: Vec4f;
	baseColor: Vec4f;
	screen: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct DecalFragmentInput {
	screenToLocal0: Vec4f;
	screenToLocal1: Vec4f;
	screenToLocal2: Vec4f;
	screenToLocal3: Vec4f;
	boxWorld0: Vec4f;
	boxWorld1: Vec4f;
	boxWorld2: Vec4f;
	boxWorld3: Vec4f;
	baseColor: Vec4f;
	screen: Vec4f;
	@builtin(position) fragCoord: Vec4f;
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

export function decalVs(input: LitAttributes, b: VertexBindings): DecalVaryings {
	const world = instanceWorld(input.instanceRow0, input.instanceRow1, input.instanceRow2);
	const clip = b.vertexParams.viewProj * world * vec4f(input.position, 1.0);
	const toLocal = inverse(world) * inverse(b.vertexParams.viewProj);
	return {
		screenToLocal0: toLocal.columns[0],
		screenToLocal1: toLocal.columns[1],
		screenToLocal2: toLocal.columns[2],
		screenToLocal3: toLocal.columns[3],
		boxWorld0: world.columns[0],
		boxWorld1: world.columns[1],
		boxWorld2: world.columns[2],
		boxWorld3: world.columns[3],
		baseColor: input.color * input.instanceColor,
		screen: clip,
		clip: clip,
	};
}

function decalLocalAtPixel(b: DecalBindings, pixel: Vec2i, ndc: Vec2f, toLocal: Mat4x4f): Vec3f {
	return decalLocalAt(ndc, textureLoad(b.sceneDepth, pixel, 0).x, toLocal);
}

// The fragment's NDC moves by dpdx and dpdy per pixel on every backend, whichever way its rows
// run, so the neighbours' NDC needs no pixel size.
export function decalFs(input: DecalFragmentInput, b: DecalBindings): Vec4f {
	const ndc = input.screen.xy / input.screen.w;
	const ndcDx = dpdx(ndc);
	const ndcDy = dpdy(ndc);
	const pixel = vec2i(input.fragCoord.xy);
	const toLocal = mat4x4f(
		input.screenToLocal0, input.screenToLocal1, input.screenToLocal2, input.screenToLocal3,
	);
	const local = decalLocalAtPixel(b, pixel, ndc, toLocal);
	if (outsideDecal(local)) {
		discard();
	}
	const fade = b.decalParams.decalFade;
	const mode = b.decalParams.decalMode;
	let faded = decalFade(local.z, fade.x, fade.y, fade.z);
	const normalFade = b.decalParams.decalNormalFade;
	if (normalFade.z == 1.0) {
		const world = mat4x4f(input.boxWorld0, input.boxWorld1, input.boxWorld2, input.boxWorld3);
		const last = textureDimensions(b.sceneDepth, 0) - vec2i(1, 1);
		const right = clamp(pixel + vec2i(1, 0), vec2i(0, 0), last);
		const below = clamp(pixel + vec2i(0, 1), vec2i(0, 0), last);
		const alongX = decalLocalAtPixel(b, right, ndc + ndcDx, toLocal);
		const alongY = decalLocalAtPixel(b, below, ndc + ndcDy, toLocal);
		const normal = decalSurfaceNormal(
			(world * vec4f(local, 1.0)).xyz, (world * vec4f(alongX, 1.0)).xyz,
			(world * vec4f(alongY, 1.0)).xyz, b.frameParams.cameraPosition.xyz,
		);
		faded = faded * decalNormalFade(
			normalize(world.columns[2].xyz), normal, normalFade.x, normalFade.y,
		);
	}
	const uv = mode.x == 1.0 ? local.xy + vec2f(0.5, 0.5) : local.xy;
	const texel = textureSample(b.decalTexture, b.decalSampler, uv);
	const tint = b.decalParams.decalColor * input.baseColor;
	const shaded = decalOverlayColor(tint, texel, fade.w, mode.y == 1.0, mode.z == 1.0, faded);
	if (mode.w != 1.0) {
		return shaded;
	}
	const at = input.boxWorld0 * local.x + input.boxWorld1 * local.y + input.boxWorld2 * local.z + input.boxWorld3;
	return vec4f(toneMapped(fogged(shaded.rgb, at.xyz, b), b.frameParams.frame), shaded.a);
}
