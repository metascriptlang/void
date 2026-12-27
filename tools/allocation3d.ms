// Usage: allocation3d <directory of the C that tests/capture3d/framePaths.ms emits>
// Nothing a frame runs copies an array or builds a string (docs/VOID3D.md, Data types): the bodies of
// the functions below are read in the emitted C, because a copy changes no length a bench can see.

import { readDir, readFile } from "std/fs";
import { argv, exit } from "std/process";

const FRAME_FUNCTIONS: [string, string][] = [
	["scene/world", "syncWorld"],
	["scene/drawList", "refresh refreshChecked refreshItemsSynced fillDrawList"],
	["scene/geometry", "syncSceneSkinGeometry"],
	["scene/lightRecords", "collectLights"],
	["scene/placement", "setLocal"],
	["scene/meshSettings", "setMeshOf"],
	["scene/state", "liveRow kindRow requireOpen requireOwn nodeIdAt isLive"],
	["scene/cameras", "cameraOf cameraRow"],
	[
		"scene/tree",
		"connectedRow attach insertBefore placeNode detach parentRow linkChild collectSubtree",
	],
	["scene/lifetime", "ownedRows closeScene"],
	["scene/pins", "checkPins"],
	["scene/remove", "releasePayload"],
	["scene/visibility", "setRenderOrder"],
	["skinPose", "syncSkinPose"],
	["skinGeometry", "syncBounds"],
	["skinPalette", "writePalette"],
	["skinJoints", "writeJoints uploadSkinJoints"],
	["draw/context", "requireOpen"],
	["draw/streams", "writeStream uploadKeptRows"],
	["draw/meshHolders", "pinMesh unpinMesh letGoOfMesh meshPinned"],
	["draw/handles", "hasMesh issuedMesh hasMaterial issuedMaterial"],
	["draw/materialFits", "slotBit"],
	["draw/gpuMesh", "isQuadShaped hasNothingToDraw"],
	["draw/drawItem", "drawItem drawItemWith"],
	["draw/bindings", "bindItem viewAt textureReady"],
	["draw/blocks", "writeUniforms applyBlockHead"],
	["draw/materials", "keepsItsUniforms keepsItsTexture"],
	["draw/doomed", "buryDoomed"],
	["animation/meshFrames", "requirePaired syncMeshFrame"],
	["animation/clock", "update keys"],
	["animation/objectTracks", "blendTo syncPose"],
	["particleWriter/particles", "writeParticlePoints"],
	["particleWriter/stream", "writeParticleStream"],
	["particleWriter/gpuStream", "writeGpuStream planesOf"],
	["particleWriter/order", "drawOrder sortOrder scatter"],
	["particleWriter/instance", "finite"],
	["system/age", "ageParticles"],
	["system/emission", "emitStep emitByTime emitJittered emitByDistance emitBursts emitBurst"],
	[
		"system/spawn",
		"spawnParticle spawnAt startPlace startMotion startLifetime startSize startRotation",
	],
	["system/motion", "moveBatches"],
	["system/animated", "noisePushes"],
	["system/visit", "visitParticles"],
	["system/looks", "writeLooks"],
	["system/computeStep", "meetSurroundings runGpuStep"],
	[
		"system/computeDraws",
		"drawViewOf seenBy writeGpuTargetPoints writeGpuTargetVisuals writeGpuTargetMeshes",
	],
	["curve/batch", "evaluateBatch curveBatch gradientBatch"],
	["noise/batches", "noiseFields noiseDirections"],
	["slots", "isCurrent"],
	["door", "passState"],
	["doorGpu", "doorBeginScreenPass"],
	["doorGpu/device", "doorFrameIndex"],
	["doorGpu/openPass", "doorPassState doorPassAttachesView openRenderPass closeRenderPass"],
	["doorGpu/passes", "startPass startTargetPass openScreenPass doorEndPass"],
	[
		"renderer/frame",
		"beginFrame keepDrawn adoptContext viewProjOf collectItems drawsSoft sortOpaque sortOthers",
	],
	["renderer/itemChecks", "checkItems castersRefusal castRefusal blockFits texturesFit"],
	["renderer/lightChecks", "checkLights castsSpotMap castsCubeMap cookieOf"],
	["renderer/frameBlocks", "writeLightValues writeFrameBlocks writeLateFrameBlock"],
	["renderer/passes", "drawScreen drawPhase drawDecals phaseCount sceneTextureOf"],
	["renderer/prepared", "openPrepare closePrepare openScreen"],
	["renderer/shadows", "drawShadowPass"],
	["gpu3d/programs", "vertexLayoutOf declares doorProgram"],
	["gpu3d", "drawsQuads withPreset bits"],
	["gpu3d/drawnKeys", "drawnIn castIn"],
	[
		"passList/collect",
		"collectVisible collectVisibleCulled filterFrustumInto collectCasters",
	],
	["passList/sort", "sortBackToFront sortByLayer depthOf"],
	["passList/draw", "drawPassList"],
	["passList/list", "reserve"],
	["pipeline", "pipelineFor pipelineKey"],
	["pixelArtRenderer/frame", "renderFrame prepareFrame bindScreenTextures viewFor"],
	["pixelArtRenderer/look", "writePostParams"],
	["pixelArtRenderer/passes", "drawScene drawPost storeWhen"],
	["pixelArtRenderer/fits", "rampsHaveLevels levelsAt billboardLevels phasesFitTargets"],
	["pixelArtRenderer/settings", "postReadsDepth"],
	["state/renderState", "blends"],
	[
		"forwardRenderer/frame",
		"renderFrame prepareFrame drawFrame resizeTargets placeColours effectsReadDepth",
	],
	["forwardRenderer/tail", "drawTail lists drawEffects"],
	["forwardRenderer/state", "effectsAt shownPasses litColours"],
	["forwardRenderer/toScreen", "drawToScreen drawDepthToScreen"],
	["forwardRenderer/outlined", "drawOutlined"],
	["forwardOutline", "splitOpaque drawNormalsApart"],
	["surfaceNormals", "drawNormals"],
	["depthFirst", "draw cutRuns drawRuns admit admits clipOf"],
	["occlusion/runs", "cut recorded runFor recordFor boxed"],
	["occlusion/choice", "chooseEarly chooseLate choose paramsOf"],
	["occlusion/pyramid", "build reduce holds"],
	["occlusion/levels", "firstParams"],
	["mirrorSurfaces", "refusal draw"],
	["ssr", "draw drawBlurs drawNearest"],
	["ambientOcclusion", "draw"],
	["renderer/itemChecks", "pairProgram"],
	["camera/resolve", "resolve writeCameraBlock"],
	[
		"camera/basis",
		"basisOf makeCameraMatrix fromWorld boundedAxis preciseCross validOrientation " +
			"rotationOfBasis",
	],
	["colliderMath", "finiteMatrix"],
	["camera/projection", "orthoBounds projectionMatrix snapEye floored"],
	["camera/screen", "project rayFromScreen unproject pointAt ndcOf texelOf supportsScreenRays"],
	["blit", "writeBlitParams lowResView"],
	["palette", "upload"],
	[
		"target",
		"beginPass beginScreenPass asTexture requireLive requireCurrent isAttachedToOpenPass",
	],
	["uniformPool", "holds writeRange admitted"],
	["frustum", "fromMatrix absolute intersectsPlane intersectsBounds"],
	["material/textureRoles", "textureOf viewSlotOf samplerSlotOf"],
	["material", "shadowFace"],
	["texture", "isTexture"],
	["pick", "pickNearest pickableOwner meshHit"],
	["bounds", "rayIntersection"],
	["meshData/rayHit", "rayIntersection interpolateUv cornerOf"],
	["meshData/mesh", "stride"],
	["ray", "transformed"],
	["dirShadowMap/draw", "drawShadows"],
	["dirShadowMap/layers", "castsAll sceneTexture drawCasters"],
	["dirShadowMap/cached", "drawLocalLayers"],
	["dirShadowMap/spot", "drawSpotShadows"],
	["dirShadowMap/lightSpace", "lightBasis mapMatrix"],
	["dirShadowMap/sun", "casterBounds fitClip drawSunShadows drawCachedSun"],
	["dirShadowMap/sunBox", "rangedShadowBounds widened"],
	[
		"worldLabel",
		"faceCamera facingRotation refreshLabel setLabelTint setLabelText redraw place " +
			"transformOf localFor writeParams uvOfSubRect grown",
	],
	[
		"cardTableScene",
		"frameCardTable writeOrders tableView overlayView showOverlay cardPoint shadowOf",
	],
	["cardTable/cards", "writeDissolve"],
	["cardTable/torches", "flicker stepTorches advance draw"],
	["screenPass", "copyToScreen finishScreenPass"],
];
// A struct copy duplicates its Vec; these structs hold none.
const VEC_FREE = ["scene/tables:MeshInstance", "draw/item:DrawItem", "node/nodeRef:NodeRef"];
// msc copies these whole lists before a call that only reads them (compiler inbox, 2026-12-20, "a
// callee that writes any array element"). A count that moves either way fails, so a new copy and a
// delivered fix both show here.
const PARKED: [string, int32][] = [
	["ambientOcclusion:draw", 2],
	["depthFirst:cutRuns", 2],
	["depthFirst:draw", 2],
	["dirShadowMap/layers:drawCasters", 3],
	["dirShadowMap/spot:drawSpotShadows", 1],
	["dirShadowMap/sun:drawCachedSun", 2],
	["dirShadowMap/sun:drawSunShadows", 1],
	["draw/streams:uploadKeptRows", 1],
	["forwardOutline:drawNormalsApart", 1],
	["forwardRenderer/frame:drawFrame", 2],
	["forwardRenderer/frame:prepareFrame", 6],
	["forwardRenderer/tail:drawEffects", 1],
	["mirrorSurfaces:draw", 1],
	["pixelArtRenderer/frame:prepareFrame", 3],
	["renderer/passes:drawDecals", 4],
	["renderer/passes:drawPhase", 6],
	["renderer/passes:drawScreen", 1],
	["ssr:draw", 3],
	["ssr:drawBlurs", 2],
	["ssr:drawNearest", 2],
];
const FOLDERS = ["void3d", "gpu", "examples", "particles"];
const STRING_BUILDERS = ["msStringConcat", "msNumberToString", "toString__"];

let failures = 0;

function fail(message: string): void {
	console.log(`FAIL ${message}`);
	failures += 1;
}

function isWord(c: string): boolean {
	return (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") || (c >= "0" && c <= "9") || c == "_";
}

// msc writes an upper-case letter of a module's name as U and its hex code, and a slash as Z.
function emittedLetter(c: string): string {
	if (c == "/") {
		return "Z";
	}
	return c >= "A" && c <= "Z" ? `U${c.charCodeAt(0).toString(16).toUpperCase()}` : c;
}

function emittedName(module: string): string {
	return [...module].map(emittedLetter).join("");
}

function holdsNoVec(struct: string): boolean {
	return VEC_FREE.some((entry: string): boolean => {
		const [module, name] = entry.split(":");
		return `${emittedName(module)}:${name}` == struct;
	});
}

function definesFunction(line: string, name: string): boolean {
	const at = line.indexOf(`${name}__`);
	return at > 0 && !isWord(line[at - 1]) && isWord(line[0]) && line.trimEnd().endsWith("{");
}

function bodyOf(lines: string[], name: string): string[] {
	const body: string[] = [];
	let within = false;
	for (const line of lines) {
		within = within || definesFunction(line, name);
		if (within) {
			body.push(line);
		}
		if (line.startsWith("}")) {
			within = false;
		}
	}
	return body;
}

function calledIn(line: string): string[] {
	const names: string[] = [];
	let start = 0;
	for (let i = 0; i < line.length; i++) {
		if (isWord(line[i])) {
			continue;
		}
		if (line[i] == "(" && i > start) {
			names.push(line.slice(start, i));
		}
		start = i + 1;
	}
	return names;
}

// `DrawItem__MsrcZvoid3dZdrawZitemOmsCopy` is `drawZitem:DrawItem`, the module as msc writes it;
// anything that names no struct stays whole.
function copiedStruct(call: string): string | null {
	if (call.includes("CopyWindow__")) { return "a lent list"; }
	const mangled = call.indexOf("Copy__M");
	if (!call.endsWith("Copy") && mangled < 0) {
		return null;
	}
	const name = call.slice(0, mangled < 0 ? call.length - "Copy".length : mangled);
	const split = name.lastIndexOf("__");
	const path = name.slice(split + 2).split("Z");
	const file = path.slice(Math.min(2, path.length - 1)).join("Z");
	const end = file.lastIndexOf("O");
	if (split <= 0 || end <= 0) {
		return call;
	}
	const struct = `${file.slice(0, end)}:${name.slice(0, split)}`;
	return file.includes("OmsArray_") ? `a list of ${struct}` : struct;
}

function linesOf(dir: string, files: string[], module: string): string[] {
	// src/gpu and src/void3d both hold a draw.ms and a texture.ms; the list means void3d's.
	const found = FOLDERS.map((folder: string): string | undefined =>
		files.find((file: string): boolean =>
			file.endsWith(`srcZ${folder}Z${emittedName(module)}Oms.c`),
		),
	).find((file: string | undefined): boolean => file !== undefined);
	if (found == null) {
		fail(`no emitted file for ${module}.ms`);
		return [];
	}
	const read = readFile(`${dir}/${found}`);
	return read.ok ? read.value.split("\n") : [];
}

function check(dir: string): void {
	const files = readDir(dir);
	let read = 0;
	for (const [module, functions] of FRAME_FUNCTIONS) {
		const lines = linesOf(dir, files, module);
		for (const name of functions.split(" ")) {
			const body = bodyOf(lines, name);
			if (body.length == 0) {
				fail(
					`${module}.ms has no body for ${name} in the emitted C: renamed or unreachable`,
				);
				continue;
			}
			read += 1;
			const place = `${module}:${name}`;
			const copies: string[] = [];
			for (const line of body) {
				for (const call of calledIn(line)) {
					const struct = copiedStruct(call);
					if (struct != null && !holdsNoVec(struct)) {
						copies.push(struct);
					}
				}
				if (STRING_BUILDERS.some((word: string): boolean => line.includes(word))) {
					fail(`${place} builds a string: ${line.trim()}`);
				}
			}
			const parked = PARKED.find(([function_]: [string, int32]): boolean => function_ == place);
			const owed = parked == null ? 0 : parked[1];
			if (copies.length != owed) {
				fail(
					`${place} copies ${copies.length} (${copies.join(", ")}), ${owed} parked; index ` +
						"the field or take a Span, or move the parked count when msc changed",
				);
			}
		}
	}
	console.log(`${read} functions read, ${failures} failures`);
}

const words = argv.slice(1);
if (words.length != 1) {
	console.log("FAIL allocation3d needs the directory of the emitted C");
	exit(1);
}
check(words[0]);
exit(failures == 0 ? 0 : 1);
