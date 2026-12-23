import * as backend from "./backend";
import { GPUDevice, GPUShaderModule, GPUShaderModuleDescriptor, bindingKind } from "../types.ms";
import { cachedLimits, checkedShaderModule, groupOfKind } from "../validate.ms";
import { ShaderRecord, allocate, free, shaderRecords, store } from "../pool.ms";
import { useDevice } from "./deviceThread";

@inline export function createShaderModule(
	this self: GPUDevice,
	descriptor: GPUShaderModuleDescriptor,
): GPUShaderModule {
	useDevice("GPUDevice.createShaderModule");
	defer backend.endUse();
	checkedShaderModule(descriptor, cachedLimits());
	const id = allocate(shaderRecords);
	let record: ShaderRecord = {
		id: id,
		compute: descriptor.computeCode != "" || descriptor.computeBytecode.length > 0,
		readsInstanceIndex: descriptor.readsInstanceIndex,
		readsVertexIndex: descriptor.readsVertexIndex,
		attributes: descriptor.attributes,
	};
	for (let i = 0; i < descriptor.bindings.length; i++) {
		const kind = descriptor.bindings[i].kind;
		if (kind == null) { continue; }
		record.bindings[record.bindingCount] = {
			binding: descriptor.bindings[i].binding,
			kind: bindingKind(kind, shaderRecords.core.backend),
			size: descriptor.bindings[i].size,
			sampleType: descriptor.bindings[i].sampleType,
			samplerType: descriptor.bindings[i].samplerType,
			storageFormat: descriptor.bindings[i].storageFormat,
		};
		record.bindingCount += 1;
		record.groups |= 1 << groupOfKind(record.bindings[record.bindingCount - 1].kind);
	}
	store(shaderRecords, record);
	backend.createShaderModule(id, descriptor);
	return { id: id };
}

@inline export function destroy(this self: GPUShaderModule): void {
	useDevice("GPUShaderModule.destroy");
	defer backend.endUse();
	backend.destroyShaderModule(self);
	free(shaderRecords, self.id);
}
