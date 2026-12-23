import { GPUSampler, GPUSamplerDescriptor } from "../../types.ms";
import * as descriptor from "../descriptor.ms";
import { descriptors, opened, ran } from "./device.ms";

export function createSampler(id: uint32, samplerDescriptor: GPUSamplerDescriptor): void {
	opened("createSampler");
	ran("createSampler", descriptor.createSampler(descriptors, id, samplerDescriptor));
}

export function destroySampler(sampler: GPUSampler): void {
	descriptor.destroySampler(descriptors, sampler.id);
}

export function samplerDescriptor(sampler: GPUSampler): uint64 {
	return descriptors.samplerHandle(sampler.id);
}
