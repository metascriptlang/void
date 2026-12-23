import {
	GPUBufferUsage,
	GPUTextureUsage,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_DYNAMIC_OFFSETS,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
} from "../types/constants.ms";
import { GPUBindGroupDescriptor, GPUBindGroupEntry } from "../types/descriptors.ms";
import { has } from "../types/deviceInfo.ms";
import { hasFlag } from "../types/flags.ms";
import { isDepthFormat } from "../types/formats.ms";
import { GPUTextureFormat } from "../types/names.ms";
import { BindingKind } from "../types/nativeTables.ms";
import { refuse, stop } from "../types/stop.ms";
import { bufferRecords, samplerRecords, textureRecords, viewRecords } from "../pool.ms";
import { record, slotIndex } from "../pool/handles.ms";
import { BindGroupRecord, ShaderRecord } from "../pool/records.ms";
import { cachedFeatures, cachedLimits } from "./deviceFacts.ms";

// A shader binding lives in the group its kind names, so a bind group entry addresses only the
// bindings of its own group: group 1 binding 0 is not the uniform block at binding 0.
export function groupOfKind(kind: BindingKind): int32 {
	return kind == BindingKind.Uniform ? GPU_UNIFORM_GROUP : GPU_RESOURCE_GROUP;
}

export function addressesBinding(
	group: int32,
	entryBinding: int32,
	binding: int32,
	kind: BindingKind,
): boolean {
	return entryBinding == binding && group == groupOfKind(kind);
}

export function uniformEntryRefusal(
	entry: GPUBindGroupEntry,
	bufferIsUniform: boolean,
	bufferSize: int64,
	blockSize: int32,
	alignment: int64,
): string {
	if (!bufferIsUniform) { return `bind group entry ${entry.binding} needs a UNIFORM buffer`; }
	if (entry.offset < 0 || entry.offset % alignment != 0) {
		return `bind group entry ${entry.binding} offset ${entry.offset} is not a multiple of ` +
			`${alignment}`;
	}
	if (entry.offset + (blockSize as int64) > bufferSize) {
		return `bind group entry ${entry.binding} offset ${entry.offset} overruns its buffer`;
	}
	if (entry.size != 0 && entry.size < (blockSize as int64)) {
		return `bind group entry ${entry.binding} size ${entry.size} is below its block of ` +
			`${blockSize}`;
	}
	return "";
}

export function checkedUniformEntry(
	entry: GPUBindGroupEntry,
	bufferIsUniform: boolean,
	bufferSize: int64,
	blockSize: int32,
	alignment: int64,
): void {
	refuse(uniformEntryRefusal(entry, bufferIsUniform, bufferSize, blockSize, alignment));
}

export function entryTexturesOf(
	descriptor: GPUBindGroupDescriptor,
): uint32[GPU_MAX_BIND_GROUP_ENTRIES] {
	let textures: uint32[GPU_MAX_BIND_GROUP_ENTRIES] = [0];
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		const view = descriptor.entries[i].textureView.id;
		if (view != 0) { textures[i] = viewRecords.record(view).texture; }
	}
	return textures;
}

// One past the last entry that holds a buffer or a view: a draw marks what its groups hold, not
// every entry a group could.
export function entryEndOf(descriptor: GPUBindGroupDescriptor): int32 {
	let end = 0;
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		const holds = descriptor.entries[i].buffer.id != 0 || descriptor.entries[i].textureView.id != 0;
		if (holds) { end = i + 1; }
	}
	return end;
}

// `index` is already inside the door's two groups. The group a bind group was made for is the
// backend's record, as are its dynamic offset count and the alignment its buffers need.
export function bindGroupSetRefusal(
	index: int32,
	madeFor: int32,
	dynamicCount: int32,
	dynamicOffsets: Readonly<Span<uint32>>,
	alignment: uint32,
): string {
	if (madeFor != index) {
		return `setBindGroup(${index}) with a bind group made for group ${madeFor}`;
	}
	if ((dynamicOffsets.length as int32) != dynamicCount) {
		return `setBindGroup(${index}) takes ${dynamicCount} dynamic offsets, got ` +
			`${dynamicOffsets.length}`;
	}
	for (let i = 0; i < dynamicCount; i++) {
		if (dynamicOffsets[i] % alignment != 0) {
			return `dynamic offset ${dynamicOffsets[i]} is not a multiple of ${alignment}`;
		}
	}
	return "";
}

export function uniformEntryCount(descriptor: GPUBindGroupDescriptor): int32 {
	let count = 0;
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		if (descriptor.entries[i].buffer.id != 0) { count += 1; }
	}
	return count;
}

// The place of each buffer entry among the group's dynamic offsets: its rank by binding among the
// buffer entries, in the order the entries are stored.
export function entryBuffersOf(
	descriptor: GPUBindGroupDescriptor,
): uint32[GPU_MAX_BIND_GROUP_ENTRIES] {
	let buffers: uint32[GPU_MAX_BIND_GROUP_ENTRIES] = [0];
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		buffers[i] = descriptor.entries[i].buffer.id;
	}
	return buffers;
}

export function dynamicIndexOf(
	descriptor: GPUBindGroupDescriptor,
): int32[GPU_MAX_BIND_GROUP_ENTRIES] {
	let ranks: int32[GPU_MAX_BIND_GROUP_ENTRIES] = [0];
	let stored = 0;
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		const buffer = descriptor.entries[i].buffer.id;
		if (
			buffer == 0 &&
			descriptor.entries[i].textureView.id == 0 &&
			descriptor.entries[i].sampler.id == 0
		) {
			continue;
		}
		if (buffer != 0) {
			ranks[stored] = dynamicRankOf(descriptor, descriptor.entries[i].binding);
		}
		stored += 1;
	}
	return ranks;
}

function dynamicRankOf(descriptor: GPUBindGroupDescriptor, binding: int32): int32 {
	let rank = 0;
	for (let j = 0; j < GPU_MAX_BIND_GROUP_ENTRIES; j++) {
		if (descriptor.entries[j].buffer.id != 0 && descriptor.entries[j].binding < binding) {
			rank += 1;
		}
	}
	return rank;
}

// The most each dynamic offset may add, by dynamic rank: what is left of the entry's buffer past
// its offset and the shader's uniform block, which setBindGroup holds the offset to.
export function dynamicRoomOf(
	descriptor: GPUBindGroupDescriptor,
	shader: ShaderRecord,
): int64[GPU_MAX_DYNAMIC_OFFSETS] {
	let room: int64[GPU_MAX_DYNAMIC_OFFSETS] = [0];
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		const buffer = descriptor.entries[i].buffer.id;
		if (buffer == 0) { continue; }
		const binding = descriptor.entries[i].binding;
		const u = shaderBindingAt(shader, GPU_UNIFORM_GROUP, binding, BindingKind.Uniform);
		if (u < 0) { continue; }
		room[dynamicRankOf(descriptor, binding)] =
			bufferRecords.slots[bufferRecords.slotIndex(buffer)].size -
			descriptor.entries[i].offset -
			(shader.bindings[u].size as int64);
	}
	return room;
}

// WebGPU (GPURenderCommandsMixin.setBindGroup, "dynamic offset + binding size <= buffer size"):
// the offset is held to its entry's buffer when it is set, so a draw or dispatch need not look
// again.
export function dynamicRoomRefusal(
	room: int64[GPU_MAX_DYNAMIC_OFFSETS],
	dynamicCount: int32,
	dynamicOffsets: Readonly<Span<uint32>>,
): string {
	for (let i = 0; i < dynamicCount; i++) {
		if ((dynamicOffsets[i] as int64) > room[i]) {
			return `dynamic offset ${dynamicOffsets[i]} at index ${i} overruns its uniform buffer`;
		}
	}
	return "";
}

export function bindGroupIndexRefusal(index: int32): string {
	if (index < GPU_UNIFORM_GROUP || index > GPU_RESOURCE_GROUP) {
		return `setBindGroup index ${index} is outside the ${GPU_RESOURCE_GROUP + 1} bind groups`;
	}
	return "";
}

// The bytes a storage binding covers: size 0 means the rest of the buffer past the offset.
export function entryBytes(entry: GPUBindGroupEntry, bufferSize: int64): int64 {
	return entry.size == 0 ? bufferSize - entry.offset : entry.size;
}

// WebGPU (GPUBindGroup creation): a storage binding's effective size is a positive multiple of 4
// inside its buffer, on every backend. `alignment` and `limit` are the backend's own.
export function storageEntryRefusal(
	entry: GPUBindGroupEntry,
	bufferIsStorage: boolean,
	bufferSize: int64,
	alignment: int64,
	limit: int64,
): string {
	if (!bufferIsStorage) { return `bind group entry ${entry.binding} needs a STORAGE buffer`; }
	if (entry.offset < 0 || entry.offset % alignment != 0) {
		return `bind group entry ${entry.binding} offset ${entry.offset} is not a multiple of ` +
			`${alignment}`;
	}
	const bytes = entryBytes(entry, bufferSize);
	if (bytes <= 0 || bytes % 4 != 0 || entry.offset + bytes > bufferSize) {
		return `bind group entry ${entry.binding} range ${entry.offset}+${bytes} is not a ` +
			`positive multiple of 4 inside its buffer of ${bufferSize}`;
	}
	if (bytes > limit) {
		return `bind group entry ${entry.binding} range of ${bytes} bytes is over the limit of ` +
			`${limit}`;
	}
	return "";
}

export function sampledViewRefusal(binding: int32, textureIsSampled: boolean): string {
	return textureIsSampled
		? ""
		: `bind group entry ${binding}: the view's texture lacks TEXTURE_BINDING`;
}

export function storageViewRefusal(
	binding: int32,
	textureIsStorage: boolean,
	mipCount: int32,
	declared: GPUTextureFormat | null,
	actual: GPUTextureFormat,
): string {
	if (!textureIsStorage) {
		return `bind group entry ${binding}: the view's texture lacks STORAGE_BINDING`;
	}
	if (mipCount != 1) {
		return `bind group entry ${binding}: a storage texture view takes exactly one mip`;
	}
	if (declared != null && declared != actual) {
		return `bind group entry ${binding}: the shader declares storage format '${declared}' ` +
			`and the view's texture is '${actual}'`;
	}
	return "";
}

export function checkedBindGroupIndex(index: int32): void { refuse(bindGroupIndexRefusal(index)); }

export function checkedBindGroupSet(
	index: int32,
	record: BindGroupRecord,
	dynamicOffsets: Readonly<Span<uint32>>,
	alignment: uint32,
): void {
	refuse(
		bindGroupSetRefusal(index, record.group, record.dynamicCount, dynamicOffsets, alignment),
	);
	refuse(dynamicRoomRefusal(record.dynamicRoom, record.dynamicCount, dynamicOffsets));
}

export function checkedStorageEntry(
	entry: GPUBindGroupEntry,
	bufferIsStorage: boolean,
	bufferSize: int64,
	alignment: int64,
	limit: int64,
): void {
	refuse(storageEntryRefusal(entry, bufferIsStorage, bufferSize, alignment, limit));
}

export function shaderBindingAt(
	shader: ShaderRecord,
	group: int32,
	binding: int32,
	kind: BindingKind,
): int32 {
	for (let i = 0; i < shader.bindingCount; i++) {
		if (
			shader.bindings[i].kind == kind &&
			addressesBinding(group, binding, shader.bindings[i].binding, kind)
		) {
			return i;
		}
	}
	return -1;
}

@noinline function notABinding(group: int32, entry: GPUBindGroupEntry, what: string): never {
	stop(
		`bind group ${group} entry ${entry.binding} (${what}) is not a binding of the ` +
			"pipeline's shader",
	);
}

export function uniformEntryBytes(entry: GPUBindGroupEntry, shader: ShaderRecord): int64 {
	const u = shaderBindingAt(shader, GPU_UNIFORM_GROUP, entry.binding, BindingKind.Uniform);
	if (u < 0) { notABinding(GPU_UNIFORM_GROUP, entry, "buffer"); }
	return entry.size == 0 ? shader.bindings[u].size as int64 : entry.size;
}

// The entry against the shader's own reflection, as sokol checks apply_bindings against
// shd->cmn.views (sokol_gfx.h:25196) and shd->cmn.samplers (sokol_gfx.h:25268). Returns the index
// of the shader binding it fills.
export function checkedBindGroupEntry(
	entry: GPUBindGroupEntry,
	group: int32,
	shader: ShaderRecord,
): int32 {
	const limits = cachedLimits();
	if (entry.buffer.id != 0) {
		const b = bufferRecords.slotIndex(entry.buffer.id);
		const u = shaderBindingAt(shader, group, entry.binding, BindingKind.Uniform);
		if (u >= 0) {
			const usage = hasFlag(bufferRecords.slots[b].usage, GPUBufferUsage.UNIFORM as int32);
			checkedUniformEntry(
				entry,
				usage,
				bufferRecords.slots[b].size,
				shader.bindings[u].size,
				limits.minUniformBufferOffsetAlignment as int64,
			);
			return u;
		}
		const s = shaderBindingAt(shader, group, entry.binding, BindingKind.StorageBuffer);
		if (s < 0) { notABinding(group, entry, "buffer"); }
		const usage = hasFlag(bufferRecords.slots[b].usage, GPUBufferUsage.STORAGE as int32);
		checkedStorageEntry(
			entry,
			usage,
			bufferRecords.slots[b].size,
			limits.minStorageBufferOffsetAlignment as int64,
			limits.maxStorageBufferBindingSize,
		);
		return s;
	}
	if (entry.textureView.id != 0) {
		const v = viewRecords.slotIndex(entry.textureView.id);
		const t = shaderBindingAt(shader, group, entry.binding, BindingKind.Texture);
		if (t >= 0) {
			const sampled = textureRecords.record(viewRecords.slots[v].texture);
			checkedSampledView(
				entry.binding,
				hasFlag(sampled.usage, GPUTextureUsage.TEXTURE_BINDING as int32),
			);
			refuse(
				float32FilterableRefusal(
					entry.binding,
					shader.bindings[t].sampleType ?? "",
					sampled.format,
					cachedFeatures().has("float32-filterable"),
				),
			);
			refuse(
				depthViewRefusal(
					entry.binding,
					shader.bindings[t].sampleType ?? "",
					sampled.format,
				),
			);
			return t;
		}
		const s = shaderBindingAt(shader, group, entry.binding, BindingKind.StorageTexture);
		if (s < 0) { notABinding(group, entry, "texture"); }
		checkedStorageView(entry.binding, v, shader.bindings[s].storageFormat);
		return s;
	}
	const sampler = samplerRecords.slotIndex(entry.sampler.id);
	const s = shaderBindingAt(shader, group, entry.binding, BindingKind.Sampler);
	if (s < 0) { notABinding(group, entry, "sampler"); }
	refuse(
		comparisonSamplerRefusal(
			entry.binding,
			shader.bindings[s].samplerType ?? "filtering",
			samplerRecords.slots[sampler].comparison,
		),
	);
	return s;
}

// sokol_gfx.h:25225 (a depth sample type needs a depth image) and WebGPU createBindGroup.
export function depthViewRefusal(
	binding: int32,
	sampleType: string,
	format: GPUTextureFormat,
): string {
	if (sampleType != "depth" || isDepthFormat(format)) { return ""; }
	return `bind group entry ${binding}: the shader binding samples 'depth' and the view's ` +
		`texture is '${format}', which holds no depth`;
}

// sokol_gfx.h:25279-25281 and WebGPU createBindGroup: a comparison binding takes a sampler made
// with a compare function, and every other binding a sampler made without one.
export function comparisonSamplerRefusal(
	binding: int32,
	samplerType: string,
	comparison: boolean,
): string {
	if (samplerType == "comparison" && !comparison) {
		return `bind group entry ${binding}: the shader binding is a comparison sampler and the ` +
			"sampler has no compare function";
	}
	if (samplerType != "comparison" && comparison) {
		return `bind group entry ${binding}: the shader binding is a '${samplerType}' sampler ` +
			"and the sampler has a compare function, which only a comparison binding takes";
	}
	return "";
}

// WebGPU "Texture Format Capabilities": r32float, rg32float and rgba32float sample as
// unfilterable-float unless the device has float32-filterable, and "createBindGroup" requires a
// view's format to match the layout's sample type, so a 'float' binding (the one a filtering
// sampler pairs with) refuses such a view. Follows wgpu-core device/resource.rs
// texture_use_parameters (the Float { filterable: true } arm) and wgpu-types
// TextureFormat::sample_type.
export function float32FilterableRefusal(
	binding: int32, sampleType: string, format: GPUTextureFormat, float32Filterable: boolean,
): string {
	if (sampleType != "float" || float32Filterable) { return ""; }
	if (format != "r32float" && format != "rg32float" && format != "rgba32float") { return ""; }
	return `bind group entry ${binding}: the shader binding samples '${format}' as 'float', ` +
		"which a filtering sampler needs, and this device lacks float32-filterable; declare " +
		"the binding unfilterable_float with a non-filtering sampler";
}

export function checkedSampledView(binding: int32, textureIsSampled: boolean): void {
	refuse(sampledViewRefusal(binding, textureIsSampled));
}
export function checkedStorageView(
	binding: int32,
	v: int32,
	declared: GPUTextureFormat | null,
): void {
	const texture = textureRecords.record(viewRecords.slots[v].texture);
	const storage = hasFlag(texture.usage, GPUTextureUsage.STORAGE_BINDING as int32);
	refuse(
		storageViewRefusal(
			binding,
			storage,
			viewRecords.slots[v].mipCount,
			declared,
			texture.format,
		),
	);
}

export function entryOf<T>(group: T, binding: int32): int32 {
	for (let e = 0; e < group.entryCount; e++) {
		if (group.entries[e].binding == binding) { return e; }
	}
	stop(`a bound bind group has no entry for binding ${binding}`);
}
