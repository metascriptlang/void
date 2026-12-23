import * as resources from "../resources";
import { GPUSampler, GPUSamplerDescriptor } from "../../types.ms";
import { natives, ran } from "./device";

export function createSampler(id: uint32, descriptor: GPUSamplerDescriptor): void {
	ran("createSampler", resources.createSampler(natives, id, descriptor));
}

export function destroySampler(sampler: GPUSampler): void {
	resources.destroySampler(natives, sampler.id);
}
