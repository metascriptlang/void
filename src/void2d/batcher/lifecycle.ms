import { doorValid, doorContextGeneration, doorFrameIndex } from "../../gpu/doorGpu.ms";
import { contextCount, setContextIssuedHook } from "../displayList";
import { INITIAL_BUFFER_BYTES } from "../coverage";
import { frame } from "./frame";
import { fail } from "./command";
import { releaseRetiredBuffers, forgetBuffers, ensureVertexBuffer } from "./buffers";
import { makeDeviceResources, forgetPipelines, forgetDeviceResources } from "./deviceResources";
import { forgetPageImages, startPageUploads } from "./glyphPages";
import { reserveContext, forgetContexts } from "./contexts";
import { reserveList, forgetLists } from "./lists";

when (voidProfiler) {
	import { clockNow } from "../../platform/clockNow";
	import {
		DOOR_STAT_DRAWS, DOOR_STAT_PIPELINES, DOOR_STAT_PASSES, DOOR_STAT_BUFFER_BYTES,
		DOOR_STAT_IMAGE_BYTES, doorFrameStat,
	} from "../../gpu/doorGpu.ms";
	import {
		frameClock, profileBegin, VOID2D_COUNTER_SLOTS, COUNTER_DRAWS, COUNTER_UI_INSTANCES,
		COUNTER_SPRITE_INSTANCES, COUNTER_UPLOAD_BYTES, COUNTER_UPLOADS, COUNTER_COVERED_PIXELS,
		COUNTER_TARGET_PIXELS, COUNTER_OPAQUE_PIXELS, COUNTER_FRAME_PIXELS,
	} from "../frameClock";
	import { covered, coveredInt } from "./covered";
}

// The device frame a void2d frame opened in: a bracket that finds the device past it means a
// frame was submitted without void2dFrameEnd.
let frameOpenedAt: uint32 = 0;
let frameEndMissingReported: boolean = false;
let generation: int32 = 0;

export function void2dFailPendingTargets(): never {
	fail("void2d: end2d with render-target commands pending; call flushTargets first");
}

function makeContextResources(): void {
	ensureVertexBuffer(INITIAL_BUFFER_BYTES);
	makeDeviceResources();
	generation = doorContextGeneration();
}

export function void2dSetup(): void {
	setContextIssuedHook(reserveIssued);
	reserveIssued(contextCount() - 1);
	if (generation != 0) { forgetContextResources(); }
	makeContextResources();
}

export function void2dFrameBegin(): void {
	if (frame.open) {
		if (!frameEndMissingReported && doorValid() != 0 && doorFrameIndex() != frameOpenedAt) {
			frameEndMissingReported = true;
			console.error(
				"void2d: a frame was submitted without void2dFrameEnd - is it being called after " +
				"the submit? until it is, the glyph atlas will not upload and retired resources " +
				"will not be freed",
			);
		}
		return;
	}
	frame.open = true;
	frameOpenedAt = doorValid() != 0 ? doorFrameIndex() : 0;
	when (voidProfiler) {
		profileBegin();
		covered.uiInstances = 0;
		covered.spriteInstances = 0;
		covered.swapchain = 0.0;
		covered.targets = 0.0;
		covered.opaque = 0.0;
		covered.swapchainPixels = 0;
	}
	adoptContext();
	releaseRetiredBuffers();
	frame.draws = 0;
	frame.uploads = 0;
	frame.uploadBytes = 0;
	frame.vertexBytes = 0;
	frame.indexBytes = 0;
	startPageUploads();
}

// Whether a frame was seen submitted without void2dFrameEnd (reported once, on the console).
export function void2dFrameEndMissed(): boolean {
	return frameEndMissingReported;
}

export function void2dFrameEnd(): void {
	frame.open = false;
	frame.serial++;
	when (voidProfiler) {
		let counters: int32[9] = [0, 0, 0, 0, 0, 0, 0, 0, 0];
		counters[COUNTER_DRAWS] = frame.draws;
		counters[COUNTER_UI_INSTANCES] = covered.uiInstances;
		counters[COUNTER_SPRITE_INSTANCES] = covered.spriteInstances;
		counters[COUNTER_UPLOAD_BYTES] = frame.uploadBytes;
		counters[COUNTER_UPLOADS] = frame.uploads;
		counters[COUNTER_COVERED_PIXELS] = coveredInt(covered.swapchain);
		counters[COUNTER_TARGET_PIXELS] = coveredInt(covered.targets);
		counters[COUNTER_OPAQUE_PIXELS] = coveredInt(covered.opaque);
		counters[COUNTER_FRAME_PIXELS] = covered.swapchainPixels;
		const valid: boolean = doorValid() != 0;
		frameClock.commit(clockNow(), frame.serial, counters[0..VOID2D_COUNTER_SLOTS], {
			valid,
			draws: valid ? doorFrameStat(DOOR_STAT_DRAWS) : 0,
			pipelines: valid ? doorFrameStat(DOOR_STAT_PIPELINES) : 0,
			passes: valid ? doorFrameStat(DOOR_STAT_PASSES) : 0,
			bufferBytes: valid ? doorFrameStat(DOOR_STAT_BUFFER_BYTES) : 0,
			imageBytes: valid ? doorFrameStat(DOOR_STAT_IMAGE_BYTES) : 0,
		});
	}
}

function reserveIssued(id: int32): void {
	reserveContext(id);
	reserveList(id);
}

function forgetContextResources(): void {
	forgetBuffers();
	forgetPipelines();
	forgetPageImages();
	forgetLists();
	forgetContexts();
}

function adoptContext(): void {
	if (generation == 0) { return; }
	if (doorValid() == 0) {
		forgetContextResources();
		forgetDeviceResources();
		generation = 0;
		return;
	}
	if (doorContextGeneration() == generation) { return; }
	forgetContextResources();
	makeContextResources();
}
