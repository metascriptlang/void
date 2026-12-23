import { swapchainRest } from "../conv";
import {
	framing,
	held,
	queueEndFrame,
	queuePassEnded,
	queueScreen,
	queueSubmit,
	queueWait,
	recordingSerial,
} from "../queue";
import { ResourceError, checked } from "../status";
import { acquireTexture, endPass, endPassKeepingSampled } from "../tracker";
import { flush } from "./barriers";
import { collect } from "./retire";
import { VulkanResources } from "./state";

export function settle(ref r: VulkanResources): void {
	endPassKeepingSampled(r.tracker);
	if (r.acquired != 0) {
		acquireTexture(r.tracker, r.acquired, swapchainRest());
		r.acquired = 0;
	}
}

function recorded(ref r: VulkanResources): Result<void, ResourceError> {
	settle(r);
	endPass(r.tracker);
	return flush(r);
}

function submittedAt(ref r: VulkanResources, serial: uint64): uint64 {
	if (serial == r.submitted) { return serial; }
	r.submitted = serial;
	return serial;
}

export function submit(ref r: VulkanResources): Result<uint64, ResourceError> {
	try recorded(r);
	let serial: uint64 = 0;
	try checked(queueSubmit(r.commandQueue, serial));
	return Result.ok(submittedAt(r, serial));
}

// Inside a frame the caller's submit rides the frame's next submit, as Impeller hands the onscreen
// command buffer to the swapchain's Present (khr_swapchain_impl_vk.cc:417-494 @6c7c938).
export function callerSubmit(ref r: VulkanResources): Result<uint64, ResourceError> {
	if (!framing(r.commandQueue)) { return submit(r); }
	try recorded(r);
	try checked(held(r.commandQueue));
	return Result.ok(recordingSerial(r.commandQueue));
}

export function passEnded(ref r: VulkanResources): Result<void, ResourceError> {
	let serial: uint64 = 0;
	try checked(queuePassEnded(r.commandQueue, serial));
	submittedAt(r, serial);
	return Result.ok(null);
}

export function screenPass(ref r: VulkanResources): Result<void, ResourceError> {
	let serial: uint64 = 0;
	try checked(queueScreen(r.commandQueue, serial));
	submittedAt(r, serial);
	return Result.ok(null);
}

export function closeFrame(ref r: VulkanResources, present: uint64): Result<uint64, ResourceError> {
	try recorded(r);
	let serial: uint64 = 0;
	try checked(queueEndFrame(r.commandQueue, present, serial));
	return Result.ok(submittedAt(r, serial));
}

export function wait(ref r: VulkanResources, serial: uint64): Result<uint64, ResourceError> {
	try checked(queueWait(r.commandQueue, serial));
	return collect(r);
}
