// Every check scripts/web3d.sh runs in a browser, in one build a backend: VOID_PROGRAM names the one a
// page runs, and only that one's module body runs. Its native twin is programs.ms.
import { env } from "std/process";
import { voidCaptureExit } from "../capture/capture.h";

async function run(name: string): Promise<void> {
	when (webgl2) {
		if (name == "particleCapture") {
			await import("./particleCapture");
			return;
		}
	}
	match (name) {
		"alphaKill" => await import("./alphaKill"),
		"anisotropy" => await import("./anisotropy"),
		"appEffects" => await import("./appEffects"),
		"askedPipelines" => await import("./askedPipelines"),
		"bigGlyph" => await import("./bigGlyph"),
		"billboardBlend" => await import("./billboardBlend"),
		"blockFrame" => await import("./blockFrame"),
		"blockImage" => await import("./blockImage"),
		"browserEmoji" => await import("./browserEmoji"),
		"browserFace" => await import("./browserFace"),
		"cardTable" => await import("./cardTable"),
		"copyAlpha" => await import("./copyAlpha"),
		"cubeReflection" => await import("./cubeReflection"),
		"decal" => await import("./decal"),
		"dirShadow" => await import("./dirShadow"),
		"doorBlendModes" => await import("./doorBlendModes"),
		"exposure" => await import("./exposure"),
		"externalImageCopy" => await import("./externalImageCopy"),
		"fog" => await import("./fog"),
		"forwardOutline" => await import("./forwardOutline"),
		"forwardSpecular" => await import("./forwardSpecular"),
		"fxaaForward" => await import("./fxaaForward"),
		"gltfBlocks" => await import("./gltfBlocks"),
		"gltfLoad" => await import("./gltfLoad"),
		"gltfOffFrame" => await import("./gltfOffFrame"),
		"graphicsLine" => await import("./graphicsLine"),
		"imageLoad" => await import("./imageLoad"),
		"lightShadows" => await import("./lightShadows"),
		"mapMaterial" => await import("./mapMaterial"),
		"materialLodBias" => await import("./materialLodBias"),
		"materialStencil" => await import("./materialStencil"),
		"meshInstances" => await import("./meshInstances"),
		"meshLod" => await import("./meshLod"),
		"mipFrame" => await import("./mipFrame"),
		"mouseLockRefused" => await import("./mouseLockRefused"),
		"movingMaterial" => await import("./movingMaterial"),
		"mrtBlend" => await import("./mrtBlend"),
		"nodeDepth" => await import("./nodeDepth"),
		"occlusion" => await import("./occlusion"),
		"pageMemory" => await import("./pageMemory"),
		"particleGpuTarget" => await import("./particleGpuTarget"),
		"particleMesh" => await import("./particleMesh"),
		"particleVisual" => await import("./particleVisual"),
		"pbrEffects" => await import("./pbrEffects"),
		"physicalMaterials" => await import("./physicalMaterials"),
		"pictureMask" => await import("./pictureMask"),
		"pictureOffFrame" => await import("./pictureOffFrame"),
		"pipelineCacheOwner" => await import("./pipelineCacheOwner"),
		"renderOrder" => await import("./renderOrder"),
		"reverseDepth" => await import("./reverseDepth"),
		"sao" => await import("./sao"),
		"sceneTarget" => await import("./sceneTarget"),
		"screenColour" => await import("./screenColour"),
		"screenDepth" => await import("./screenDepth"),
		"screenRect" => await import("./screenRect"),
		"skinJoints" => await import("./skinJoints"),
		"sortLayer" => await import("./sortLayer"),
		"specularTexture" => await import("./specularTexture"),
		"ssr" => await import("./ssr"),
		"storeIdentity" => await import("./storeIdentity"),
		"targetTexture" => await import("./targetTexture"),
		"textureBudget" => await import("./textureBudget"),
		"thrownInApp" => await import("./thrownInApp"),
		"worldLabel" => await import("./worldLabel"),
		_ => {
			console.log(`FAIL web programs: none is named '${name}'`);
			voidCaptureExit(1);
		},
	};
}

run(env.get("VOID_PROGRAM"));
