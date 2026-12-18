import { queueFrameBegin, queueFramesCreate } from "./queue";
import { FRAME_SLOTS, ResourceError, VulkanResources, checked, collect, closeFrame, submit } from "./resources";

@passC("-I../../../deps/vulkan-headers/include");

export const FRAMES_IN_FLIGHT: int32 = FRAME_SLOTS as int32;

export struct FrameRing {
	serials: Vec<uint64>;
	next: uint64;
}

export function newFrameRing(count: int32): FrameRing {
	let serials: Vec<uint64> = [];
	for (let i: int32 = 0; i < count; i++) { serials.push(0); }
	return { serials: serials, next: 0 };
}

export function slot(this ring: FrameRing): uint32 {
	return (ring.next % (ring.serials.length as uint64)) as uint32;
}

export function reuseSerial(this ring: FrameRing): uint64 {
	return ring.serials[ring.slot() as int32];
}

export function frameSubmitted(ref ring: FrameRing, serial: uint64): void {
	ring.serials[ring.slot() as int32] = serial;
	ring.next += 1;
}

export function openFrames(ref r: VulkanResources, count: int32): Result<FrameRing, ResourceError> {
	try checked(queueFramesCreate(r.commandQueue, count));
	return Result.ok(newFrameRing(count));
}

export function beginFrame(ref r: VulkanResources, ring: FrameRing): Result<uint32, ResourceError> {
	try submit(r);
	try checked(queueFrameBegin(r.commandQueue, ring.slot(), ring.reuseSerial()));
	try collect(r);
	return Result.ok(ring.slot());
}

export function endFrame(ref r: VulkanResources, ref ring: FrameRing, present: uint64): Result<uint64, ResourceError> {
	const serial = try closeFrame(r, present);
	frameSubmitted(ring, serial);
	return Result.ok(serial);
}
