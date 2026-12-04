import { GPUShaderModuleDescriptor, GPUSupportedLimits, GPU_MAX_BIND_GROUP_ENTRIES, GPU_MAX_SHADER_BINDINGS, shaderBindingsRefusal, shaderStageRefusal } from "../webgpu/types.ms";
import { ShaderTarget } from "../shader/layout";
import { PROGRAM_IR_ROWS } from "../void3d/programIrRows.ms";
import { programModuleFor } from "../void3d/programIr";

const OLD_RESOURCE_ARRAY = 8;

function webgpuDefaultLimits(): GPUSupportedLimits {
	return {
		maxSampledTexturesPerShaderStage: 16,
		maxSamplersPerShaderStage: 16,
		maxStorageBuffersPerShaderStage: 8,
		maxStorageBuffersInVertexStage: 8,
		maxStorageTexturesPerShaderStage: 4,
	};
}

function resourceCount(descriptor: GPUShaderModuleDescriptor): int32 {
	let count = 0;
	for (let i = 0; i < descriptor.bindings.length; i++) {
		const kind = descriptor.bindings[i].kind;
		if (kind == null || kind == "uniform" || descriptor.bindings[i].binding < 0) { continue; }
		count += 1;
	}
	return count;
}

test "no keyed program is refused for its resource count under WebGPU's per-stage defaults" {
	let most = 0;
	let mostAt = 0;
	const limits = webgpuDefaultLimits();
	for (let i = 0; i < (PROGRAM_IR_ROWS.length as int32); i++) {
		const descriptor = programModuleFor(i, ShaderTarget.Wgsl);
		const count = resourceCount(descriptor);
		if (count > most) { most = count; mostAt = i; }
		const name = PROGRAM_IR_ROWS[i].split(" ")[0];
		const refusal = shaderBindingsRefusal(descriptor.bindings, false, 65536);
		assert refusal == "", `program ${name}: ${refusal}`;
		const stage = shaderStageRefusal(descriptor.bindings, false, limits);
		assert stage == "", `program ${name}: ${stage}`;
	}
	assert most > 16, `largest program ${PROGRAM_IR_ROWS[mostAt].split(" ")[0]} has ${most} resources`;
	assert most > OLD_RESOURCE_ARRAY && most <= GPU_MAX_BIND_GROUP_ENTRIES && GPU_MAX_BIND_GROUP_ENTRIES < GPU_MAX_SHADER_BINDINGS;
	console.log(`largest ${PROGRAM_IR_ROWS[mostAt].split(" ")[0]}: ${most} resources of ${GPU_MAX_BIND_GROUP_ENTRIES}`);
}
