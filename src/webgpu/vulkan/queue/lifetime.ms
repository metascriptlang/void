import {
	vulkanCommandPoolCreate,
	vulkanCommandPoolDestroy,
	vulkanFramebufferDestroy,
	vulkanRecordInto,
} from "../vulkan.h";
import { closeFrameTime } from "../frameTime";
import { VULKAN_OK } from "../status";
import { released } from "./completion";
import { frameReleased } from "./frames";
import { outsideOpened } from "./recording";
import { CommandQueue, closedQueue } from "./state";

export function openQueue(ref q: CommandQueue): int32 {
	let pool: uint64 = 0;
	const made = vulkanCommandPoolCreate(pool);
	if (made != VULKAN_OK) { return made; }
	q.pool = pool;
	return outsideOpened(q);
}

export function closeQueue(ref q: CommandQueue): void {
	for (const submission of q.submissions) { released(q, submission); }
	for (const framebuffer of q.framebuffers) { vulkanFramebufferDestroy(framebuffer); }
	for (const frame of q.frames) { frameReleased(frame); }
	closeFrameTime(q.time);
	if (q.pool != 0) { vulkanCommandPoolDestroy(q.pool); }
	q = closedQueue();
	vulkanRecordInto(0, 0);
}
