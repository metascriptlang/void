import {
	MtlDeviceImpl,
	MtlQueueImpl,
	mtlDeviceFrom,
	mtlNewCommandQueue,
	mtlQueueNative,
	mtlReleaseDevice,
	mtlReleaseQueue,
	mtlUsesSharedStorage,
} from "./metal.h";

@compile("./metal.m");
@passL("-framework Metal");
@passL("-framework QuartzCore");
@passL("-framework Foundation");

export let device: Ptr<MtlDeviceImpl> = null as unknown as Ptr<MtlDeviceImpl>;
export let queue: Ptr<MtlQueueImpl> = null as unknown as Ptr<MtlQueueImpl>;
export let sharedStorage = true;

export function holdDevice(native: Ptr<void>): void {
	device = mtlDeviceFrom(native);
	queue = mtlNewCommandQueue(device);
	sharedStorage = mtlUsesSharedStorage(device) == 1;
}

export function releaseDevice(): void {
	mtlReleaseQueue(queue);
	mtlReleaseDevice(device);
}

export function nativeQueue(): Ptr<void> { return mtlQueueNative(queue); }
