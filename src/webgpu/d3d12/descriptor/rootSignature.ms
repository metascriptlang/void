import { dx12Release, dx12RootSignatureCreate, dx12RootSignatureSerialize } from "../d3d12.h";
import { NativeError, checked, stop } from "../frame.ms";
import {
	BindingKind,
	GPUShaderBinding,
	GPUShaderStage,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_UNIFORM_BLOCKS,
	bindingKind,
} from "../../types.ms";
import { Descriptors } from "./state.ms";

@include("d3d12.h");
extern const ROOT_PARAMETER_TABLE: uint32 from "D3D12_ROOT_PARAMETER_TYPE_DESCRIPTOR_TABLE";
extern const ROOT_PARAMETER_CBV: uint32 from "D3D12_ROOT_PARAMETER_TYPE_CBV";
extern const RANGE_SRV: uint32 from "D3D12_DESCRIPTOR_RANGE_TYPE_SRV";
extern const RANGE_UAV: uint32 from "D3D12_DESCRIPTOR_RANGE_TYPE_UAV";
extern const RANGE_SAMPLER: uint32 from "D3D12_DESCRIPTOR_RANGE_TYPE_SAMPLER";
extern const VISIBILITY_ALL: int32 from "D3D12_SHADER_VISIBILITY_ALL";
extern const VISIBILITY_VERTEX: int32 from "D3D12_SHADER_VISIBILITY_VERTEX";
extern const VISIBILITY_PIXEL: int32 from "D3D12_SHADER_VISIBILITY_PIXEL";
const ROOT_PARAMETER_WORDS: int32 = 5;
const ROOT_RANGE_WORDS: int32 = 3;
const MAX_ROOT_TABLES: int32 = 4;
const MAX_ROOT_PARAMETERS: int32 = GPU_MAX_UNIFORM_BLOCKS + MAX_ROOT_TABLES;
const MAX_ROOT_RANGES: int32 = MAX_ROOT_TABLES * GPU_MAX_BIND_GROUP_ENTRIES;
extern const ROOT_ALLOW_INPUT_ASSEMBLER: uint32
	from "D3D12_ROOT_SIGNATURE_FLAG_ALLOW_INPUT_ASSEMBLER_INPUT_LAYOUT";
extern const ROOT_DENY_VERTEX: uint32
	from "D3D12_ROOT_SIGNATURE_FLAG_DENY_VERTEX_SHADER_ROOT_ACCESS";
extern const ROOT_DENY_HULL: uint32 from "D3D12_ROOT_SIGNATURE_FLAG_DENY_HULL_SHADER_ROOT_ACCESS";
extern const ROOT_DENY_DOMAIN: uint32
	from "D3D12_ROOT_SIGNATURE_FLAG_DENY_DOMAIN_SHADER_ROOT_ACCESS";
extern const ROOT_DENY_GEOMETRY: uint32
	from "D3D12_ROOT_SIGNATURE_FLAG_DENY_GEOMETRY_SHADER_ROOT_ACCESS";
extern const ROOT_DENY_PIXEL: uint32 from "D3D12_ROOT_SIGNATURE_FLAG_DENY_PIXEL_SHADER_ROOT_ACCESS";
extern const ROOT_DENY_AMPLIFICATION: uint32
	from "D3D12_ROOT_SIGNATURE_FLAG_DENY_AMPLIFICATION_SHADER_ROOT_ACCESS";
extern const ROOT_DENY_MESH: uint32 from "D3D12_ROOT_SIGNATURE_FLAG_DENY_MESH_SHADER_ROOT_ACCESS";
const MAX_CONSTANT_BUFFER_REGISTERS: int32 = 14;
const MAX_SHADER_RESOURCE_REGISTERS: int32 = 128;
const MAX_SAMPLER_REGISTERS: int32 = 16;
const MAX_UNORDERED_ACCESS_REGISTERS: int32 = 8;

export struct TableSlot {
	binding: int32;
	kind: BindingKind;
	writable: boolean;
	register: int32;
	stride: int32;
}

export struct RootTable {
	stage: int32;
	samplers: boolean;
	slots: Vec<TableSlot>;
}

export struct RootUniform {
	binding: int32;
	register: int32;
}

export struct ShaderLayout {
	compute: boolean;
	uniforms: Vec<RootUniform>;
	tables: Vec<RootTable>;
}

export struct PipelineLayout {
	shader: ShaderLayout;
	signature: uint64;
}

export struct SerializedRoot {
	blob: uint64;
	bytes: uint64;
}

export const NO_LAYOUT: PipelineLayout = {
	shader: { compute: false, uniforms: [], tables: [] },
	signature: 0,
};

function writable(binding: GPUShaderBinding, kind: BindingKind): boolean {
	return match (kind) {
		BindingKind.StorageBuffer => storageBufferWritable(binding),
		BindingKind.StorageTexture => true,
		BindingKind.Uniform | BindingKind.Texture | BindingKind.Sampler => false,
	};
}

function storageBufferWritable(binding: GPUShaderBinding): boolean {
	const bufferType: string = binding.bufferType ?? "";
	if (bufferType == "storage") { return true; }
	if (bufferType != "read-only-storage") {
		stop(`shader binding ${binding.binding} has GPUShaderBinding.bufferType '${bufferType}'`);
	}
	return false;
}

function registerLimit(kind: BindingKind, isWritable: boolean): int32 {
	if (isWritable) { return MAX_UNORDERED_ACCESS_REGISTERS; }
	return match (kind) {
		BindingKind.Uniform => MAX_CONSTANT_BUFFER_REGISTERS,
		BindingKind.Sampler => MAX_SAMPLER_REGISTERS,
		BindingKind.Texture | BindingKind.StorageBuffer | BindingKind.StorageTexture =>
			MAX_SHADER_RESOURCE_REGISTERS,
	};
}

@noinline function checkedBinding(
	binding: GPUShaderBinding,
	kind: BindingKind,
	isWritable: boolean,
	compute: boolean,
): void {
	const allowed = compute
		? GPUShaderStage.COMPUTE as int32
		: (GPUShaderStage.VERTEX as int32) | (GPUShaderStage.FRAGMENT as int32);
	if (binding.visibility == 0 || (binding.visibility & ~allowed) != 0) {
		stop(
			`shader binding ${binding.binding} has visibility ${binding.visibility}, which a ` +
				`${compute ? "compute" : "render"} root signature cannot place`,
		);
	}
	const limit = registerLimit(kind, isWritable);
	if (binding.nativeSlot < 0 || binding.nativeSlot >= limit) {
		stop(
			`shader binding ${binding.binding} has HLSL register ${binding.nativeSlot}, outside ` +
				`0..${limit - 1}`,
		);
	}
}

function stageTable(
	bindings: Readonly<Span<GPUShaderBinding>>,
	compute: boolean,
	stage: int32,
	samplers: boolean,
): RootTable {
	let slots: Vec<TableSlot> = [];
	for (const binding of bindings) {
		const kindName = binding.kind;
		if (kindName == null || (binding.visibility & stage) == 0) { continue; }
		const kind = bindingKind(kindName);
		if (kind == BindingKind.Uniform || (kind == BindingKind.Sampler) != samplers) { continue; }
		slots.push({
			binding: binding.binding,
			kind: kind,
			writable: writable(binding, kind),
			register: binding.nativeSlot,
			stride: binding.size,
		});
	}
	slots.sort(
		(a, b) => a.writable != b.writable ? (a.writable ? 1 : -1) : a.register - b.register,
	);
	return { stage: stage, samplers: samplers, slots: slots };
}

export function shaderLayout(
	bindings: Readonly<Span<GPUShaderBinding>>,
	compute: boolean,
): ShaderLayout {
	let layout: ShaderLayout = { compute: compute, uniforms: [], tables: [] };
	for (const binding of bindings) {
		const kindName = binding.kind;
		if (kindName == null) { continue; }
		const kind = bindingKind(kindName);
		checkedBinding(binding, kind, writable(binding, kind), compute);
		if (kind == BindingKind.Uniform) {
			layout.uniforms.push({ binding: binding.binding, register: binding.nativeSlot });
		}
	}
	if (layout.uniforms.length > GPU_MAX_UNIFORM_BLOCKS) {
		stop(
			`a pipeline layout of ${layout.uniforms.length} uniform blocks is over the ` +
				`${GPU_MAX_UNIFORM_BLOCKS} root constant buffer views`,
		);
	}
	layout.uniforms.sort((a, b) => a.binding - b.binding);
	const stages: int32[] = compute
		? [GPUShaderStage.COMPUTE as int32]
		: [GPUShaderStage.VERTEX as int32, GPUShaderStage.FRAGMENT as int32];
	for (const stage of stages) {
		for (const samplers of [false, true]) {
			const table = stageTable(bindings, compute, stage, samplers);
			if (table.slots.length > 0) { layout.tables.push(table); }
		}
	}
	return layout;
}

function visibilityOf(stage: int32): int32 {
	if (stage == (GPUShaderStage.VERTEX as int32)) { return VISIBILITY_VERTEX; }
	if (stage == (GPUShaderStage.FRAGMENT as int32)) { return VISIBILITY_PIXEL; }
	return VISIBILITY_ALL;
}

function rangeType(this slot: TableSlot): uint32 {
	if (slot.kind == BindingKind.Sampler) { return RANGE_SAMPLER; }
	return slot.writable ? RANGE_UAV : RANGE_SRV;
}

function rootFlags(compute: boolean): uint32 {
	const unused = ROOT_DENY_HULL |
		ROOT_DENY_DOMAIN |
		ROOT_DENY_GEOMETRY |
		ROOT_DENY_AMPLIFICATION |
		ROOT_DENY_MESH;
	return compute
		? unused | ROOT_DENY_PIXEL | ROOT_DENY_VERTEX
		: unused | ROOT_ALLOW_INPUT_ASSEMBLER;
}

export function serializeRootSignature(layout: ShaderLayout): Result<SerializedRoot, NativeError> {
	let parameters: uint32[MAX_ROOT_PARAMETERS * ROOT_PARAMETER_WORDS] = [0];
	let ranges: uint32[MAX_ROOT_RANGES * ROOT_RANGE_WORDS] = [0];
	let parameter: int32 = 0;
	let range: int32 = 0;
	for (const uniform of layout.uniforms) {
		const p = parameter * ROOT_PARAMETER_WORDS;
		parameters[p] = ROOT_PARAMETER_CBV;
		parameters[p + 1] = VISIBILITY_ALL as uint32;
		parameters[p + 2] = uniform.register as uint32;
		parameter += 1;
	}
	for (const table of layout.tables) {
		const p = parameter * ROOT_PARAMETER_WORDS;
		parameters[p] = ROOT_PARAMETER_TABLE;
		parameters[p + 1] = visibilityOf(table.stage) as uint32;
		parameters[p + 3] = range as uint32;
		parameters[p + 4] = table.slots.length as uint32;
		for (let i: int32 = 0; i < table.slots.length; i++) {
			const w = range * ROOT_RANGE_WORDS;
			ranges[w] = table.slots[i].rangeType();
			ranges[w + 1] = table.slots[i].register as uint32;
			ranges[w + 2] = i as uint32;
			range += 1;
		}
		parameter += 1;
	}
	let blob: uint64 = 0;
	let bytes: uint64 = 0;
	try checked(dx12RootSignatureSerialize(
		parameters[0],
		parameter as uint32,
		ranges[0],
		range as uint32,
		rootFlags(layout.compute),
		blob,
		bytes,
	));
	return Result.ok({ blob: blob, bytes: bytes });
}

export function createPipelineLayout(
	d: Descriptors,
	bindings: Readonly<Span<GPUShaderBinding>>,
	compute: boolean,
): Result<PipelineLayout, NativeError> {
	const shader = shaderLayout(bindings, compute);
	const serialized = try serializeRootSignature(shader);
	let signature: uint64 = 0;
	const created = checked(dx12RootSignatureCreate(d.device, serialized.blob, signature));
	dx12Release(serialized.blob);
	if (!created.ok) { return Result.err(created.error); }
	return Result.ok({ shader: shader, signature: signature });
}
