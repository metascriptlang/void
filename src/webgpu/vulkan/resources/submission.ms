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
import { ResourceError } from "../status";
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

export function submit(ref r: VulkanResources): Result<uint64, ResourceError> {
	try recorded(r);
	return queueSubmit(r.commandQueue);
}

// Inside a frame the caller's submit rides the frame's next submit, as Impeller hands the onscreen
// command buffer to the swapchain's Present (khr_swapchain_impl_vk.cc:417-494 @6c7c938).
export function callerSubmit(ref r: VulkanResources): Result<uint64, ResourceError> {
	if (!framing(r.commandQueue)) { return submit(r); }
	try recorded(r);
	try held(r.commandQueue);
	return Result.ok(recordingSerial(r.commandQueue));
}

export function passEnded(ref r: VulkanResources): Result<void, ResourceError> {
	return queuePassEnded(r.commandQueue);
}

export function screenPass(ref r: VulkanResources): Result<void, ResourceError> {
	return queueScreen(r.commandQueue);
}

export function closeFrame(ref r: VulkanResources, present: uint64): Result<uint64, ResourceError> {
	try recorded(r);
	return queueEndFrame(r.commandQueue, present);
}

export function wait(ref r: VulkanResources, serial: uint64): Result<uint64, ResourceError> {
	try queueWait(r.commandQueue, serial);
	return collect(r);
}
