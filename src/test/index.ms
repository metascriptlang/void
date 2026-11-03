import "../host/gpu";
import "../host/window";
import "./transformCheck";
import "./tileCheck";
import "./graphicsCheck";
import "./sceneExclusionCheck";
import "./nodeCheck";
import "./tileGroupCheck";
import "./sceneCheck";
import "./effectCheck";
import "./filterPlanCheck";
import "./faceCheck";
import "./glyphAtlasCheck";
import "./glyphPageReleaseCheck";
import "./glyphPortCheck";
import "./outlineKeyCheck";
import "./textLayoutCheck";
import "./nerdFontCheck";
import "./labelTextCheck";
import "./glyphRetryCheck";
import "./textMetricsCheck";
import "./textGammaCheck";
import "./fontCheck";
when (macos) {
	import "./platformFaceCheck";
}
import "./syntheticFaceCheck";
when (voidSprites) {
	import "./spriteOracleCheck";
	import "./spritePortCheck";
} else {
	import "./spriteOffCheck";
}
import "./fontOracleCheck";
import "./sfntBoundsCheck";
import "./sfntCmapCheck";
import "./sfntPortCheck";
import "./trueTypePortCheck";
import "./pngPortCheck";
import "./colourFacePortCheck";
import "./svgMaskPortCheck";
import "./kbFontPortCheck";
// Parked: arm64 cannot assemble the module init msc emits for kb/unicodeTables.ms
// (~/metascript/.inbox/compiler/2026-10-28-a-large-const-array-literal-fails-to-assemble-on-arm64.md).
when (!arm64) {
	import "./kbUnicodePortCheck";
	import "./kbBreakPortCheck";
	import "./kbLookupPortCheck";
	import "./kbConfigPortCheck";
	import "./kbEnginePortCheck";
	import "./kbShapePortCheck";
	import "./kbShapeTablesCheck";
}
import "./ucdOracleCheck";
import "./h2dOracleCheck";
import "./math3dCheck";
import "./skinPaletteCheck";
import "./skinPoseCheck";
import "./skinMeshCheck";
import "./skinTangentCheck";
import "./skinGeometryCheck";
import "./skinSceneCheck";
import "./skinRangeCheck";
import "./skinPartitionCheck";
import "./gltfAnimationCheck";
import "./skinInfluencesCheck";
import "./pipelineCheck";
import "./pipelineLookupCheck";
import "./stencilStateCheck";
import "./pipelinePrewarmCheck";
import "./instanceLayoutCheck";
import "./instanceAttributeCheck";
import "./instanceStreamCheck";
import "./coverageOracleCheck";
import "./gradientCheck";
import "./imageStyleCheck";
import "./uiPipelineCheck";
import "./snapCheck";
import "./rendererCheck";
import "./rendererAdoptCheck";
import "./programKeyCheck";
import "./drawSurfaceCheck";
import "./bloomCheck";
import "./doorResidentCheck";
import "./doorComputeCheck";
import "./doorStencilCheck";
import "./gpuTimerRingCheck";
import "./bloomKernelCheck";
import "./dirShadowCheck";
import "./cascadesCheck";
import "./cascadeShadowCheck";
import "./clusterAssignCheck";
import "./clusterTexturesCheck";
import "./clusterLookupCheck";
import "./clusterFrameCheck";
import "./cameraCheck";
import "./frustumCheck";
import "./gpuCullCheck";
import "./gpuWorkCheck";
import "./cameraHeapsCheck";
import "./textureGenCheck";
import "./debugShapesCheck";
import "./dirShadowRangeCheck";
import "./animationEventsCheck";
import "./colliderHeapsCheck";
import "./sceneHeapsCheck";
import "./meshDataHeapsCheck";
import "./math3dHeapsCheck";
import "./campfireImageCheck";
import "./pickLodCheck";
import "./crossfadeBindingCheck";
import "./typedBlocksCheck";
import "./sceneInstancesCheck";
import "./sceneMeshRangeCheck";
import "./sceneLightSetterCheck";
import "./skyCheck";
import "./screenCopyCheck";
import "./billboardStreamCheck";
import "./planeProjectionCheck";
import "./rayPlaneCheck";
import "./boundsCheck";
import "./orientedBoundsCheck";
import "./frustumOrientedBoundsCheck";
import "./segmentCheck";
import "./capsuleCheck";
import "./cylinderCheck";
import "./polygonColliderCheck";
import "./heightMapCheck";
import "./transformColliderCheck";
import "./objectColliderCheck";
import "./optimizedColliderCheck";
import "./boundsSphereBuildCheck";
import "./sphereQueryCheck";
import "./spherePointCheck";
import "./sphereRayCheck";
import "./meshDataCheck";
import "./meshTranslationCheck";
import "./meshUvScaleCheck";
import "./meshScaleCheck";
import "./meshNormalsCheck";
import "./sphereTangentsCheck";
import "./meshLodCheck";
import "./meshLodDrawCheck";
import "./meshLodSceneCheck";
import "./drawCheck";
import "./gltfCheck";
import "./gltfIndexCheck";
import "./gltfDiagnosticCheck";
import "./gltfSkinCheck";
import "./gltfMaterialCheck";
import "./gltfEmbeddedImageCheck";
import "./gltfCurveCheck";
import "./gltfPoseCheck";
import "./unicodeTablesPortCheck";
import "./floatBitsPortCheck";
import "./mat4PortCheck";
import "./mikkTangentsPortCheck";
import "./viewsPortCheck";
import "./appEventPortCheck";
import "./appWindowPortCheck";
import "./gltfComposeSceneCheck";
import "./gltfAccessorCheck";
import "./gltfColourCheck";
import "./gltfColourImportCheck";
import "./slotsCheck";
import "./poolCheck";
import "./vulkanMemoryCheck";
import "./vulkanResourcesCheck";
when (windows || linux || android) {
	import "./vulkanPassCheck";
}
import "./featureBitCheck";
import "./featureCheck";
import "./webgpuValidateCheck";
import "./webgpuDrawReadinessCheck";
import "./uniformPoolCheck";
import "./uniformPoolGrowCheck";
import "./lifetimeCheck";
import "./storeCheck";
import "./closeCheck";
import "./textureCheck";
import "./textureMipCheck";
import "./textureMipUploadCheck";
import "./pbrResponseCheck";
import "./pbrLitCheck";
import "./pbrMapsCheck";
import "./pbrEnvironmentCheck";
import "./environmentShaderCheck";
import "./gltfPbrMaterialCheck";
import "./gltfPbrSceneCheck";
import "./lightShapeShaderCheck";
import "./lightShapeSceneCheck";
import "./spotShadowCheck";
import "./spotCookieCheck";
import "./decalCheck";
import "./saoCheck";
import "./blurCheck";
import "./cubeShadowCheck";
import "./morphSkinSceneCheck";
import "./lightShapeCheck";
import "./morphGeometryCheck";
import "./morphSceneCheck";
import "./gltfMorphImportCheck";
import "./colorMatrixPassCheck";
import "./imageDecodeCheck";
import "./imagePortCheck";
import "./coveragePortCheck";
import "./frameClockPortCheck";
import "./animationSheetCheck";
import "./scene3dCheck";
import "./lightColorCheck";
import "./sceneMeshesCheck";
import "./sceneMaterialsCheck";
import "./sceneContainsCheck";
import "./animationCheck";
import "./motionCheck";
import "./motionConformanceCheck";
import "./animationComposeCheck";
import "./animationTransitionCheck";
import "./animationSmoothTargetCheck";
import "./animationBlendSpaceCheck";
import "./pickCheck";
import "./layersCheck";
import "./renderOrderCheck";
import "./passListSortCheck";
import "./particleFadeCheck";
import "./trailCheck";
import "./graphics3dCheck";
import "./graphicsLineCheck";
import "./worldGraphicsMiterCheck";
import "./particleShaderCheck";
import "./particleCurveCheck";
import "./particleSystemCheck";
import "./particleEffectCheck";
import "./particles2dCheck";
import "./particleWriterCheck";
import "./particleTrailCheck";
import "./particleUnityCheck";
import "./particleModeCheck";
import "./particleMeshCheck";
import "./particleFromHeapsCheck";
import "./particleUnityPrefabCheck";
import "./layoutCheck";
import "./billboardCheck";
import "./shaderCheck";
import "./shaderInterfaceCheck";
import "./shaderEmitCheck";
import "./shaderStdCheck";
import "./shader2dCheck";
import "./shaderCalleeCheck";
import "./shaderStatementCheck";
import "./shaderProgramCheck";
import "./shaderModuleCheck";
import "./void3dModuleCheck";
import "./shaderComputeCheck";
import "./shaderComputeProgramCheck";
import "./shaderComputeOpsCheck";
import "./shaderSampleCheck";
import "./shaderDepthCheck";
import "./shaderDepthLevelCheck";
import "./shaderSampleOffsetCheck";
import "./shaderMultisampledCheck";
import "./shaderStorageFormatCheck";
import "./shaderSampledIntegerCheck";
import "./shaderTexture1dCheck";
import "./shaderStorageWriteCheck";
import "./shaderArrayLengthCheck";
import "./shaderWorkgroupLoadCheck";
import "./shaderTextureBarrierCheck";
import "./shaderPrimitiveIndexCheck";
import "./shaderFragDepthCheck";
import "./shaderTexelCheck";
import "./shaderBitsCheck";
import "./shaderBoolVectorCheck";
import "./shaderMathCheck";
import "./shaderModfCheck";
import "./shaderMatrixShapeCheck";
import "./shaderInterpolateCheck";
import "./shaderIrCheck";
import "./shaderPrintCheck";
import "./shaderSpecializeCheck";
import "./shaderLayoutCheck";
import "./shaderReflectCheck";
import "./shaderUniformLayoutCheck";
import "./shaderUniformWriterCheck";
import "./shaderHlslCheck";
import "./shaderBytecodeCheck";
import "./shaderBytecodeDeviceCheck";
import "./shaderMacroPrintCheck";
import "./shaderWgslCheck";
import "./shaderIrProgramCheck";
import "./shaderGlslCheck";
import "./shaderMslCheck";
import "./shaderSpirvCheck";
import "./shadyExamplesCheck";
import "./shadyTestsCheck";
import "./shadyPortsCheck";
import "./litShaderCheck";
import "./pixelArtShaderCheck";
import "./post3dCheck";
when (voidShaper) {
	import "./shaperBridgeCheck";
	import "./shapeOracleCheck";
	import "./shaperPortCheck";
	import "./kbCmapUnicodeCheck";
	import "./shapedLayoutCheck";
	import "./morxShapeCheck";
}
when (voidBidi) {
	import "./bidiTableCheck";
	import "./bidiOracleCheck";
	import "./bidiLayoutCheck";
	import "./bidiCaretCheck";
	import "./bidiSelectionCheck";
	when (voidShaper) {
		import "./bidiShapedCheck";
	}
} else {
	import "./bidiOffCheck";
}
when (voidSvg) {
	import "./svgMaskCheck";
	import "./svgOracleCheck";
	import "./iconCheck";
} else {
	import "./iconOffCheck";
}
when (voidProfiler) {
	import "./profilerCheck";
	import "./frameMarksCheck";
	import "./profilerOverlayCheck";
}

import "./worldLabelCheck";
import "./forwardOutlineCheck";


when (voidColourEmoji) {
	import "./glyphColourAtlasCheck";
	import "./colourFaceCheck";
	import "./labelTextColourCheck";
	when (testBuild) {
		import "../../tests/integration/colourSampler";
	}
} else {
	import "./glyphColourOffCheck";
}
when (voidTextOutline) {
	import "./glyphOutlineCheck";
	import "./outlineOracleCheck";
	import "./labelOutlineCheck";
	import "./outlineEmitCheck";
}
when (voidSdfText) {
	import "./textSdfCheck";
	import "./glyphSdfCheck";
	import "./glyphSdfAtlasCheck";
	import "./sdfOracleCheck";
	import "./labelTextSdfCheck";
	import "./sdfEmitCheck";
	when (voidTextOutline) {
		import "./sdfOutlineOracleCheck";
	}
}
// The harness's own parsers. The gate is a claim about the renderer, so the code that reads
// the gate's own tables has to be tested like anything else (docs/TESTING.md, "Distrust the
// harness before the engine").
import "../../tests/harness/parse";
import "../../tests/harness/benchRows";
import "../../tests/harness/record";
// T1 - the display list, asserted as data with no GPU (docs/TESTING.md "T1").
import "../../tests/displayList/snapshot";
import "../../tests/displayList/retain";
import "../../tests/displayList/rangeCompare";
import "../../tests/isolated/displayListLink";
when (testBuild && voidSdfText && voidShaper) {
	import "../../tests/integration/fontPanel";
}
import "./frameTimingCheck";
import "./imeInputCheck";
import "./keyNamesCheck";
import "./deviceLossCheck";
import "./frameEndCheck";
// Last: it sets up void2d on a device, and no teardown gives the next file a fresh void2d.
import "./worldLabelInboxCheck";
