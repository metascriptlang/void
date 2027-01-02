// A stock row's module as this build holds it, read from stockStages/ while running, so a test
// walks every row without compiling them in.

import { readFile } from "std/fs";
import { dirname, join } from "std/fs/path";
import { expansionFile } from "std/meta";
import { buildTarget } from "../shader/buildTarget";
import { shaderBytecodeFromBase64 } from "../shader/dxbc.ms";
import { unpackedStage, unpackedText } from "../void3d/stockPacked";
import { ShaderTarget } from "../shader/layout";
import {
	GPUBufferBindingType, GPUSamplerBindingType, GPUShaderAttribute, GPUShaderBinding, GPUShaderBindingKind,
	GPUShaderModuleDescriptor, GPUStorageTextureAccess, GPUTextureFormat, GPUTextureSampleType,
	GPUTextureViewDimension, GPUVertexBaseType,
} from "../webgpu/types.ms";

const STOCK_DIR: string = @comptime { return join(dirname(dirname(expansionFile())), "void3d/stockStages"); };

function armFolder(): string {
	const target: ShaderTarget = buildTarget();
	if (target == ShaderTarget.Spirv) { return "spirv"; }
	if (target == ShaderTarget.Glsl300es) { return "glsl300es"; }
	if (target == ShaderTarget.Glsl430) { return "glsl430"; }
	if (target == ShaderTarget.Hlsl5) { return "hlsl5"; }
	when (ios) {
		return "metalIos";
	} else {
		return "metalMacos";
	}
}

// The unpacked size of a packed file <hash>.<bytes>.zst; -1 for one stored as printed.
function packedSize(name: string): int32 {
	if (!name.endsWith(".zst")) { return -1; }
	const parts = name.split(".");
	return Number(parts[parts.length - 2]) as int32;
}

function textOf(arm: string, name: string): string {
	const size = packedSize(name);
	return size < 0 ? stockFile(arm, name) : unpackedText(stockFile(arm, name), size, arm + "/" + name);
}

function bytesOf(arm: string, name: string): Vec<uint8> {
	const size = packedSize(name);
	return size < 0 ? shaderBytecodeFromBase64(stockFile(arm, name)) :
		unpackedStage(stockFile(arm, name), size, arm + "/" + name);
}

function stockFile(arm: string, name: string): string {
	const read = readFile(join(join(STOCK_DIR, arm), name));
	if (!read.ok) { console.error(`no stock shader file ${arm}/${name}`); unreachable; }
	return read.value;
}

const indexes: Map<string, string[]> = new Map();

function indexOf(arm: string): string[] {
	const held = indexes.get(arm);
	if (held !== undefined) { return held; }
	const lines = stockFile(arm, "rows").split("\n");
	indexes.set(arm, lines);
	return lines;
}

struct Field {
	key: string;
	value: string;
}

function fieldsOf(line: string): Field[] {
	const out: Field[] = [];
	for (const field of line.split("\t")) {
		const key = field.slice(0, field.indexOf(":"));
		out.push({ key, value: field.slice(key.length + 3) });
	}
	return out;
}

function numberOf(field: Field): int32 { return Number(field.value) as int32; }

function bindingOf(line: string): GPUShaderBinding {
	let binding: GPUShaderBinding = { group: 0, binding: 0, kind: "uniform", visibility: 0, size: 0,
		nativeSlot: -1, textureBinding: -1 };
	for (const f of fieldsOf(line)) {
		if (f.key == "group") { binding.group = numberOf(f); }
		else if (f.key == "binding") { binding.binding = numberOf(f); }
		else if (f.key == "kind") { binding.kind = f.value as GPUShaderBindingKind; }
		else if (f.key == "visibility") { binding.visibility = numberOf(f); }
		else if (f.key == "size") { binding.size = numberOf(f); }
		else if (f.key == "nativeSlot") { binding.nativeSlot = numberOf(f); }
		else if (f.key == "textureBinding") { binding.textureBinding = numberOf(f); }
		else if (f.key == "nativeName") { binding.nativeName = f.value; }
		else if (f.key == "sampleType") { binding.sampleType = f.value as GPUTextureSampleType; }
		else if (f.key == "samplerType") { binding.samplerType = f.value as GPUSamplerBindingType; }
		else if (f.key == "bufferType") { binding.bufferType = f.value as GPUBufferBindingType; }
		else if (f.key == "viewDimension") { binding.viewDimension = f.value as GPUTextureViewDimension; }
		else if (f.key == "multisampled") { binding.multisampled = true; }
		else if (f.key == "storageAccess") { binding.storageAccess = f.value as GPUStorageTextureAccess; }
		else if (f.key == "storageFormat") { binding.storageFormat = f.value as GPUTextureFormat; }
		else { console.error(`unknown binding field ${f.key}`); unreachable; }
	}
	return binding;
}

function attributeOf(line: string): GPUShaderAttribute {
	let attribute: GPUShaderAttribute = { location: 0, semanticIndex: 0 };
	for (const f of fieldsOf(line)) {
		if (f.key == "location") { attribute.location = Number(f.value) as int32; }
		else if (f.key == "semanticIndex") { attribute.semanticIndex = Number(f.value) as int32; }
		else if (f.key == "nativeName") { attribute.nativeName = f.value; }
		else if (f.key == "baseType") { attribute.baseType = f.value as GPUVertexBaseType; }
		else { console.error(`unknown attribute field ${f.key}`); unreachable; }
	}
	return attribute;
}

export function stockModule(row: int32): GPUShaderModuleDescriptor {
	const arm = armFolder();
	const lines = indexOf(arm);
	const count = Number(lines[1]) as int32;
	if (row < 0 || row >= count) { console.error(`no stock program row ${row}`); unreachable; }
	const columns = lines[2 + row].split("\t");
	const bindingCount = Number(lines[2 + count]) as int32;
	const firstBinding = 3 + count;
	const firstAttribute = firstBinding + bindingCount + 1;
	const reads = Number(columns[5]) as int32;
	let out: GPUShaderModuleDescriptor = {
		label: columns[0], vertexEntryPoint: lines[0], fragmentEntryPoint: lines[0],
		readsVertexIndex: (reads & 1) != 0, readsInstanceIndex: (reads & 2) != 0,
	};
	if (columns[1] != "-") { out.vertexCode = textOf(arm, columns[1]); }
	if (columns[2] != "-") { out.fragmentCode = textOf(arm, columns[2]); }
	if (columns[3] != "-") { out.vertexBytecode = bytesOf(arm, columns[3]); }
	if (columns[4] != "-") { out.fragmentBytecode = bytesOf(arm, columns[4]); }
	if (columns[6] != "") {
		for (const at of columns[6].split(",")) { out.bindings.push(bindingOf(lines[firstBinding + (Number(at) as int32)])); }
	}
	if (columns[7] != "") {
		let i = 0;
		for (const at of columns[7].split(",")) {
			out.attributes[i] = attributeOf(lines[firstAttribute + (Number(at) as int32)]);
			i++;
		}
	}
	return out;
}
