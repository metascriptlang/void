import {
	GPUShaderAttribute,
	GPUShaderBinding,
	GPUShaderModuleDescriptor,
} from "../webgpu/types.ms";
import { shaderBytecodeFromBase64 } from "./dxbc.ms";

export const ROW_READS_VERTEX_INDEX: int32 = 1;
export const ROW_READS_INSTANCE_INDEX: int32 = 2;
export const ROW_ABSENT: int32 = -1;

// Program `index` of a generated table, so hundreds of programs compile as data and one function
// (tools/irPrograms.ms tableSource). A row is the vertex and fragment positions in `texts`, the
// same in `blobs`, ROW_READS_*, then a count and positions in `bindings`, and the same in
// `attributes`.
export function tableDescriptor(
	index: int32,
	entryPoint: string,
	labels: Readonly<Span<string>>,
	texts: Readonly<Span<string>>,
	blobs: Readonly<Span<string>>,
	bindings: Readonly<Span<GPUShaderBinding>>,
	attributes: Readonly<Span<GPUShaderAttribute>>,
	starts: Readonly<Span<int32>>,
	rows: Readonly<Span<int32>>,
): GPUShaderModuleDescriptor {
	if (index < 0 || index >= (labels.length as int32)) {
		console.error(`no generated shader program at index ${index}`);
		unreachable;
	}
	let at: int32 = starts[index];
	let out: GPUShaderModuleDescriptor = {
		label: labels[index],
		vertexEntryPoint: entryPoint,
		fragmentEntryPoint: entryPoint,
		readsVertexIndex: (rows[at + 4] & ROW_READS_VERTEX_INDEX) != 0,
		readsInstanceIndex: (rows[at + 4] & ROW_READS_INSTANCE_INDEX) != 0,
	};
	if (rows[at] != ROW_ABSENT) { out.vertexCode = texts[rows[at]]; }
	if (rows[at + 1] != ROW_ABSENT) { out.fragmentCode = texts[rows[at + 1]]; }
	if (rows[at + 2] != ROW_ABSENT) {
		out.vertexBytecode = shaderBytecodeFromBase64(blobs[rows[at + 2]]);
	}
	if (rows[at + 3] != ROW_ABSENT) {
		out.fragmentBytecode = shaderBytecodeFromBase64(blobs[rows[at + 3]]);
	}
	at += 5;
	const bindingCount: int32 = rows[at];
	for (let i = 0; i < bindingCount; i++) { out.bindings.push(bindings[rows[at + 1 + i]]); }
	at += 1 + bindingCount;
	const attributeCount: int32 = rows[at];
	for (let i = 0; i < attributeCount; i++) { out.attributes[i] = attributes[rows[at + 1 + i]]; }
	return out;
}

// What the door is asked about program `index` of a table that holds no stage: its bindings, as
// one of the distinct sets of distinct bindings (tools/irPrograms.ms slotsArm).
export function slotDescriptor(
	index: int32,
	bindings: Readonly<Span<GPUShaderBinding>>,
	sets: Readonly<Span<uint8>>,
	starts: Readonly<Span<uint16>>,
	rows: Readonly<Span<uint16>>,
): GPUShaderModuleDescriptor {
	if (index < 0 || index >= (rows.length as int32)) {
		console.error(`no generated shader program at index ${index}`);
		unreachable;
	}
	let out: GPUShaderModuleDescriptor = { label: "" };
	const set = rows[index] as int32;
	for (let i = starts[set] as int32; i < (starts[set + 1] as int32); i++) {
		out.bindings.push(bindings[sets[i] as int32]);
	}
	return out;
}
