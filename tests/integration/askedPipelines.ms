import { gfxSetup } from "../../src/host/gpu";
import { Vec4 } from "../../src/math/math3d";
import { shaderProgram } from "../../src/shader/program";
import { Vec4f, vec4f } from "../../src/shader/std";
import { PostInput, fullscreenVs } from "../../src/void3d/post3d";
import { makeScreenTriangle, screenState } from "../../src/void3d/screenFx";
import { commit, endPass, programLayout, startAskedPipelines } from "../../src/gpu/door";
import { SWAPCHAIN_LAYOUT, beginScreenPass } from "../../src/gpu/target";
import {
	PipelineCache, PipelineStanding, empty, pipelineAhead, pipelineFor,
} from "../../src/gpu/pipeline";
import { BINDING_LENGTH, BINDING_VERTEX_BUFFER, applyBindings, applyPipeline, draw } from "../../src/gpu/draw";
import {
	voidCaptureBackend, voidCaptureGrab, voidCapturePixel, voidCaptureEnvInt, voidCaptureExit,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

export function greenFs(_input: PostInput): Vec4f { return vec4f(0.0, 1.0, 0.0, 1.0); }
export function redFs(_input: PostInput): Vec4f { return vec4f(1.0, 0.0, 0.0, 1.0); }
shaderProgram(greenProgram, fullscreenVs, greenFs);
shaderProgram(redProgram, fullscreenVs, redFs);

const WIDTH: int32 = 320;
const HEIGHT: int32 = 240;
const BLACK: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const MOST_WAITS: int32 = 600;
// 1 gives the green pipeline the red one's ticket, which draws red where the backend keeps what a
// ticket compiled.
const control: int32 = voidCaptureEnvInt("VOID_ASKED_CONTROL", 0);
const cache: PipelineCache = PipelineCache.empty();
let triangle: uint32 = 0;
let waited: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL asked pipelines: ${message}`);
	voidCaptureExit(1);
}

function standing(program: int32): PipelineStanding {
	return pipelineAhead(cache, program, programLayout(program), false, screenState(), SWAPCHAIN_LAYOUT);
}

function init(): void {
	gfxSetup();
	triangle = makeScreenTriangle();
}

function frame(): void {
	const green = standing(greenProgram);
	const red = standing(redProgram);
	startAskedPipelines();
	const waits: boolean = green == PipelineStanding.Waits || red == PipelineStanding.Waits;
	beginScreenPass(BLACK);
	if (!waits) {
		if (control == 1) { cache.entries[0].ticket = cache.entries[1].ticket; }
		applyPipeline(pipelineFor(
			cache, greenProgram, programLayout(greenProgram), false, screenState(), SWAPCHAIN_LAYOUT));
		let bindings: Vec<uint32> = new Array(BINDING_LENGTH);
		bindings[BINDING_VERTEX_BUFFER] = triangle;
		applyBindings(bindings);
		draw(0, 3, 1);
	}
	endPass();
	commit();
	if (waits) {
		waited++;
		if (waited > MOST_WAITS) { fail(`a pipeline still waits after ${waited} frames`); }
		return;
	}
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	const rgb: int64 = voidCapturePixel(0, WIDTH / 2, HEIGHT / 2) >> 8;
	if (rgb != 0x00FF00) { fail(`the frame is ${rgb.toString(16)}, not green`); }
	if (standing(greenProgram) != PipelineStanding.Made) { fail("the drawn pipeline is not in the cache"); }
	console.log(`PASS asked pipelines on ${voidCaptureBackend()}: ready after ${waited} frames, drawn green`);
	voidCaptureExit(0);
}

voidRunConfigured(WIDTH, HEIGHT, 1, 0, init, frame);
