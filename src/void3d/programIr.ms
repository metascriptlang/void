import { shaderModuleDescriptor, programSourceOrAbsent } from "../shader/descriptor";
import { linkedProgram } from "../shader/link";
import { ShaderTarget } from "../shader/layout";
import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";
import { stop } from "../gpu/stop";
import { PROGRAM_IR_ROWS } from "./programIrRows.ms";
import { programEffects } from "./programEffects";
import { programStageText } from "./programStages";

// Program `index` of programKeys.txt, linked and printed for `target` from its stage IR, with the
// features `added` beside the row's own.
export function programModuleFor(
	index: int32,
	target: ShaderTarget,
	added: string[] = [],
): GPUShaderModuleDescriptor {
	if (index < 0 || index >= (PROGRAM_IR_ROWS.length as int32)) {
		stop("no keyed program at index " + String(index));
	}
	const columns = PROGRAM_IR_ROWS[index].split(" ");
	if (columns.length != 6) { stop("program row " + String(index) + " has " + String(columns.length) + " columns"); }
	const features = (columns[4] == "-" ? [] : columns[4].split(":")).concat(added);
	const linked = linkedProgram(
		programStageText(columns[1], columns[2]),
		programStageText(columns[1], columns[3]),
		features,
		programEffects(columns[1], columns[3], features),
	);
	if (!linked.ok) { stop("program " + columns[0] + ": " + linked.error); }
	const source = programSourceOrAbsent(linked.value, target, columns[5] == "VERTEX_STORAGE");
	if (!source.ok) { stop("program " + columns[0] + ": " + source.error); }
	if (source.value.refusal != "" && columns[5] != "VERTEX_STORAGE") {
		stop("program " + columns[0] + ": " + source.value.refusal);
	}
	return shaderModuleDescriptor(columns[0], source.value);
}

let built: Map<int32, GPUShaderModuleDescriptor> = new Map();

function webTarget(): ShaderTarget {
	when (webgpu) {
		return ShaderTarget.Wgsl;
	} else when (webgl2) {
		return ShaderTarget.Glsl300es;
	} else {
		stop("irProgramModule is the web arms' program source; this build has none");
	}
}

// The web arms' program source: each program is linked and printed at its first call, once.
export function irProgramModule(index: int32): GPUShaderModuleDescriptor {
	const held = built.get(index);
	if (held !== undefined) { return held; }
	const made = programModuleFor(index, webTarget());
	built.set(index, made);
	return made;
}
