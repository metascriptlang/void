import {
	vulkanCommandsFree,
	vulkanFenceDestroy,
	vulkanFenceStatus,
	vulkanFencesWait,
	vulkanFramebufferDestroy,
} from "../vulkan.h";
import { VULKAN_NOT_READY, VULKAN_OK } from "../status";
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

export function waitThrough(ref q: CommandQueue, serial: uint64): int32 {
	if (serial <= q.completed) { return VULKAN_OK; }
	let fences: Vec<uint64> = [];
	let count = 0;
	while (count < q.submissions.length && q.submissions[count].serial <= serial) {
		fences.push(q.submissions[count].fence);
		count++;
	}
	if (count == 0) { return VULKAN_OK; }
	const code = vulkanFencesWait(fences[0], count as uint32);
	if (code != VULKAN_OK) { return code; }
	retired(q, count);
	return VULKAN_OK;
}

export function queueWait(ref q: CommandQueue, serial: uint64): int32 {
	if (serial > q.submitted) { stop(`vulkan: vulkanWaitSerial ${serial} is past the last submission ${q.submitted}`); }
	return waitThrough(q, serial);
}

export function queueCompleted(ref q: CommandQueue, ref serial: uint64): int32 {
	let done = 0;
	let code = VULKAN_OK;
	while (done < q.submissions.length) {
		const status = vulkanFenceStatus(q.submissions[done].fence);
		if (status == VULKAN_NOT_READY) { break; }
		if (status != VULKAN_OK) {
			code = status;
			break;
		}
		done++;
	}
	retired(q, done);
	serial = q.completed;
	return code;
}
