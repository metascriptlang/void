import {
	BindingKind,
	DUMMY_SAMPLER_BINDING,
	GPUShaderAttribute,
	GPUShaderBinding,
	GPUShaderStage,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_VERTEX_ATTRIBUTES,
	bindingKind,
	labelOf,
	stageStorageRefusal,
} from "../types.ms";
import { addressesBinding } from "../validate.ms";
import { GL_READ_ONLY, GL_READ_WRITE, GL_WRITE_ONLY } from "./constants";
import {
	contextVersion,
	fragmentStorageBlocks,
	maxImageUnits,
	maxStorageBindings,
	vertexStorageBlocks,
} from "./context";
import { contextNameOf } from "./profile";
import { stop, stopOnMember } from "./stop";
import { oglAttribLocation } from "./glCalls";

const MAX_TEXTURE_PAIRS = 16;

export struct UniformBinding {
	binding: int32;
	location: int32;
	count: int32;
}

export struct TexturePair {
	samplerBinding: int32;
	textureBinding: int32;
	unit: int32;
	// The location of the pair's level-count uniform (GL_LEVELS_SUFFIX), -1 when the program reads
	// none.
	levels: int32;
	samples: int32;
}

export struct ResourceBinding {
	binding: int32;
	kind: BindingKind;
	nativeSlot: int32;
	access: int32;
}

export struct ShaderSlot {
	program: uint32;
	uniforms: UniformBinding[8];
	uniformCount: int32;
	pairs: TexturePair[16];
	pairCount: int32;
	resources: ResourceBinding[GPU_MAX_BIND_GROUP_ENTRIES];
	resourceCount: int32;
	attributes: GPUShaderAttribute[16];
	compute: boolean;
	computeEntry: string;
	storageCount: int32;
	writes: boolean;
	// GL_TARGET_ROWS's location, -1 when the program reads none, and the canvas height last set
	// there.
	rows: int32;
	rowsHeight: int32;
}

export function addBinding(
	this ref slot: ShaderSlot,
	binding: GPUShaderBinding,
	label: string | null,
): void {
	const kindName = binding.kind;
	if (kindName == null) { return; }
	const kind = bindingKind(kindName, "gl");
	const writable = bindingWritable(binding);
	if (writable && !slot.compute) {
		stop(
			`shader binding ${binding.binding} is writable storage in a render stage, which gl ` +
				"does not port: bind it read-only or write it from a compute pass",
		);
	}
	if (kind == BindingKind.StorageBuffer && !slot.compute) { stopOnRenderStorage(binding); }
	match (kind) {
		BindingKind.Uniform => slot.addUniform(binding),
		BindingKind.Texture => slot.addResource({ binding: binding.binding, kind: kind }),
		BindingKind.Sampler => slot.addSampler(binding, label),
		BindingKind.StorageBuffer | BindingKind.StorageTexture => slot.addStorage(
			binding,
			kind,
			writable,
		),
	}
}

function bindingWritable(binding: GPUShaderBinding): boolean {
	const kind = binding.kind;
	if (kind == "storage-buffer") {
		const bufferType: string = binding.bufferType ?? "";
		if (bufferType == "storage") { return true; }
		if (bufferType == "read-only-storage") { return false; }
		stopOnMember("GPUShaderBinding.bufferType", bufferType);
	}
	if (kind == "storage-texture") {
		const access: string = binding.storageAccess ?? "";
		if (access == "write-only" || access == "read-write") { return true; }
		if (access == "read-only") { return false; }
		stopOnMember("GPUShaderBinding.storageAccess", access);
	}
	return false;
}

@noinline function stopOnRenderStorage(binding: GPUShaderBinding): void {
	const reads = binding.visibility;
	let refusal = "";
	if ((reads & (GPUShaderStage.VERTEX as int32)) != 0) {
		refusal = stageStorageRefusal(
			binding.binding,
			"vertex",
			vertexStorageBlocks,
			contextNameOf(contextVersion),
		);
	}
	if (refusal == "" && (reads & (GPUShaderStage.FRAGMENT as int32)) != 0) {
		refusal = stageStorageRefusal(
			binding.binding,
			"fragment",
			fragmentStorageBlocks,
			contextNameOf(contextVersion),
		);
	}
	if (refusal != "") { stop(refusal); }
}

function addUniform(this ref slot: ShaderSlot, binding: GPUShaderBinding): void {
	const size = binding.size;
	if (size % 16 != 0) {
		stop(`uniform binding ${binding.binding} needs a block size in whole vec4s, not ${size}`);
	}
	slot.uniforms[slot.uniformCount] = { binding: binding.binding, location: -1, count: size / 16 };
	slot.uniformCount += 1;
}

function addStorage(
	this ref slot: ShaderSlot,
	binding: GPUShaderBinding,
	kind: BindingKind,
	writable: boolean,
): void {
	const nativeSlot = binding.nativeSlot;
	const limit = kind == BindingKind.StorageBuffer ? maxStorageBindings : maxImageUnits;
	if (nativeSlot < 0 || nativeSlot >= limit) {
		stop(
			`shader binding ${binding.binding} has binding point ${nativeSlot}, outside ` +
				`0..${limit - 1} of this context`,
		);
	}
	for (let r = 0; r < slot.resourceCount; r++) {
		if (slot.resources[r].kind == kind && slot.resources[r].nativeSlot == nativeSlot) {
			stop(
				`shader bindings ${slot.resources[r].binding} and ${binding.binding} share ` +
					`binding point ${nativeSlot}`,
			);
		}
	}
	let resource: ResourceBinding = {
		binding: binding.binding,
		kind: kind,
		nativeSlot: nativeSlot,
	};
	if (kind == BindingKind.StorageTexture) {
		const accessName: string = binding.storageAccess ?? "";
		resource.access = match (accessName) {
			"write-only" => GL_WRITE_ONLY,
			"read-write" => GL_READ_WRITE,
			_ => GL_READ_ONLY,
		};
	}
	slot.storageCount += 1;
	if (writable) { slot.writes = true; }
	slot.addResource(resource);
}

function addSampler(
	this ref slot: ShaderSlot,
	binding: GPUShaderBinding,
	label: string | null,
): void {
	const sampler = binding.binding;
	if (sampler != DUMMY_SAMPLER_BINDING) {
		slot.addResource({ binding: sampler, kind: BindingKind.Sampler });
	}
	if (binding.textureBinding < 0) {
		stop(
			`sampler binding ${sampler} names no texture binding; GL samples through combined ` +
				"pairs",
		);
	}
	if (slot.pairCount == MAX_TEXTURE_PAIRS) {
		stop(
			`shader ${labelOf(label)} has over ${MAX_TEXTURE_PAIRS} texture-sampler pairs ` +
				`(sampler binding ${sampler})`,
		);
	}
	slot.pairs[slot.pairCount] = {
		samplerBinding: sampler,
		textureBinding: binding.textureBinding,
		unit: -1,
		levels: -1,
		samples: -1,
	};
	slot.pairCount += 1;
}

function addResource(this ref slot: ShaderSlot, resource: ResourceBinding): void {
	for (let r = 0; r < slot.resourceCount; r++) {
		if (
			slot.resources[r].binding == resource.binding &&
			slot.resources[r].kind == resource.kind
		) {
			return;
		}
	}
	slot.resources[slot.resourceCount] = resource;
	slot.resourceCount += 1;
}

@noinline export function checkPairTexture(slot: ShaderSlot, textureBinding: int32): void {
	for (let r = 0; r < slot.resourceCount; r++) {
		if (
			slot.resources[r].binding == textureBinding &&
			slot.resources[r].kind == BindingKind.Texture
		) {
			return;
		}
	}
	stop(
		`a sampler pairs with texture binding ${textureBinding}, which the shader module does ` +
			"not declare",
	);
}

export function samplesTexture(this shader: ShaderSlot, group: int32, binding: int32): boolean {
	for (let r = 0; r < shader.resourceCount; r++) {
		const resource: Borrow<ResourceBinding> = shader.resources[r];
		if (
			resource.kind == BindingKind.Texture &&
			addressesBinding(group, binding, resource.binding, resource.kind)
		) {
			return true;
		}
	}
	return false;
}

export function attributeLocation(this shader: ShaderSlot, location: int32): int32 | null {
	let native = location;
	for (let i = 0; i < GPU_MAX_VERTEX_ATTRIBUTES; i++) {
		const name = shader.attributes[i].nativeName;
		if (name === null || shader.attributes[i].location != location) { continue; }
		native = oglAttribLocation(shader.program, name);
		break;
	}
	return native == -1 ? null : native;
}
