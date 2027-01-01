// Every row of programKeys.txt has a program in a CPU build, and takes its attributes where the row's
// own module declares them.
import "../../src/test/everyRow";
import { gpu3dShaderModule } from "../../src/void3d/cpuPrograms";
import { PROGRAM_IR_ROWS } from "../../src/void3d/programIrRows.ms";

let wrong = 0;
for (let i = 0; i < PROGRAM_IR_ROWS.length; i++) {
	const module = gpu3dShaderModule(i as int32);
	let declared = 0;
	for (const attribute of module.attributes) {
		declared += attribute.baseType != null ? 1 : 0;
	}
	if (declared != module.cpu.inputs.length) {
		wrong += 1;
		console.log(
			`FAIL CPU programs: ${PROGRAM_IR_ROWS[i]} declares ${declared} attributes, ` +
				`and its program takes ${module.cpu.inputs.length}`,
		);
	}
}
if (wrong == 0) {
	console.log(`PASS CPU programs: ${PROGRAM_IR_ROWS.length} rows`);
}
