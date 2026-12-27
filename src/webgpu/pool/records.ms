import {
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_DYNAMIC_OFFSETS,
	GPU_MAX_SHADER_BINDINGS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
} from "../types/constants.ms";
import { GPUShaderAttribute } from "../types/descriptors.ms";
import {
	GPUIndexFormat,
	GPUSamplerBindingType,
	GPUTextureFormat,
	GPUTextureSampleType,
	GPUTextureViewDimension,
} from "../types/names.ms";
import { BindingKind } from "../types/bindingKind.ms";

export struct BufferRecord {
	id: uint32;
	size: int64;
	usage: int32;
	writtenFrame: int64;
	writtenEnd: int64;
	writtenExtent: int64;
	usedFrame: int64;
	transient: boolean;
	mapMode: int32;
	mapOffset: int64;
	mapSize: int64;
}

export struct TextureRecord {
	id: uint32;
	width: int32;
	height: int32;
	format: GPUTextureFormat;
	usage: int32;
	sampleCount: int32;
	mipLevels: int32;
	layers: int32;
	volume: boolean;
	cube: boolean;
	arrayBinding: boolean;
	swapchainView: uint32;
	readFrame: int64;
}

export struct ViewRecord {
	id: uint32;
	texture: uint32;
	dimension: GPUTextureViewDimension;
	baseMip: int32;
	mipCount: int32;
	baseLayer: int32;
	layerCount: int32;
	attachable: boolean;
	swapchain: boolean;
}

export struct VertexBufferRecord {
	stride: int32;
	lastStride: int32;
	instance: boolean;
}

export struct PipelineRecord {
	id: uint32;
	shader: uint32;
	vertexSlots: int32;
	vertexBuffers: VertexBufferRecord[GPU_MAX_VERTEX_BUFFERS];
	groups: int32;
	layouts: uint32[2];
	label: string | null;
	compute: boolean;
	readsInstanceIndex: boolean;
	readsVertexIndex: boolean;
	strip: boolean;
	stripIndexFormat: GPUIndexFormat | null;
}

export struct ShaderBindingRecord {
	binding: int32;
	kind: BindingKind;
	size: int32;
	sampleType: GPUTextureSampleType | null;
	samplerType: GPUSamplerBindingType | null;
	storageFormat: GPUTextureFormat | null;
}

export struct ShaderRecord {
	id: uint32;
	compute: boolean;
	bindings: ShaderBindingRecord[GPU_MAX_SHADER_BINDINGS];
	bindingCount: int32;
	groups: int32;
	readsInstanceIndex: boolean;
	readsVertexIndex: boolean;
	attributes: GPUShaderAttribute[GPU_MAX_VERTEX_ATTRIBUTES];
}

export struct LayoutRecord {
	id: uint32;
	pipeline: uint32;
	group: int32;
}

export struct BindGroupRecord {
	id: uint32;
	group: int32;
	pipeline: uint32;
	dynamicCount: int32;
	dynamicIndex: int32[GPU_MAX_BIND_GROUP_ENTRIES];
	dynamicRoom: int64[GPU_MAX_DYNAMIC_OFFSETS];
	buffers: uint32[GPU_MAX_BIND_GROUP_ENTRIES];
	textures: uint32[GPU_MAX_BIND_GROUP_ENTRIES];
	entryEnd: int32;
}

export struct IdRecord { id: uint32; }

export struct SamplerRecord {
	id: uint32;
	comparison: boolean;
}

export enum QueryState {
	Unwritten,
	Open,
	Written,
}

export struct QuerySetRecord {
	id: uint32;
	timestamp: boolean;
	count: int32;
	state: Vec<QueryState>;
	usedPass: Vec<int64>;
}
