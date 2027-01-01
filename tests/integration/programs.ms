// Every program of the `readback` and `integration` steps in one build: VOID_PROGRAM names the one to
// run, and only that one's module body runs (tools/build/runs.ms).
import "../../src/test/everyRow";
import { env, exit } from "std/process";

// What only some builds have: compute, a host view and the depth buffer of a window lack in a CPU
// build into memory, and the CPU's program tables everywhere else.
async function runOfThisBuild(name: string): Promise<boolean> {
	when (!voidCpu) {
		match (name) {
			"nodeDepth" => await import("./nodeDepth"),
			"coveringBoxes" => await import("./coveringBoxes"),
			"particleGpuTarget" => await import("./particleGpuTarget"),
			"particleScene" => await import("./particleScene"),
			"windowDepth" => await import("./windowDepth"),
			"viewSamples" => await import("./viewSamples"),
			"twoViews" => await import("./twoViews"),
			"screenDepth" => await import("./screenDepth"),
			_ => {
				return false;
			},
		};
		return true;
	}
	when (voidCpu) {
		if (name == "cpuPrograms") {
			await import("./cpuPrograms");
			return true;
		}
	}
	return false;
}

async function run(name: string): Promise<void> {
	if (await runOfThisBuild(name)) {
		return;
	}
	match (name) {
		"alphaKill" => await import("./alphaKill"),
		"alternatingSprites" => await import("./alternatingSprites"),
		"anisotropy" => await import("./anisotropy"),
		"appEffects" => await import("./appEffects"),
		"appMaterialTextures" => await import("./appMaterialTextures"),
		"askedPipelines" => await import("./askedPipelines"),
		"bigGlyph" => await import("./bigGlyph"),
		"billboardBlend" => await import("./billboardBlend"),
		"blockFrame" => await import("./blockFrame"),
		"bloom" => await import("./bloom"),
		"campfirePick" => await import("./campfirePick"),
		"campfireSteady" => await import("./campfireSteady"),
		"cardTable" => await import("./cardTable"),
		"cascadeClamp" => await import("./cascadeClamp"),
		"copyAlpha" => await import("./copyAlpha"),
		"cubeReflection" => await import("./cubeReflection"),
		"decal" => await import("./decal"),
		"deviceLoss" => await import("./deviceLoss"),
		"deviceLoss3d" => await import("./deviceLoss3d"),
		"dirShadow" => await import("./dirShadow"),
		"doorBlendModes" => await import("./doorBlendModes"),
		"drawContexts" => await import("./drawContexts"),
		"drawFrameStats" => await import("./drawFrameStats"),
		"environmentLight" => await import("./environmentLight"),
		"exposure" => await import("./exposure"),
		"fbTrap" => await import("./fbTrap"),
		"filterChain" => await import("./filterChain"),
		"filterReplay" => await import("./filterReplay"),
		"flatPicture" => await import("./flatPicture"),
		"fog" => await import("./fog"),
		"forwardOutline" => await import("./forwardOutline"),
		"forwardSpecular" => await import("./forwardSpecular"),
		"fxaaForward" => await import("./fxaaForward"),
		"generatedLevels" => await import("./generatedLevels"),
		"gltfBlocks" => await import("./gltfBlocks"),
		"gltfColour" => await import("./gltfColour"),
		"gltfLevels" => await import("./gltfLevels"),
		"gltfLoad" => await import("./gltfLoad"),
		"graphicsLine" => await import("./graphicsLine"),
		"hdr" => await import("./hdr"),
		"imagePending2d" => await import("./imagePending2d"),
		"keptRows" => await import("./keptRows"),
		"layerSlot" => await import("./layerSlot"),
		"levelChurn" => await import("./levelChurn"),
		"lightShadows" => await import("./lightShadows"),
		"mapMaterial" => await import("./mapMaterial"),
		"materialLodBias" => await import("./materialLodBias"),
		"materialStencil" => await import("./materialStencil"),
		"meshInstances" => await import("./meshInstances"),
		"meshLod" => await import("./meshLod"),
		"meshOutline" => await import("./meshOutline"),
		"mipFrame" => await import("./mipFrame"),
		"mixedFrame" => await import("./mixedFrame"),
		"movingMaterial" => await import("./movingMaterial"),
		"mrtBlend" => await import("./mrtBlend"),
		"occlusion" => await import("./occlusion"),
		"outlinePbr" => await import("./outlinePbr"),
		"paintedSlots" => await import("./paintedSlots"),
		"parallaxFrame" => await import("./parallaxFrame"),
		"particleFade" => await import("./particleFade"),
		"particleMesh" => await import("./particleMesh"),
		"particleVisual" => await import("./particleVisual"),
		"pbrCrowdedKey" => await import("./pbrCrowdedKey"),
		"pbrEffects" => await import("./pbrEffects"),
		"pbrSpecular" => await import("./pbrSpecular"),
		"perspectiveScroll" => await import("./perspectiveScroll"),
		"physicalMaterials" => await import("./physicalMaterials"),
		"pictureMask" => await import("./pictureMask"),
		"pipelineCacheOwner" => await import("./pipelineCacheOwner"),
		"preparedScenes" => await import("./preparedScenes"),
		"renderOrder" => await import("./renderOrder"),
		"retainedReplay" => await import("./retainedReplay"),
		"reverseDepth" => await import("./reverseDepth"),
		"runUniformGuard" => await import("./runUniformGuard"),
		"sao" => await import("./sao"),
		"sceneLifetime" => await import("./sceneLifetime"),
		"sceneOcclusion" => await import("./sceneOcclusion"),
		"sceneTarget" => await import("./sceneTarget"),
		"screenColour" => await import("./screenColour"),
		"screenOver" => await import("./screenOver"),
		"screenRect" => await import("./screenRect"),
		"shadowFlags" => await import("./shadowFlags"),
		"skinJoints" => await import("./skinJoints"),
		"skyScreen" => await import("./skyScreen"),
		"softParticle" => await import("./softParticle"),
		"sortLayer" => await import("./sortLayer"),
		"specularTexture" => await import("./specularTexture"),
		"spotCookie" => await import("./spotCookie"),
		"ssr" => await import("./ssr"),
		"staticShadow" => await import("./staticShadow"),
		"storeIdentity" => await import("./storeIdentity"),
		"targetOwner" => await import("./targetOwner"),
		"targetPresetEpoch" => await import("./targetPresetEpoch"),
		"targetTexture" => await import("./targetTexture"),
		"textureBudget" => await import("./textureBudget"),
		"trailDraw" => await import("./trailDraw"),
		"viewPaint" => await import("./viewPaint"),
		"viewTeardown" => await import("./viewTeardown"),
		"worldLabel" => await import("./worldLabel"),
		_ => {
			console.log(`FAIL programs: none is named '${name}'`);
			exit(1);
		},
	};
}

run(env.get("VOID_PROGRAM"));
