import { gfxSetup } from "../../src/host/gpu";
import { LoadState, settleLoads } from "../../src/loader/load";
import { WireWriter, wireWrite } from "../../src/loader/wire";
import { useDraco } from "../../src/void3d/draco";
import { GltfRead } from "../../src/void3d/gltf";
import { owned } from "../../src/void3d/gltfCrossing";
import { GltfEntry, loadGltfFile, releaseGltf } from "../../src/void3d/gltfLoad";
import { useMeshopt } from "../../src/void3d/meshopt";
import { voidCaptureExit } from "../capture/capture.h";
import {
	voidCheckBlockWorkers, voidCheckCutGlb, voidCheckFrameWarnings, voidCheckGltfWorkers, voidCheckLargeGlb,
	voidCheckStopGltfWorker, voidCheckWatchWarnings,
} from "./gltfOffFrame.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

// Each document is loaded twice in one page: through a Worker, then with none to be had, which is how
// every document was decoded before. The two must give the same data or the same error, and while the
// large one loads the page's longest frame must be a third of the old one's or less.
const FILES: string[] = ["texturedScene.glb", "texturedSplit.gltf", "morphXor.glb", "sequentialRaw.gltf"];
const LARGE_MESHES: int32 = 64;
const LARGE_SIDE: int32 = 128;
const TIMES_SHORTER: float64 = 3.0;

enum Way { Worker, Frame }

let urls: string[] = [];
let large: int32 = 0;
let way: Way = Way.Worker;
let at: int32 = 0;
let entry: GltfEntry | null = null;
// The large document's first Worker is stopped at work, which fails that load and no later one.
let stops: boolean = true;
let settled: boolean = false;
let done: boolean = false;
let lastFrame: float64 = 0.0;
let longest: float64 = 0.0;
let held: float64[] = [0.0, 0.0];
let said: string[] = [];

function finish(message: string, code: int32): void {
	console.log(message);
	done = true;
	voidCaptureExit(code);
}

function fail(why: string): void { finish(`FAIL gltf off frame: ${why}`, 1); }

function start(): void {
	settled = false;
	longest = 0.0;
	entry = loadGltfFile(urls[at]);
}

function init(): void {
	gfxSetup();
	voidCheckWatchWarnings();
	useMeshopt();
	useDraco();
	urls = [voidCheckLargeGlb(LARGE_MESHES, LARGE_SIDE) as string, ...FILES, voidCheckCutGlb() as string];
	lastFrame = performance.now();
	start();
}

// Everything the document became, as one number, or why it became nothing.
function digest(loaded: GltfEntry): string {
	let data = move loaded.data;
	if (data === null) { return loaded.error; }
	data.textureImages = null;
	let read: GltfRead = { data: move data, left: [], binaryStart: 0 };
	let hash: uint32 = 2166136261;
	const out = new WireWriter((from: Readonly<Ptr<uint8>>, size: int32): void => {
		for (let i: int32 = 0; i < size; i++) { hash = (hash ^ (from[i] as uint32)) * 16777619; }
	});
	const crossing = owned(read);
	wireWrite(out, crossing);
	const numbers: Vec<float64> = [...out.numbers];
	out.give(((numbers as Readonly<Span<float64>>) as Readonly<Ptr<float64>>) as Readonly<Ptr<uint8>>, (numbers.length as int32) * 8);
	return `${numbers.length} numbers, ${hash}`;
}

function frame(): void {
	const now = performance.now();
	const took = now - lastFrame;
	lastFrame = now;
	if (done) { return; }
	const loaded = entry;
	if (loaded === null) {
		// The pool lets its Workers go when they idle, so the page is as one that never had any.
		if (voidCheckGltfWorkers() > 0) { return; }
		voidCheckBlockWorkers();
		way = Way.Frame;
		at = 0;
		start();
		return;
	}
	if (took > longest) { longest = took; }
	// The frame that took the document in is measured by the one after it.
	if (!settled) {
		const _waiting = settleLoads();
		if (stops && voidCheckStopGltfWorker() == 1) { stops = false; }
		settled = loaded.loadState() != LoadState.Pending;
		return;
	}
	if (at == large && way == Way.Worker && loaded.error == "its decoder stopped: stopped by the check") {
		loaded.releaseGltf();
		start();
		return;
	}
	if (at == large) { held[way as int32] = longest; }
	const became = digest(loaded);
	if ((loaded.state == LoadState.Failed) != (at == (urls.length as int32) - 1)) { fail(`${urls[at]}: ${became}`); return; }
	loaded.releaseGltf();
	if (way == Way.Worker) { said.push(became); }
	else if (said[at] != became) { fail(`${urls[at]}: ${said[at]} through a Worker, ${became} on the frame`); return; }
	at++;
	if (at < (urls.length as int32)) { start(); return; }
	const warnings = voidCheckFrameWarnings();
	if (way == Way.Worker) {
		if (stops) { fail("no Worker was at work on the large document"); return; }
		if (warnings != 0) { fail("no Worker decoded the documents"); return; }
		entry = null;
		return;
	}
	if (warnings != 1) { fail(`the page was told ${warnings} times that it decodes on the frame`); return; }
	const times = `longest frame ${held[0].toFixed(1)} ms through a Worker, ${held[1].toFixed(1)} ms on the frame`;
	if (held[0] * TIMES_SHORTER > held[1]) { fail(times); return; }
	finish(`PASS gltf off frame: ${times}`, 0);
}

voidRunConfigured(320, 240, 1, 0, init, frame);
