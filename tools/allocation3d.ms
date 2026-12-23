// Usage: allocation3d <directory of the C that tests/capture3d/framePaths.ms emits>
// Nothing a frame runs copies an array or builds a string (docs/VOID3D.md, Data types): the bodies of
// the functions below are read in the emitted C, because a copy changes no length a bench can see.

import { readDir, readFile } from "std/fs";
import { argv, exit } from "std/process";

const FRAME_FUNCTIONS: [string, string][] = [
	[
		"scene",
		"syncWorld refresh refreshChecked refreshItemsSynced fillDrawList " +
			"syncSceneSkinGeometry collectLights setLocal setMeshOf liveRow kindRow " +
			"requireOpen requireOwn nodeIdAt cameraOf cameraRow isLive connectedRow attach " +
			"insertBefore placeNode detach parentRow linkChild collectSubtree ownedRows " +
			"closeScene checkPins releasePayload setRenderOrder",
	],
	["skinPose", "syncSkinPose"],
	["skinGeometry", "syncBounds"],
	["skinPalette", "writePalette"],
	[
		"draw",
		"requireOpen writeStream pinMesh unpinMesh letGoOfMesh meshPinned hasMesh " +
			"issuedMesh slotBit isQuadShaped hasNothingToDraw drawItem bindItem " +
			"writeUniforms applyBlockHead hasMaterial keepsItsUniforms " +
			"buryDoomed issuedMaterial keepsItsTexture viewAt textureReady drawItemWith",
	],
	["animation", "requirePaired update keys blendTo syncPose syncMeshFrame"],
	["particleWriter", "writeParticlePoints drawOrder sortOrder scatter placed finite"],
	["slots", "isCurrent"],
	["door", "frameIndex passState beginPassWith beginScreenPassWith endPass passAttachesView"],
	[
		"renderer",
		"beginFrame blockFits texturesFit drawScreen openPrepare " +
			"closePrepare openScreen drawPhase phaseCount drawShadowPass sceneTextureOf",
	],
	["gpu3d", "vertexLayoutOf drawsQuads drawnIn withPreset bits declares doorProgram castIn"],
	[
		"passList",
		"collectVisible collectVisibleCulled sortBackToFront sortByLayer drawPassList filterFrustumInto depthOf " +
			"collectCasters reserve",
	],
	["pipeline", "pipelineFor pipelineKey"],
	[
		"pixelArtRenderer",
		"renderFrame prepareFrame bindScreenTextures writePostParams viewFor drawScene " +
			"drawPost drawBlit rampsHaveLevels levelsAt billboardLevels phasesFitTargets " +
			"postReadsDepth storeWhen",
	],
	["state", "blends"],
	["forwardRenderer", "renderFrame prepareFrame drawToScreen resizeTargets"],
	[
		"camera",
		"resolve writeCameraBlock basisOf sine cosine makeCameraMatrix orthoBounds " +
			"projectionMatrix snapEye floored project rayFromScreen unproject pointAt ndcOf " +
			"texelOf finitePoint supportsScreenRays fromWorld finiteWorld boundedAxis " +
			"preciseCross validOrientation rotationOfBasis",
	],
	["blit", "writeBlitParams lowResView"],
	["palette", "upload"],
	[
		"target",
		"beginPass beginScreenPass asTexture requireLive requireCurrent " +
			"isAttachedToOpenPass",
	],
	["uniformPool", "holds writeRange admitted"],
	["frustum", "fromMatrix absolute intersectsPlane intersectsBounds"],
	["material", "textureOf viewSlotOf samplerSlotOf shadowFace"],
	["texture", "isTexture"],
	["pick", "pickNearest pickableOwner meshHit"],
	["bounds", "rayIntersection"],
	["meshData", "rayIntersection interpolateUv cornerOf stride"],
	["ray", "transformed"],
	[
		"dirShadowMap",
		"drawShadows castsAll lightBasis rangedShadowBounds casterBounds widened mapMatrix " +
			"sceneTexture",
	],
	[
		"worldLabel",
		"faceCamera facingRotation refreshLabel setLabelTint setLabelText redraw place " +
			"transformOf localFor writeParams uvOfSubRect grown",
	],
	[
		"cardTableScene",
		"frameCardTable writeOrders writeDissolve flicker stepTorches advance draw " +
			"tableView overlayView showOverlay cardPoint shadowOf",
	],
];
// A struct copy duplicates its Vec; these structs hold none.
const VEC_FREE = ["scene:MeshInstance", "draw:DrawItem", "node:NodeRef"];
const FOLDERS = ["void3d", "gpu", "examples"];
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
	return (
		at > 0 && !isWord(line[at - 1]) && isWord(line[0]) && line.trimEnd().endsWith("{")
	);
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
	const mangled = call.indexOf("Copy__M");
	if (!call.endsWith("Copy") && mangled < 0) {
		return null;
	}
	const name = call.slice(0, mangled < 0 ? call.length - "Copy".length : mangled);
	const split = name.lastIndexOf("__");
	const path = name.slice(split + 2).split("Z");
	const file = path.slice(Math.min(2, path.length - 1)).join("Z");
	const end = file.lastIndexOf("O");
	return split > 0 && end > 0 ? `${file.slice(0, end)}:${name.slice(0, split)}` : call;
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
				fail(`${module}.ms has no body for ${name} in the emitted C: renamed or unreachable`);
				continue;
			}
			read += 1;
			for (const line of body) {
				for (const call of calledIn(line)) {
					const struct = copiedStruct(call);
					if (struct != null && !holdsNoVec(struct)) {
						fail(`${module}:${name} copies ${struct}; index the field or take a Span`);
					}
				}
				if (STRING_BUILDERS.some((word: string): boolean => line.includes(word))) {
					fail(`${module}:${name} builds a string: ${line.trim()}`);
				}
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
