import * as backend from "./backend";
import { GPUDevice, GPUSampler, GPUSamplerDescriptor } from "../types.ms";
import { checkedSampler } from "../validate.ms";
import { alive, allocate, free, samplerRecords, store } from "../pool.ms";
import { onDeviceThread, useDevice } from "./deviceThread";

@inline export function createSampler(
	this self: GPUDevice,
	descriptor: GPUSamplerDescriptor,
): GPUSampler {
	useDevice("GPUDevice.createSampler");
	defer backend.endUse();
	checkedSampler(descriptor);
	const id = allocate(samplerRecords);
	store(samplerRecords, { id: id, comparison: descriptor.compare != null });
	backend.createSampler(id, descriptor);
	return { id: id };
}

@inline export function destroy(this self: GPUSampler): void {
	useDevice("GPUSampler.destroy");
	defer backend.endUse();
	backend.destroySampler(self);
	free(samplerRecords, self.id);
}

@inline export function isAlive(this self: GPUSampler): boolean {
	onDeviceThread("GPUSampler.isAlive");
	return samplerRecords.alive(self.id);
}
