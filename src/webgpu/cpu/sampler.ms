import { GPUSampler, GPUSamplerDescriptor } from "../types.ms";
import { put, vacate } from "../pool.ms";

export let samplers: Vec<GPUSamplerDescriptor> = [{}];

export function createSampler(id: uint32, descriptor: GPUSamplerDescriptor): void {
	put(samplers, id, descriptor);
}

export function destroySampler(sampler: GPUSampler): void {
	vacate(samplers, sampler.id);
}
