// The counters are the lengths of every piece of frame state: one that grows after the warm-up is
// a steady frame that allocated. The times are printed and never judged, because a wall-clock limit
// needs the variance between runs measured first. VOID_STEADY_CONTROL counts from before the first
// frame, which makes the pipelines.
import {
	CampfireStats,
	campfireStats,
	configureCampfire,
	configureCampfireCamera,
	configureCampfireLogSpin,
	configureCampfireParticles,
	frameCampfire,
	initCampfire,
} from "../../src/examples/campfireScene";
import { PixelArtSettings } from "../../src/void3d/pixelArtRenderer";
import { voidCaptureEnvInt, voidCaptureExit } from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WARMUP: int32 = 30;
const MEASURED: int32 = 300;
const control: boolean = voidCaptureEnvInt("VOID_STEADY_CONTROL", 0) != 0;
let frames: int32 = 0;
let failures: int32 = 0;
let started: float64 = 0.0;
let cpu: float64 = 0.0;
let base: CampfireStats = {
	drawItems: 0, nodes: 0, meshes: 0, rebuildable: 0, pipelines: 0, uniforms: 0, stack: 0,
};

function steady(name: string, before: int32, after: int32): void {
	if (after == before) { return; }
	failures = failures + 1;
	console.log(`FAIL campfire steady: ${name} went from ${before} to ${after}`);
}

function report(): void {
	const now: CampfireStats = campfireStats();
	steady("drawItems", base.drawItems, now.drawItems);
	steady("nodes", base.nodes, now.nodes);
	steady("meshes", base.meshes, now.meshes);
	steady("pipelines", base.pipelines, now.pipelines);
	steady("uniforms", base.uniforms, now.uniforms);
	steady("stack", base.stack, now.stack);
	const wall: float64 = (performance.now() - started) / (MEASURED as float64);
	console.log(`campfire steady: ${cpu / (MEASURED as float64)} ms of CPU a frame, ${wall} ms wall`);
	if (failures == 0) {
		console.log(`PASS campfire steady: ${MEASURED} frames, drawItems=${now.drawItems} ` +
			`nodes=${now.nodes} meshes=${now.meshes} pipelines=${now.pipelines}`);
	}
	voidCaptureExit(failures == 0 ? 0 : 1);
}

function frame(): void {
	if (control && frames == 0) { base = campfireStats(); }
	const enter: float64 = performance.now();
	frameCampfire();
	if (frames >= WARMUP) { cpu = cpu + (performance.now() - enter); }
	frames = frames + 1;
	if (frames == WARMUP) {
		if (!control) { base = campfireStats(); }
		started = performance.now();
	}
	if (frames == WARMUP + MEASURED) { report(); }
}

configureCampfire(PixelArtSettings.full(), false);
configureCampfireCamera(false, 0.0);
configureCampfireLogSpin(0.11);
configureCampfireParticles(true);
voidRunConfigured(1280, 720, 1, 0, initCampfire, frame);
