import {
	BindingKind,
	GPUShaderAttribute,
	GPUShaderBinding,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
	GPUShaderStage,
	GPU_MAX_SHADER_BINDINGS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MSL_LENGTHS_SLOT,
	bindingKind,
	labelOf,
} from "../types.ms";
import { put, shaderRecords, slotIndex, vacate } from "../pool.ms";
import { has } from "./conv";
import { device } from "./device";
import { MAX_STAGE_SAMPLERS, MAX_STAGE_TEXTURES } from "./stageBinds";
import { stop, stopOnMember } from "./stop";
import {
	MtlFunctionImpl,
	MtlLibraryImpl,
	mtlErrorLog,
	mtlNewFunction,
	mtlNewLibrary,
	mtlNewLibraryFromBytes,
	mtlReleaseFunction,
	mtlReleaseLibrary,
	mtlTakesBytecode,
} from "./metal.h";

export const MAX_STAGE_UNIFORM_BUFFERS = 8;

export struct NativeBinding {
	binding: int32;
	kind: BindingKind;
	vertexStage: boolean;
	fragmentStage: boolean;
	computeStage: boolean;
	writable: boolean;
	nativeSlot: int32;
}

struct ShaderSlot {
	vertexLibrary: Ptr<MtlLibraryImpl>;
	fragmentLibrary: Ptr<MtlLibraryImpl>;
	vertex: Ptr<MtlFunctionImpl>;
	fragment: Ptr<MtlFunctionImpl>;
	computeLibrary: Ptr<MtlLibraryImpl>;
	compute: Ptr<MtlFunctionImpl>;
	computeEntry: string;
	workgroup: int32[3];
	uniforms: NativeBinding[GPU_MAX_SHADER_BINDINGS];
	uniformCount: int32;
	resources: NativeBinding[GPU_MAX_SHADER_BINDINGS];
	resourceCount: int32;
	attributes: GPUShaderAttribute[GPU_MAX_VERTEX_ATTRIBUTES];
}

export let shaders: Vec<ShaderSlot> = [{}];

export function createShaderModule(id: uint32, descriptor: GPUShaderModuleDescriptor): void {
	const compute = descriptor.computeCode != "" || descriptor.computeBytecode.length > 0;
	let slot: ShaderSlot = { attributes: descriptor.attributes };
	for (let i = 0; i < descriptor.bindings.length; i++) {
		slot.addBinding(descriptor.bindings[i], compute);
	}
	if (compute) {
		slot.loadCompute(descriptor);
	} else {
		slot.loadRender(descriptor);
	}
	put(shaders, id, slot);
}

function addBinding(this ref slot: ShaderSlot, binding: GPUShaderBinding, compute: boolean): void {
	const kind = binding.kind;
	if (kind == null) { return; }
	const native: NativeBinding = {
		binding: binding.binding,
		kind: bindingKind(kind, "metal"),
		vertexStage: has(binding.visibility, GPUShaderStage.VERTEX as int32),
		fragmentStage: has(binding.visibility, GPUShaderStage.FRAGMENT as int32),
		computeStage: compute,
		writable: binding.isWritable(),
		nativeSlot: binding.nativeSlot,
	};
	native.checkSlot();
	if (native.kind == BindingKind.Uniform) {
		slot.uniforms[slot.uniformCount] = native;
		slot.uniformCount += 1;
	} else {
		slot.resources[slot.resourceCount] = native;
		slot.resourceCount += 1;
	}
}

function isWritable(this binding: GPUShaderBinding): boolean {
	const kind: string = binding.kind ?? "";
	return match (kind) {
		"storage-buffer" => writableBuffer(binding.bufferType ?? ""),
		"storage-texture" => writableTexture(binding.storageAccess ?? ""),
		_ => false,
	};
}

function writableBuffer(bufferType: string): boolean {
	return match (bufferType) {
		"storage" => true,
		"read-only-storage" => false,
		_ => stopOnMember("GPUShaderBinding.bufferType", bufferType),
	};
}

function writableTexture(access: string): boolean {
	return match (access) {
		"write-only" | "read-write" => true,
		"read-only" => false,
		_ => stopOnMember("GPUShaderBinding.storageAccess", access),
	};
}

function checkSlot(this native: NativeBinding): void {
	if (native.kind == BindingKind.StorageTexture && !native.computeStage) {
		stop(`storage texture binding ${native.binding} in a render stage is not ported to metal`);
	}
	if (native.kind == BindingKind.StorageBuffer && native.writable && !native.computeStage) {
		stop(
			`shader binding ${native.binding} is writable storage in a render stage: ` +
				`not ported to metal`,
		);
	}
	const limit = match (native.kind) {
		BindingKind.Uniform => MAX_STAGE_UNIFORM_BUFFERS,
		BindingKind.Texture | BindingKind.StorageTexture => MAX_STAGE_TEXTURES,
		BindingKind.Sampler => MAX_STAGE_SAMPLERS,
		BindingKind.StorageBuffer => GPU_MSL_LENGTHS_SLOT,
	};
	if (native.nativeSlot < 0 || native.nativeSlot >= limit) {
		stop(
			`shader binding ${native.binding} has MSL slot ${native.nativeSlot}, ` +
				`outside 0..${limit - 1}`,
		);
	}
}

function loadCompute(this ref slot: ShaderSlot, descriptor: GPUShaderModuleDescriptor): void {
	const size: int32[3] = descriptor.workgroupSize;
	if (size[0] <= 0 || size[1] <= 0 || size[2] <= 0) {
		stop(
			"a compute GPUShaderModule needs workgroupSize: Metal takes the threadgroup size at " +
				"dispatch",
		);
	}
	slot.workgroup = size;
	slot.computeEntry = descriptor.computeEntryPoint == "" ? "_main" : descriptor.computeEntryPoint;
	slot.computeLibrary = compileLibrary(
		descriptor.computeCode,
		descriptor.computeBytecode,
		"compute",
		descriptor.label,
		descriptor.strictMath,
	);
	slot.compute = entryFunction(
		slot.computeLibrary,
		slot.computeEntry,
		"compute",
		descriptor.label,
	);
}

function loadRender(this ref slot: ShaderSlot, descriptor: GPUShaderModuleDescriptor): void {
	slot.vertexLibrary = compileLibrary(
		descriptor.vertexCode,
		descriptor.vertexBytecode,
		"vertex",
		descriptor.label,
		descriptor.strictMath,
	);
	slot.fragmentLibrary = compileLibrary(
		descriptor.fragmentCode,
		descriptor.fragmentBytecode,
		"fragment",
		descriptor.label,
		descriptor.strictMath,
	);
	slot.vertex = entryFunction(
		slot.vertexLibrary,
		descriptor.vertexEntryPoint,
		"vertex",
		descriptor.label,
	);
	slot.fragment = entryFunction(
		slot.fragmentLibrary,
		descriptor.fragmentEntryPoint,
		"fragment",
		descriptor.label,
	);
}

function compileLibrary(
	code: string,
	bytecode: Readonly<Vec<uint8>>,
	stage: string,
	label: string | null,
	strictMath: boolean,
): Ptr<MtlLibraryImpl> {
	if (bytecode.length > 0 && mtlTakesBytecode() != 0) {
		if (strictMath) {
			stop(
				`${labelOf(label)} asks for strictMath with precompiled ${stage} bytecode, ` +
					`which was built relaxed; give it MSL`,
			);
		}
		const loaded = mtlNewLibraryFromBytes(device, bytecode[0], bytecode.length as int64);
		if (loaded == null) {
			const log: string = mtlErrorLog() as string;
			stop(
				`the device rejected GPUShaderModuleDescriptor.${stage}Bytecode of ` +
					`${labelOf(label)}:\n${log}`,
			);
		}
		return loaded;
	}
	if (code == "") {
		stop(`the ${stage} of ${labelOf(label)} has no MSL and no bytecode this device takes`);
	}
	const library = mtlNewLibrary(device, code, strictMath ? 1 : 0);
	if (library == null) {
		const log: string = mtlErrorLog() as string;
		stop(`the ${stage} MSL of ${labelOf(label)} does not compile:\n${log}`);
	}
	return library;
}

function entryFunction(
	library: Ptr<MtlLibraryImpl>,
	entryPoint: string,
	stage: string,
	label: string | null,
): Ptr<MtlFunctionImpl> {
	const entry = entryPoint == "" ? "_main" : entryPoint;
	const found = mtlNewFunction(library, entry);
	if (found == null) { stop(`the ${stage} MSL of ${labelOf(label)} has no function '${entry}'`); }
	return found;
}

export function destroyShaderModule(module: GPUShaderModule): void {
	const index = shaderRecords.slotIndex(module.id);
	if (shaders[index].compute != null) {
		mtlReleaseFunction(shaders[index].compute);
		mtlReleaseLibrary(shaders[index].computeLibrary);
	} else {
		mtlReleaseFunction(shaders[index].vertex);
		mtlReleaseFunction(shaders[index].fragment);
		mtlReleaseLibrary(shaders[index].vertexLibrary);
		mtlReleaseLibrary(shaders[index].fragmentLibrary);
	}
	vacate(shaders, module.id);
}
