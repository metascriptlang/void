// A stored lit module with its specialization flags fixed, before the device makes it: the light
// code a frame's lights do not need folds away in the driver. Filament puts the same constants in
// front of its GLES text (ShaderCompilerService.cpp); in SPIR-V the constant's default is set.

import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";
import { SPEC_PREFIX } from "../shader/specNames";

const OP_DECORATE = 71;
const OP_SPEC_CONSTANT = 50;
const DECORATION_SPEC_ID = 1;
// The bits of 1.0f.
const ONE: uint32 = 0x3f800000;

function wordAt(bytes: Vec<uint8>, at: int32): uint32 {
	return (bytes[at] as uint32) | ((bytes[at + 1] as uint32) << 8) |
		((bytes[at + 2] as uint32) << 16) | ((bytes[at + 3] as uint32) << 24);
}

function setWord(ref bytes: Vec<uint8>, at: int32, word: uint32): void {
	for (let k = 0; k < 4; k++) { bytes[at + k] = ((word >> ((k * 8) as uint32)) & 0xff) as uint8; }
}

// `code` with the constants of `ids` set to 1.0; annotations precede the constants they decorate.
function fixedWords(code: Vec<uint8>, ids: int32[]): Vec<uint8> {
	let out: Vec<uint8> = new Array(code.length);
	for (let i = 0; i < out.length; i++) { out[i] = code[i]; }
	const named: uint32[] = [];
	let at: int32 = 20;
	while (at + 4 <= (out.length as int32)) {
		const head = wordAt(out, at);
		const words = (head >> 16) as int32;
		if (words == 0) { break; }
		const op = (head & 0xffff) as int32;
		if (op == OP_DECORATE && words == 4 && wordAt(out, at + 8) == DECORATION_SPEC_ID &&
			ids.includes(wordAt(out, at + 12) as int32)) {
			named.push(wordAt(out, at + 4));
		} else if (op == OP_SPEC_CONSTANT && words == 4 && named.includes(wordAt(out, at + 8))) {
			setWord(out, at + 12, ONE);
		}
		at += words * 4;
	}
	return out;
}

function fixedText(text: string, names: string[]): string {
	let out = text;
	for (const name of names) {
		out = out.replace(name + " = 0.0;", name + " = 1.0;");
	}
	return out;
}

export function specialized(
	made: GPUShaderModuleDescriptor, noRecordMaps: boolean, pointLightsOnly: boolean,
): GPUShaderModuleDescriptor {
	const names: string[] = [];
	const ids: int32[] = [];
	if (noRecordMaps) { names.push(SPEC_PREFIX + "NO_RECORD_MAPS"); ids.push(0); }
	if (pointLightsOnly) { names.push(SPEC_PREFIX + "POINT_LIGHTS_ONLY"); ids.push(1); }
	let out = made;
	out.vertexCode = fixedText(made.vertexCode, names);
	out.fragmentCode = fixedText(made.fragmentCode, names);
	out.vertexBytecode = fixedWords(made.vertexBytecode, ids);
	out.fragmentBytecode = fixedWords(made.fragmentBytecode, ids);
	return out;
}
