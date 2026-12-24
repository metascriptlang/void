import {
	GPUNativeEnvironment,
	destroy,
	frameIndex,
	getAdapterInfo,
	requestDevice,
} from "../../webgpu/device.ms";
import { GPUDevice } from "../../webgpu/types.ms";

export let device: GPUDevice = { id: 0, queue: { id: 0 } };

let generation: int32 = 1;
let everSetUp = false;

export function openDevice(environment: GPUNativeEnvironment): void {
	device = requestDevice(environment);
}

export function closeDevice(): void {
	device.destroy();
	device = { id: 0, queue: { id: 0 } };
}

export function countGeneration(): void {
	if (everSetUp) { generation++; }
	everSetUp = true;
}

export function doorDevice(): GPUDevice { return device; }

export function doorValid(): int32 { return device.id != 0 ? 1 : 0; }

export function doorContextGeneration(): int32 { return generation; }

export function doorFrameIndex(): uint32 { return device.frameIndex(); }

export function doorBackendName(): string { return device.getAdapterInfo().backend; }
export function doorDeviceName(): string { return device.getAdapterInfo().device; }
export function doorOriginTopLeft(): int32 { return device.getAdapterInfo().originTopLeft ? 1 : 0; }
