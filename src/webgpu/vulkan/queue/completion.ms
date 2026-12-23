import {
	vulkanCommandsFree,
	vulkanFenceDestroy,
	vulkanFenceStatus,
	vulkanFencesWait,
	vulkanFramebufferDestroy,
} from "../vulkan.h";
import { ResourceError, VULKAN_NOT_READY, VULKAN_OK, checked, failure } from "../status";
import { stop } from "../../types.ms";
import { CommandQueue, Submission } from "./state";

export function released(q: CommandQueue, submission: Submission): void {
	if (submission.ownsFence) { vulkanFenceDestroy(submission.fence); }
	for (const commands of submission.buffers) { vulkanCommandsFree(q.pool, commands); }
	for (const framebuffer of submission.framebuffers) { vulkanFramebufferDestroy(framebuffer); }
}

function retired(ref q: CommandQueue, count: int32): void {
	if (count == 0) { return; }
	for (let i = 0; i < count; i++) {
		released(q, q.submissions[i]);
		q.completed = q.submissions[i].serial;
	}
	q.submissions.splice(0, count);
}

export function waitThrough(ref q: CommandQueue, serial: uint64): Result<void, ResourceError> {
	if (serial <= q.completed) { return Result.ok(null); }
	let fences: Vec<uint64> = [];
	for (let i = 0; i < q.submissions.length && q.submissions[i].serial <= serial; i++) {
		fences.push(q.submissions[i].fence);
	}
	if (fences.length == 0) { return Result.ok(null); }
	try checked(vulkanFencesWait(fences[0], fences.length as uint32));
	retired(q, fences.length);
	return Result.ok(null);
}

export function queueWait(ref q: CommandQueue, serial: uint64): Result<void, ResourceError> {
	if (serial > q.submitted) {
		stop(
			`vulkan: vulkanWaitSerial ${serial} is past the last submission ${q.submitted}`,
		);
	}
	return waitThrough(q, serial);
}

export function queueCompleted(ref q: CommandQueue): Result<uint64, ResourceError> {
	let done = 0;
	let status = VULKAN_OK;
	while (done < q.submissions.length && status == VULKAN_OK) {
		status = vulkanFenceStatus(q.submissions[done].fence);
		if (status == VULKAN_OK) { done++; }
	}
	retired(q, done);
	if (status != VULKAN_OK && status != VULKAN_NOT_READY) { return Result.err(failure(status)); }
	return Result.ok(q.completed);
}
