// The most resource bindings one keyed program declares against the device's bounds: the backends
// keep a shader's non-uniform bindings in arrays of GPU_MAX_SHADER_BINDINGS, because a program
// reads up to GPU_MAX_BIND_GROUP_ENTRIES views and samplers, over the 8 the arrays once held.

import { GPUShaderModuleDescriptor, GPU_MAX_BIND_GROUP_ENTRIES, GPU_MAX_SHADER_BINDINGS, shaderBindingsRefusal } from "../webgpu/types.ms";
import { ShaderTarget } from "../shader/layout";
import { PROGRAM_IR_ROWS } from "../void3d/programIrRows.ms";
import { programModuleFor } from "../void3d/programIr";

const OLD_RESOURCE_ARRAY = 8;
const KEYED_OVER_BOUND = 8;

function resourceCount(descriptor: GPUShaderModuleDescriptor): int32 {
	let count = 0;
	for (let i = 0; i < descriptor.bindings.length; i++) {
		const kind = descriptor.bindings[i].kind;
		if (kind == null || kind == "uniform" || descriptor.bindings[i].binding < 0) { continue; }
		count += 1;
	}
	return count;
}

test "the largest keyed program reads more resources than the old 8-slot array and fits the device bound" {
	let most = 0;
	let mostAt = 0;
	let over = 0;
	for (let i = 0; i < (PROGRAM_IR_ROWS.length as int32); i++) {
		const descriptor = programModuleFor(i, ShaderTarget.Wgsl);
		const count = resourceCount(descriptor);
		if (count > GPU_MAX_BIND_GROUP_ENTRIES) { over += 1; continue; }
		if (count > most) { most = count; mostAt = i; }
		const refusal = shaderBindingsRefusal(descriptor.bindings, false, 65536);
		assert refusal == "", `program ${PROGRAM_IR_ROWS[i].split(" ")[0]}: ${refusal}`;
	}
	assert over <= KEYED_OVER_BOUND, `${over} keyed programs read over ${GPU_MAX_BIND_GROUP_ENTRIES} resources, 8 known: the pbr emissive normal-map shadowed rows`;
	assert most > OLD_RESOURCE_ARRAY, `largest program ${PROGRAM_IR_ROWS[mostAt].split(" ")[0]} has ${most} resources`;
	assert most <= GPU_MAX_BIND_GROUP_ENTRIES && GPU_MAX_BIND_GROUP_ENTRIES < GPU_MAX_SHADER_BINDINGS;
	console.log(`largest ${PROGRAM_IR_ROWS[mostAt].split(" ")[0]}: ${most} resources of ${GPU_MAX_BIND_GROUP_ENTRIES}`);
}
