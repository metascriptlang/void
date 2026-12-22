// A game that releases what it loads holds nothing it let go of: churnScene loads a level, draws it
// and unloads it every frame, and after the warm-up no table, uniform block or live GPU resource may
// have grown, and the second write to a stream in one frame is refused each time.
// VOID_CHURN_CONTROL never releases, which has to grow them or meet a full pool.
import {
	ChurnStats,
	churnStats,
	configureChurn,
	frameChurn,
	initChurn,
} from "../../src/examples/churnScene";
import { voidCaptureEnvInt, voidCaptureExit } from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const WARMUP: int32 = 10;
const TOTAL: int32 = 310;
let calls: int32 = 0;
let failures: int32 = 0;
let reported: boolean = false;
let warm: ChurnStats | null = null;

function check(right: boolean, what: string): void {
	if (right) { return; }
	failures = failures + 1;
	console.log(`FAIL level churn: ${what}`);
}

function flat(name: string, before: int32, after: int32): void {
	check(after == before, `${name} grew by ${after - before}`);
}

function report(base: ChurnStats, now: ChurnStats): void {
	const end: string = now.stopped ? now.stoppedBy.toString() : "no refusal";
	console.log(`level churn: ${now.frames} frames, ended by ${end}`);
	check(now.frames == TOTAL, `drew ${now.frames} of ${TOTAL} frames`);
	check(now.secondWritesRefused == now.frames,
		`${now.secondWritesRefused} of ${now.frames} second writes to a stream were refused`);
	flat("meshSlots", base.meshSlots, now.meshSlots);
	flat("materialSlots", base.materialSlots, now.materialSlots);
	flat("liveMeshes", base.liveMeshes, now.liveMeshes);
	flat("liveMaterials", base.liveMaterials, now.liveMaterials);
	flat("uniformsUsed", base.uniformsUsed, now.uniformsUsed);
	flat("freeRanges", base.freeRanges, now.freeRanges);
	flat("doomed", base.doomed, now.doomed);
	flat("liveBuffers", base.liveBuffers, now.liveBuffers);
	flat("sceneNodes", base.sceneNodes, now.sceneNodes);
	flat("sceneSlots", base.sceneSlots, now.sceneSlots);
	flat("textureSlots", base.textureSlots, now.textureSlots);
	flat("liveTextures", base.liveTextures, now.liveTextures);
	flat("doomedTextures", base.doomedTextures, now.doomedTextures);
	flat("liveImages", base.liveImages, now.liveImages);
	flat("liveViews", base.liveViews, now.liveViews);
	flat("liveSamplers", base.liveSamplers, now.liveSamplers);
	if (failures == 0) {
		console.log(`PASS level churn: ${now.frames} levels, ${now.liveBuffers} buffers, ` +
			`${now.liveImages} images and ${now.liveSamplers} samplers live`);
	}
	voidCaptureExit(failures == 0 ? 0 : 1);
}

function frame(): void {
	if (reported) { return; }
	frameChurn();
	calls = calls + 1;
	const now: ChurnStats = churnStats();
	if (calls == WARMUP) { warm = now; }
	if (now.stopped || calls == TOTAL) {
		reported = true;
		report(warm ?? now, now);
	}
}

configureChurn(voidCaptureEnvInt("VOID_CHURN_CONTROL", 0) == 0);
voidRunConfigured(640, 360, 1, 0, initChurn, frame);
