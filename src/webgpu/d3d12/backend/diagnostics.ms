import { dx12InfoDrain } from "../d3d12.h";
import * as descriptor from "../descriptor.ms";
import { waitIdle } from "../frame.ms";
import { HeapKind } from "../memory.ms";
import {
	commanded,
	descriptors,
	device,
	drained,
	natives,
	opened,
	ring,
	stopOnFrame,
} from "./device.ms";

export function executedAllocator(): uint64 { return ring.executed; }

export function frameAllocator(slot: int32): uint64 { return ring.allocators[slot]; }

export function retiredCount(): int32 { return ring.retired.length as int32; }

export function submitFailed(): uint64 { return ring.submitFailed; }

export function drainDebugMessages(): uint64 {
	opened("drainDebugMessages");
	let count: uint64 = 0;
	commanded(dx12InfoDrain(device, count));
	return count;
}

export function idleSerial(): uint64 {
	opened("idleSerial");
	drained("idleSerial");
	const idle = waitIdle(ring, device);
	if (!idle.ok) { stopOnFrame("idleSerial", idle.error); }
	return idle.value;
}

export function descriptorStats(): descriptor.DescriptorStats { return descriptors.stats(); }

export function bufferHeapCount(): int32 { return natives.memory.heapCount(HeapKind.Buffers); }

export function textureHeapCount(): int32 { return natives.memory.heapCount(HeapKind.Textures); }
