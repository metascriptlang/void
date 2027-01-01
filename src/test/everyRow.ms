// The test index draws any stock row: registers each from its files.

import { stockModule } from "./stockModule";
import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";
import { GPU3D_PROGRAM_TABLE_LENGTH } from "../void3d/programTableData.ms";

when (!voidCpu && !webgpu && !webgl2) {
	import { registerProgramRow } from "../void3d/gpu3d/programs";

	for (let row = 0; row < GPU3D_PROGRAM_TABLE_LENGTH; row++) {
		const at: int32 = row;
		registerProgramRow(at, (): GPUShaderModuleDescriptor => stockModule(at));
	}
}
