import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";
import { PROGRAM_IR_ROWS } from "../void3d/programIrRows.ms";
import { stockModule } from "./stockModule";

export function programNamed(name: string): GPUShaderModuleDescriptor {
	const at = PROGRAM_IR_ROWS.findIndex((row) => row.startsWith(name + " "));
	if (at < 0) {
		console.error("no keyed program named " + name);
		unreachable;
	}
	return stockModule(at as int32);
}
