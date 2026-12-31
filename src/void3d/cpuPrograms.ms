// void3d's programs in a CPU build (-d:voidCpu). Each is compiled as functions of its own, so only the
// rows of programKeys.txt named here are, and a scene that asks for another stops with the row's name.
import { glslIr, glslLinkedIr } from "../shader/emit";
import { cpuShaderModule } from "../shader/program/cpuModule";
import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";
import { programRow } from "./programRow";
import { litFs, litVs } from "./shader3d";
import { stop } from "./stop";

function litShaderModule(): GPUShaderModuleDescriptor {
	return cpuShaderModule("lit", glslIr(litVs), glslLinkedIr(litFs, litVs), []);
}

export function gpu3dShaderModule(index: int32): GPUShaderModuleDescriptor {
	const row = programRow(index);
	if (!row.ok) {
		stop(row.error);
	}
	return match (row.value.name) {
		"lit" => litShaderModule(),
		_ => stop(`program ${row.value.name}, which a CPU build (-d:voidCpu) does not hold`),
	};
}
