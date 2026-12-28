import { GPURenderPassEncoder, GPU_MAX_VERTEX_BUFFERS } from "../../webgpu/types.ms";
import { DOOR_BINDING_LENGTH } from "../doorWords.ms";
import { stop } from "../stop";
import { DOOR_MAX_COLOR_ATTACHMENTS, DOOR_VIEW_SLOTS } from "./slots";
import { BufferId, ImageViewId, NO_VIEW } from "../handles";

export const PASS_VIEW_SLOTS: int32 = 5;

export enum PassState {
	None,
	Target,
	Screen,
	Compute,
}

// A storage buffer bound to a render program's slot, as WebGPU's GPUBufferBinding: `size` 0 is the
// rest of the buffer past `offset`.
export struct DoorStorageBinding { buffer: BufferId; offset: int64; size: int64; }

// What the open pass holds from the last applyBindings: a word equal to its slot here is bound
// already. Anything that changes the pipeline or destroys a handle clears `valid`, so the next
// apply sets everything again and the device checks it.
struct AppliedBindings {
	valid: boolean;
	words: uint32[DOOR_BINDING_LENGTH];
	offsets: int32[GPU_MAX_VERTEX_BUFFERS];
	storage: DoorStorageBinding[DOOR_VIEW_SLOTS];
}

export let applied: AppliedBindings = { valid: false };

export let pass: GPURenderPassEncoder = { id: 0 };
export let currentPipeline: int32 = -1;
// The stencil reference the open pass has set: 0 at a pass's begin, as on every backend.
export let stencilReference: uint8 = 0;
export let openPass: PassState = PassState.None;
// A screen pass the window gave no image for: its draws are skipped, as sokol skips those of an
// invalid swapchain (sokol_gfx.h:27247-27310 @2e75443d).
export let screenDropped = false;
export const NO_PASS_VIEWS: ImageViewId[PASS_VIEW_SLOTS] = [
	NO_VIEW, NO_VIEW, NO_VIEW, NO_VIEW, NO_VIEW,
];
let passViews: ImageViewId[PASS_VIEW_SLOTS] = NO_PASS_VIEWS;
export let passWidth: int32 = 0;
export let passHeight: int32 = 0;

@inline export function forgetApplied(): void { applied.valid = false; }

export function forgetPipeline(): void { currentPipeline = -1; }

@inline export function usePipeline(index: int32): void { currentPipeline = index; }

@inline export function holdStencilReference(reference: uint8): void {
	stencilReference = reference;
}

function endCall(open: PassState): string {
	return open == PassState.Compute ? "endComputePass" : "endPass";
}

// Each refusal is "" for a call the open pass allows.
export function openPassRefusal(call: string, open: PassState): string {
	if (open == PassState.None) { return ""; }
	return `${call} with a pass already open; ${endCall(open)} ends it`;
}

export function renderCallRefusal(call: string, open: PassState): string {
	if (open != PassState.Compute) { return ""; }
	return `${call} inside a compute pass; endComputePass ends it`;
}

export function computeCallRefusal(call: string, open: PassState): string {
	if (open == PassState.Compute) { return ""; }
	if (open == PassState.None) {
		return `${call} with no compute pass open; beginComputePass opens one`;
	}
	return `${call} inside a render pass; ${endCall(open)} ends it before beginComputePass ` +
		"opens a compute pass";
}

@noinline export function stopOnOpenPass(call: string): void {
	const refusal = openPassRefusal(call, openPass);
	if (refusal != "") { stop(refusal); }
}

@noinline export function stopInComputePass(call: string): void {
	const refusal = renderCallRefusal(call, openPass);
	if (refusal != "") { stop(refusal); }
}

export function doorOpenComputePass(): void {
	stopOnOpenPass("beginComputePass");
	openPass = PassState.Compute;
	currentPipeline = -1;
}

export function doorRequireComputePass(call: string): void {
	const refusal = computeCallRefusal(call, openPass);
	if (refusal != "") { stop(refusal); }
}

export function doorCloseComputePass(): void {
	doorRequireComputePass("endComputePass");
	openPass = PassState.None;
	currentPipeline = -1;
}

export function openRenderPass(
	state: PassState, views: ImageViewId[PASS_VIEW_SLOTS], width: int32, height: int32,
): void {
	openPass = state;
	stencilReference = 0;
	passViews = views;
	passWidth = width;
	passHeight = height;
	screenDropped = state == PassState.Screen && width == 0;
	currentPipeline = -1;
}

export function drawInto(encoder: GPURenderPassEncoder): void { pass = encoder; }

export function closeRenderPass(): void {
	screenDropped = false;
	openPass = PassState.None;
	passViews = NO_PASS_VIEWS;
	currentPipeline = -1;
}

export function forgetPass(): void {
	pass = { id: 0 };
	closeRenderPass();
}

export function doorPassState(): int32 { return openPass as int32; }

export function doorPassAttachesView(view: ImageViewId): boolean {
	if (view == NO_VIEW || openPass != PassState.Target) { return false; }
	for (const attached of passViews) { if (attached == view) { return true; } }
	return false;
}

test "a pass names a view per color attachment and one for depth" {
	assert PASS_VIEW_SLOTS == DOOR_MAX_COLOR_ATTACHMENTS + 1;
}

test "the pass states stay the numbers the C layers use" {
	assert (PassState.None as int32) == 0;
	assert (PassState.Target as int32) == 1;
	assert (PassState.Screen as int32) == 2;
	assert (PassState.Compute as int32) == 3;
}
