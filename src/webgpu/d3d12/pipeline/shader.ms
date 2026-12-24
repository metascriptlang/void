import { dx12CompileLog, dx12MemoryRead, dx12Release, dx12ShaderCompile } from "../d3d12.h";
import { DX12_OK, stop } from "../frame.ms";
import {
	GPUShaderAttribute,
	GPUShaderBinding,
	GPUShaderModuleDescriptor,
	GPU_MAX_VERTEX_ATTRIBUTES,
	labelOf,
	stopOnUnportedMultisampledBindings,
} from "../../types.ms";
import { put, vacate } from "../../pool.ms";

export struct ShaderNative {
	label: string | null;
	compute: boolean;
	vertex: Vec<uint8>;
	pixel: Vec<uint8>;
	computeBytes: Vec<uint8>;
	computeEntry: string;
	bindings: Vec<GPUShaderBinding>;
	attributes: GPUShaderAttribute[GPU_MAX_VERTEX_ATTRIBUTES];
}

export const NO_SHADER: ShaderNative = {
	label: null,
	compute: false,
	vertex: [],
	pixel: [],
	computeBytes: [],
	computeEntry: "",
	bindings: [],
};

// A stage's precompiled bytes skip D3DCompile; no stage reaching it loads d3dcompiler_47.dll.
function stageBytes(
	code: string,
	bytecode: Vec<uint8>,
	entryPoint: string,
	target: string,
	label: string | null,
): Vec<uint8> {
	if (bytecode.length > 0) { return bytecode; }
	return compileStage(code, entryName(entryPoint), target, label);
}

export function entryName(entryPoint: string): string {
	return entryPoint == "" ? "main" : entryPoint;
}

function compileStage(
	code: string,
	entryPoint: string,
	target: string,
	label: string | null,
): Vec<uint8> {
	let blob: uint64 = 0;
	let pointer: uint64 = 0;
	let size: uint64 = 0;
	if (dx12ShaderCompile(code, entryPoint, target, blob, pointer, size) != DX12_OK) {
		const log: string = dx12CompileLog() as string;
		stop(`D3DCompile ${target} failed for ${labelOf(label)}:\n${log}`);
	}
	let bytes: Vec<uint8> = new Array(size as number);
	dx12MemoryRead(pointer, bytes[0], size);
	dx12Release(blob);
	return bytes;
}

export function createShaderModule(
	ref shaders: Vec<ShaderNative>,
	id: uint32,
	descriptor: GPUShaderModuleDescriptor,
): void {
	stopOnUnportedMultisampledBindings("d3d12", descriptor);
	const compute = descriptor.computeCode != "" || descriptor.computeBytecode.length > 0;
	const label = descriptor.label;
	put(shaders, id, {
		label: label,
		compute: compute,
		vertex: compute
			? []
			: stageBytes(
				descriptor.vertexCode,
				descriptor.vertexBytecode,
				descriptor.vertexEntryPoint,
				"vs_5_0",
				label,
			),
		pixel: compute
			? []
			: stageBytes(
				descriptor.fragmentCode,
				descriptor.fragmentBytecode,
				descriptor.fragmentEntryPoint,
				"ps_5_0",
				label,
			),
		computeBytes: compute
			? stageBytes(
				descriptor.computeCode,
				descriptor.computeBytecode,
				descriptor.computeEntryPoint,
				"cs_5_0",
				label,
			)
			: [],
		computeEntry: entryName(descriptor.computeEntryPoint),
		bindings: descriptor.bindings,
		attributes: descriptor.attributes,
	});
}

export function destroyShaderModule(ref shaders: Vec<ShaderNative>, id: uint32): void {
	vacate(shaders, id);
}
