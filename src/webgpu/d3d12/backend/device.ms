import {
	dx12DeviceCreate,
	dx12QueueCreate,
	dx12Release,
	dx12RemovedReason,
	dx12SetName,
} from "../dx12.h";
import * as descriptor from "../descriptor.ms";
import {
	DX12_OK,
	FRAMES_IN_FLIGHT,
	FrameRing,
	NativeError,
	closeFrames,
	closedFrames,
	drainSubmits,
	openFrames,
	stop,
	stopOnNative,
} from "../frame.ms";
import * as resources from "../resources.ms";

export let device: uint64 = 0;
export let adapter: uint64 = 0;
export let queue: uint64 = 0;
export let ring: FrameRing = closedFrames();
export let natives: resources.Resources = resources.closedResources();
export let descriptors: descriptor.Descriptors = descriptor.closedDescriptors();
export let removed = false;

export function opened(call: string): void {
	if (device == 0) { stop(`${call} before requestDevice opened the D3D12 device`); }
}

@inline export function commanded(code: int32): void {
	if (code != DX12_OK) { stopOnNative(); }
}

@noinline export function stopOnFrame(call: string, error: NativeError): never {
	match (error) {
		NativeError.DeviceRemoved => stop(
			`${call} lost the device, removed for 0x${(removedReason() as uint32).toString(16)}; ` +
				"only a removal found by a submit, a present or the wait between frames recovers",
		),
		NativeError.OutOfMemory => stop(`${call} ran out of memory`),
	};
}

@inline export function ran(call: string, result: Result<void, NativeError>): void {
	if (!result.ok) { stopOnFrame(call, result.error); }
}

export function removedReason(): int32 {
	opened("removedReason");
	let reason: int32 = 0;
	commanded(dx12RemovedReason(device, reason));
	if (reason != 0) { noteRemoved(); }
	return reason;
}

export function openDevice(warp: boolean, debug: boolean): void {
	let made: uint64 = 0;
	let chosen: uint64 = 0;
	commanded(dx12DeviceCreate(warp ? 1 : 0, debug ? 1 : 0, made, chosen));
	device = made;
	adapter = chosen;
	removed = false;
	let direct: uint64 = 0;
	commanded(dx12QueueCreate(device, direct));
	queue = direct;
	const frames = openFrames(device, queue, FRAMES_IN_FLIGHT);
	if (!frames.ok) { stopOnFrame("requestDevice", frames.error); }
	ring = frames.value;
	natives = resources.openResources(device, FRAMES_IN_FLIGHT);
	const heaps = descriptor.openDescriptors(device);
	if (!heaps.ok) { stopOnFrame("requestDevice", heaps.error); }
	descriptors = heaps.value;
}

export function closeStores(): void {
	const closed = closeFrames(ring, device);
	ring = closedFrames();
	if (!closed.ok && !(removed && closed.error == NativeError.DeviceRemoved)) {
		stopOnFrame("destroy", closed.error);
	}
	resources.closeResources(natives);
	descriptor.closeDescriptors(descriptors);
}

export function releaseDevice(): void {
	dx12Release(queue);
	dx12Release(device);
	dx12Release(adapter);
	queue = 0;
	device = 0;
	adapter = 0;
}

export function drained(call: string): void {
	const settled = drainSubmits();
	if (settled.ok) { return; }
	if (settled.error != NativeError.DeviceRemoved) { stopOnFrame(call, settled.error); }
	noteRemoved();
}

export function noteRemoved(): void { removed = true; }

export function setLabel(object: uint64, label: string | null): void {
	if (label === null) { return; }
	commanded(dx12SetName(object, label));
}
