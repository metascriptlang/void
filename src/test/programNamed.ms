import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";
import { PROGRAM_IR_ROWS } from "../void3d/programIrRows.ms";
import { gpu3dShaderModule } from "../void3d/programModules.ms";

export function programNamed(name: string): GPUShaderModuleDescriptor {
	const at = PROGRAM_IR_ROWS.findIndex((row) => row.startsWith(name + " "));
	if (at < 0) {
		console.error("no keyed program named " + name);
		unreachable;
	}
	return gpu3dShaderModule(at as int32);
}
