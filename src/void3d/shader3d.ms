// void3d's programs written as MetaScript shader functions. tools/irPrograms.ms prints them
// into programModules.ms for scripts/regen-shaders.sh; the native gate runs them on the CPU.

export { VertexParams, LightParams, FrameParams, ShadowParams } from "./shader3d/sceneBlocks";
export {
	MaterialParams,
	MovingMaterialParams,
	PbrMaterialParams,
	PbrEmissiveMaterialParams,
	LodBiasMaterialParams,
	ForwardSpecularMaterialParams,
	ColorTransformMaterialParams,
	PbrColorTransformMaterialParams,
	EmissiveMaterialParams,
	MovingEmissiveMaterialParams,
	UnlitMaterialParams,
	MovingUnlitMaterialParams,
} from "./shader3d/materialBlocks";
export {
	SkinParams,
	KeptRow,
	JointRow,
	MorphDescriptor,
	MorphWeight,
	MorphOffset,
	VertexBindings,
	LitBindings,
	UnlitBindings,
	LitKey,
	LitOutput,
	OutlineParams,
	DecalParams,
	DecalBindings,
} from "./shader3d/bindings";
export {
	SurfaceUv,
	VertexUv,
	SampleUv,
	SurfaceTexel,
	LitShaded,
	LitFaded,
	VertexWorld,
	SurfaceIncoming,
	LightIncoming,
	PbrLightIncoming,
	AmbientIncoming,
} from "./shader3d/phases";
export { CopyInput, CopyBindings, copyFs } from "./shader3d/copy";
export {
	LitAttributes,
	LitResidentAttributes,
	TexturedAttributes,
	skinWorld,
	MorphedVertex,
	morphVertex,
	instanceWorld,
	skinNormal,
	placedIn,
	handednessOf,
} from "./shader3d/vertex";
export {
	srgbToLinear,
	linearToSrgb,
	toneCurved,
	toneMapped,
	saturated,
	straightTexel,
	colorTransformed,
} from "./shader3d/colour";
export { facingNormal, faceOf, writtenAlpha, unfogged } from "./shader3d/materialFlags";
export {
	materialOf,
	materialColorOf,
	colorMatrixOf,
	colorAddOf,
	tintedSurface,
	emissiveOf,
	pbrOf,
	specularOf,
	parallaxStepsOf,
	uvMatrixOf,
	uvMotionOf,
	backUvMatrixOf,
	backUvOffsetOf,
	dissolveOf,
	flipbookGridOf,
	flipbookPlayOf,
	distanceFadeOf,
	sinusDeformOf,
	colorKeyOf,
	dissolveEdgeOf,
} from "./shader3d/materialReaders";
export {
	movedUv,
	sinusUv,
	flipbookUvs,
	flipbookCells,
	flipbookBlend,
	backUv,
} from "./shader3d/surfaceUv";
export { mappedNormal, unpackedNormal, parallaxLayers, parallaxUv } from "./shader3d/normalMap";
export { cubeMapped } from "./shader3d/cubeMap";
export { distanceFade, colorKeyed, dissolveEdgeOver, emittedOver } from "./shader3d/effects";
export {
	FlipbookFrames,
	EmissiveBindings,
	EmissiveKey,
	DissolveBindings,
	DissolveKey,
	UvTransformBindings,
	UvTransformKey,
	emissive,
	dissolveDiscard,
	dissolveEdge,
	uvSinus,
	flipbookFrames,
	uvFlipbook,
	uvColorKey,
	uvDistanceFade,
} from "./shader3d/segments";
export { dirShadowAt, cascadeShadowAt, cascadePcf5At } from "./shader3d/sunShadow";
export {
	spotShadowAt,
	cubeFaceOf,
	cubeFaceUv,
	cubeShadowAt,
	casterOf,
	recordShadowAt,
} from "./shader3d/recordShadow";
export { fogOver, fogGlowOf, fogged } from "./shader3d/fog";
export {
	pointLightAt,
	lightWindow,
	spotSample,
	cookieSpotSample,
	rectangleAxisCone,
	rectanglePoint,
	rectangleSample,
	capsuleSample,
	rectangleSpecularDir,
	capsuleSpecularDir,
	shapedSample,
	shapedSpecularDir,
	lightAt,
} from "./shader3d/lightShapes";
export {
	forwardSpecularAt,
	cookieAt,
	recordCookieAt,
	recordSpecularAt,
	litClusterOf,
	litLightOf,
	litTexelOf,
	litShapeOf,
} from "./shader3d/lightRecords";
export {
	occlusionAt,
	surfaceOf,
	recordDiffuse,
	fillLight,
	sunDiffuse,
	ambientLight,
	litShade,
} from "./shader3d/lighting";
export { dielectricF0, pbrDirect, pbrDirectSpecular } from "./shader3d/pbrDirect";
export {
	splitSum,
	pbrIndirectLight,
	pbrAmbient,
	pbrEnvironmentLight,
} from "./shader3d/pbrIndirect";
export { pbrMapped, pbrShade } from "./shader3d/pbrShade";
export {
	LitVaryings,
	LitFragmentInput,
	litVs,
	litResidentVs,
	litFs,
	shadowLitFs,
} from "./shader3d/lit";
export {
	LitTexturedVaryings,
	LitTexturedFragmentInput,
	litTexturedVs,
	litTexturedFs,
	shadowLitTexturedFs,
} from "./shader3d/litTextured";
export {
	UnlitTexturedVaryings,
	UnlitTexturedFragmentInput,
	unlitTexturedVs,
	unlitShade,
	unlitTexturedFs,
	shadowUnlitTexturedFs,
} from "./shader3d/unlitTextured";
export {
	PARTICLE_CORNERS,
	ParticleAttributes,
	ParticleVaryings,
	ParticleFragmentInput,
	ParticleBindings,
	ParticleKey,
	particleVs,
	particleFs,
} from "./shader3d/particle";
export {
	ParticleVisualAttributes,
	ParticleVisualVaryings,
	ParticleVisualPixelArtVaryings,
	particleVisualPixelArtVs,
	particleVisualVs,
} from "./shader3d/particleVisual";
export {
	BillboardAttributes,
	BillboardFragmentInput,
	BillboardParams,
	BillboardBindings,
	BillboardKey,
	billboardPoint,
	billboardVs,
	billboardFs,
	billboardClusterOf,
	billboardLightOf,
	billboardTexelOf,
} from "./shader3d/billboard";
export {
	SoftParticleVaryings,
	softParticleVs,
	SoftParticleFragmentInput,
	softDepthLine,
	softParticleFade,
	softParticleFs,
} from "./shader3d/softParticle";
export {
	lineScreenDirection,
	lineViewDepth,
	lineClipOffset,
	LineParams,
	LineVertexBindings,
	LineBindings,
	LineVaryings,
	LineFragmentInput,
	lineVs,
	lineFs,
} from "./shader3d/line";
export {
	OutlineBindings,
	OutlineVaryings,
	OutlineFragmentInput,
	outlinePosition,
	outlineDepth,
	outlineVs,
	outlineFs,
} from "./shader3d/outline";
export {
	decalLocalAt,
	outsideDecal,
	decalFade,
	decalSurfaceNormal,
	decalNormalFade,
	decalOverlayColor,
	DecalVaryings,
	DecalFragmentInput,
	decalVs,
	decalFs,
} from "./shader3d/decal";
