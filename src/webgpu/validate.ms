import {
	BindingKind,
	GPUBindGroupDescriptor,
	GPUBindGroupEntry,
	GPUBuffer,
	GPUBufferUsage,
	GPUCanvasConfiguration,
	GPUColorWrite,
	GPUPrimitiveState,
	GPURenderPassDescriptor,
	GPUQuerySetDescriptor,
	GPURenderPipelineDescriptor,
	GPUSamplerDescriptor,
	GPUShaderModuleDescriptor,
	GPUSupportedFeatures,
	GPUSupportedLimits,
	GPUExtent3D,
	GPUIndexFormat,
	GPUPassTimestampWrites,
	GPUTexelCopyTextureInfo,
	GPUTextureDescriptor,
	GPUTextureFormat,
	GPUTextureUsage,
	GPUTextureViewDescriptor,
	GPUVertexBufferLayout,
	GPU_DRAW_INDEXED_INDIRECT_STRIDE,
	GPU_MAX_ANISOTROPY,
	GPU_MAX_BIND_GROUP_ENTRIES,
	GPU_MAX_DYNAMIC_OFFSETS,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPU_MAX_SHADER_BINDINGS,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
	checkedBufferCopy,
	checkedTexelCopyRegion,
	checkedTextureToTextureCopy,
	checkedTimestampWrites,
	checkedResolveQuerySet,
	cubeViewRefusal,
	compressionFeature,
	depthSliceRefusal,
	featureBit,
	firstInstanceRefusal,
	isCompressedFormat,
	labelOf,
	noDepthSliceRefusal,
	passExtentRefusal,
	refuse,
	resolveTargetRefusal,
	singleSubresourceRefusal,
	samplerMaxLod,
	shaderBindingsRefusal,
	shaderStageRefusal,
	stop,
	textureFormatFacts,
	vertexFormatBaseType,
	vertexFormatSize,
	vertexOffsetRefusal,
	view3dRefusal,
	viewLayersRefusal,
	viewMipsRefusal,
} from "./types.ms";
import {
	BindGroupRecord,
	BufferRecord,
	PipelineRecord,
	QuerySetRecord,
	QueryState,
	ShaderRecord,
	TextureRecord,
	VertexBufferRecord,
	ViewRecord,
	bindGroupRecords,
	bufferRecords,
	pipelineRecords,
	querySetRecords,
	record,
	samplerRecords,
	shaderRecords,
	textureRecords,
	viewRecords,
} from "./pool.ms";

// The checks every backend repeats, once, above the backends: device.ms calls them before it
// calls backend.X, so a fifth backend gets them without copying. They stay on in release.
// A refusal function is pure and returns "" or the message; the checked* wrappers stop with it.

export const PASS_NONE: int32 = 0;
export const PASS_RENDER: int32 = 1;
export const PASS_COMPUTE: int32 = 2;

// One open command encoder: Void's backends record on one native encoder, so a second one is refused.
// The pass record rides here too: what a pass has set and its occlusion query, which WebGPU
// resets at every pass. `serial` counts passes for the life of the device so that a query index
// a backend remembers as used names the pass that used it.
export struct EncoderState {
	open: boolean;
	pass: int32;
	depth: int32;
	base: int32;
	serial: int64;
	pipelineSet: boolean;
	indexSet: boolean;
	occlusionSet: uint32;
	occlusionOpen: boolean;
	occlusionIndex: int32;
	width: int32;
	height: int32;
}

function passName(kind: int32): string { return kind == PASS_RENDER ? "render" : "compute"; }

export function createRefusal(this ref s: EncoderState): string {
	if (s.open) { return "createCommandEncoder with the frame's encoder not yet finished"; }
	s = { open: true, serial: s.serial };
	return "";
}

export function finishRefusal(this ref s: EncoderState): string {
	if (s.pass != PASS_NONE) { return `finish with a ${passName(s.pass)} pass still open`; }
	if (s.depth != 0) { return `finish with ${s.depth} debug groups still open`; }
	if (!s.open) { return "finish without createCommandEncoder"; }
	s = { open: false, serial: s.serial };
	return "";
}

export function beginPassRefusal(this ref s: EncoderState, kind: int32): string {
	const call = kind == PASS_RENDER ? "beginRenderPass" : "beginComputePass";
	if (s.pass != PASS_NONE) { return `${call} with a pass already open`; }
	if (!s.open) { return `${call} without createCommandEncoder`; }
	s.pass = kind;
	s.base = s.depth;
	s.serial += 1;
	s.pipelineSet = false;
	s.indexSet = false;
	s.occlusionSet = 0;
	s.occlusionOpen = false;
	return "";
}

export function endPassRefusal(this ref s: EncoderState, kind: int32): string {
	if (s.pass != kind) { return `end without an open ${passName(kind)} pass`; }
	if (s.depth != s.base) { return `end with ${s.depth - s.base} debug groups still open`; }
	if (s.occlusionOpen) { return "end with an occlusion query still open"; }
	s.pass = PASS_NONE;
	s.base = 0;
	s.pipelineSet = false;
	s.indexSet = false;
	s.occlusionSet = 0;
	return "";
}

export function inPassRefusal(this s: EncoderState, kind: int32, call: string): string {
	return s.pass == kind ? "" : `${call} outside a ${passName(kind)} pass`;
}

// A copy or a query resolve records on the encoder between passes.
export function outsidePassRefusal(this s: EncoderState, call: string): string {
	if (s.pass != PASS_NONE) { return `${call} inside a pass`; }
	return s.open ? "" : `${call} without createCommandEncoder`;
}

export function pushGroupRefusal(this ref s: EncoderState): string {
	if (!s.open) { return "pushDebugGroup without createCommandEncoder"; }
	s.depth += 1;
	return "";
}

// A pass cannot pop a group it did not push: `base` is the depth the open pass began at.
export function popGroupRefusal(this ref s: EncoderState): string {
	if (!s.open) { return "popDebugGroup without createCommandEncoder"; }
	if (s.depth <= s.base) { return "popDebugGroup without a matching pushDebugGroup"; }
	s.depth -= 1;
	return "";
}

export function markerRefusal(this s: EncoderState): string {
	return s.open ? "" : "insertDebugMarker without createCommandEncoder";
}

export function attachOcclusion(this ref s: EncoderState, set: uint32): void { s.occlusionSet = set; }
export function markPipeline(this ref s: EncoderState): void { s.pipelineSet = true; }
export function markIndexBuffer(this ref s: EncoderState): void { s.indexSet = true; }

// A draw or a dispatch names the call; a pass that never set a pipeline has none, whatever an earlier pass set.
export function pipelineSetRefusal(this s: EncoderState, call: string): string {
	return s.pipelineSet ? "" : `${call} without setPipeline`;
}

export function drawRefusal(this s: EncoderState, call: string, indexed: boolean): string {
	if (!s.pipelineSet) { return `${call} without setPipeline`; }
	if (indexed && !s.indexSet) { return `${call} without setIndexBuffer`; }
	return "";
}

export function beginOcclusionRefusal(this ref s: EncoderState, queryIndex: int32): string {
	if (s.occlusionSet == 0) { return "beginOcclusionQuery needs GPURenderPassDescriptor.occlusionQuerySet"; }
	if (s.occlusionOpen) { return "beginOcclusionQuery with an occlusion query already open"; }
	s.occlusionOpen = true;
	s.occlusionIndex = queryIndex;
	return "";
}

export function endOcclusionRefusal(this ref s: EncoderState): string {
	if (!s.occlusionOpen) { return "endOcclusionQuery without an open occlusion query"; }
	s.occlusionOpen = false;
	return "";
}

export function occlusionRangeRefusal(queryIndex: int32, count: int32): string {
	if (queryIndex < 0 || queryIndex >= count) { return `beginOcclusionQuery index ${queryIndex} is outside the query set of ${count}`; }
	return "";
}

// `lastPass` is the serial of the pass the backend last saw use this index; 0 is never.
export function occlusionReuseRefusal(this s: EncoderState, queryIndex: int32, lastPass: int64): string {
	return lastPass == s.serial ? `beginOcclusionQuery index ${queryIndex} was already used in this pass` : "";
}

export function occlusionSetKindRefusal(isTimestampSet: boolean): string {
	return isTimestampSet ? "GPURenderPassDescriptor.occlusionQuerySet is a timestamp set: an occlusion set is required" : "";
}

export function shutdownRefusal(this s: EncoderState): string {
	return s.pass == PASS_NONE ? "" : `shutdown with a ${passName(s.pass)} pass still open`;
}

let encoder: EncoderState = { open: false };
let deviceLimits: GPUSupportedLimits = { maxBindGroups: 0 };
let deviceFeatures: GPUSupportedFeatures = { bits: 0 };
let canvas: GPUCanvasConfiguration = { format: "rgba8unorm", depthFormat: "depth32float", sampleCount: 1 };
let frame: int64 = 0;

// What the open pass has set, once for every backend: sokol keeps cur_pass and cur_pip in the
// generic layer (sokol_gfx.h:7707-7721, set at 27307); WebGPU sets vertex buffers and bind groups in separate
// calls where sokol takes them in one, so their ids are kept here too and a backend keeps only
// its native handles.
export struct BoundFacts {
	pipeline: uint32;
	vertexBuffers: uint32[GPU_MAX_VERTEX_BUFFERS];
	vertexOffsets: int64[GPU_MAX_VERTEX_BUFFERS];
	indexBuffer: uint32;
	indexOffset: int64;
	indexFormat: GPUIndexFormat | null;
	bindGroups: uint32[2];
	dynamicOffsets: uint32[GPU_MAX_DYNAMIC_OFFSETS];
	vertexSet: int32;
	groupSet: int32;
	stale: int32;
	vertexLimit: int64;
	instanceLimit: int64;
	indexLimit: int64;
	vertexUsed: int32;
	instanceUsed: int32;
}

const UNBOUNDED_RANGE: int64 = 1 << 40;

export const ASPECT_GROUPS = 1;
export const ASPECT_VERTEX = 2;
export const ASPECT_INDEX = 4;
export const ASPECT_ALL = 7;

export let boundFacts: BoundFacts = { pipeline: 0 };

@inline export function occlusionSetId(): uint32 { return encoder.occlusionSet; }
@inline export function occlusionQueryIndex(): int32 { return encoder.occlusionIndex; }
@inline export function passSerial(): int64 { return encoder.serial; }
@inline export function renderPassOpen(): boolean { return encoder.pass == PASS_RENDER; }
@inline export function computePassOpen(): boolean { return encoder.pass == PASS_COMPUTE; }
@inline export function openDebugGroups(): int32 { return encoder.depth; }

@inline export function cachedLimits(): GPUSupportedLimits { return deviceLimits; }
@inline export function cachedFeatures(): GPUSupportedFeatures { return deviceFeatures; }
@inline export function cachedCanvas(): GPUCanvasConfiguration { return canvas; }
@inline export function currentFrame(): int64 { return frame; }

export function resetEncoder(): void { encoder = { open: false }; }
export function cacheLimits(limits: GPUSupportedLimits): void { deviceLimits = limits; }
export function cacheFeatures(features: GPUSupportedFeatures): void { deviceFeatures = features; }
export function resetFrame(): void { frame = 0; }
export function advanceFrame(): void { frame += 1; }

export function canvasRefusal(color: string, depth: string | null, sampleCount: int32): string {
	if (color == "") { return "NativeEnvironment.colorFormat is required"; }
	if (isDepthFormat(color)) { return `NativeEnvironment.colorFormat '${color}' is not supported`; }
	if (depth != null && !isDepthFormat(depth)) { return `NativeEnvironment.depthFormat '${depth}' is not supported`; }
	if (sampleCount < 0) { return `NativeEnvironment.sampleCount ${sampleCount} is negative`; }
	return "";
}

export function cacheCanvas(colorFormat: GPUTextureFormat, depthFormat: GPUTextureFormat | null, sampleCount: int32): void {
	refuse(canvasRefusal(colorFormat, depthFormat, sampleCount));
	canvas = { format: colorFormat, depthFormat: depthFormat, sampleCount: sampleCount == 0 ? 1 : sampleCount };
}
export function attachOcclusionSet(set: uint32): void { encoder.attachOcclusion(set); }
export function markPipelineSet(pipeline: uint32): void {
	encoder.markPipeline();
	if (boundFacts.pipeline == pipeline) { return; }
	boundFacts.pipeline = pipeline;
	boundFacts.stale = ASPECT_ALL;
}

export function vertexSlotRefusal(slot: int32): string {
	return slot < 0 || slot >= GPU_MAX_VERTEX_BUFFERS ? `setVertexBuffer slot ${slot} is outside the ${GPU_MAX_VERTEX_BUFFERS} vertex buffer slots` : "";
}

export function markVertexSet(slot: int32, buffer: uint32, offset: int64): void {
	refuse(vertexSlotRefusal(slot));
	boundFacts.vertexBuffers[slot] = buffer;
	boundFacts.vertexSet = buffer == 0 ? boundFacts.vertexSet & ~(1 << slot) : boundFacts.vertexSet | (1 << slot);
	boundFacts.vertexOffsets[slot] = offset;
	boundFacts.stale |= ASPECT_VERTEX;
}

export function markIndexSet(buffer: uint32, format: GPUIndexFormat, offset: int64): void {
	encoder.markIndexBuffer();
	boundFacts.indexFormat = format;
	boundFacts.indexBuffer = buffer;
	boundFacts.indexOffset = offset;
	boundFacts.stale |= ASPECT_INDEX;
}

// The pass already holds this live group with these offsets, so a set would change nothing
// (Dawn BindGroupTracker::OnSetBindGroup, Bevy TrackedRenderPass::set_bind_group).
export function bindGroupRedundant(index: int32, bindGroup: uint32, dynamicOffsets: Readonly<Span<uint32>>): boolean {
	if (bindGroup == 0 || boundFacts.bindGroups[index] != bindGroup || !bindGroupRecords.alive(bindGroup)) { return false; }
	if (dynamicOffsets.length == 0) { return true; }
	if (index != GPU_UNIFORM_GROUP) { return false; }
	for (let i = 0; i < (dynamicOffsets.length as int32); i++) {
		if (boundFacts.dynamicOffsets[i] != dynamicOffsets[i]) { return false; }
	}
	return true;
}

export function markBindGroupSet(index: int32, bindGroup: uint32, dynamicOffsets: Readonly<Span<uint32>>): void {
	if (boundFacts.bindGroups[index] != bindGroup) {
		boundFacts.bindGroups[index] = bindGroup;
		boundFacts.stale |= ASPECT_GROUPS;
		boundFacts.groupSet = bindGroup == 0 ? boundFacts.groupSet & ~(1 << index) : boundFacts.groupSet | (1 << index);
	}
	if (bindGroup == 0 || index != GPU_UNIFORM_GROUP) { return; }
	const count = bindGroupRecords.slots[bindGroupRecords.slotIndex(bindGroup)].dynamicCount;
	for (let i = 0; i < count; i++) { boundFacts.dynamicOffsets[i] = dynamicOffsets[i]; }
}
export function checkedPipelineSet(call: string): void { refuse(encoder.pipelineSetRefusal(call)); }
// Dawn ValidateOperation (CommandBufferStateTracker.cpp:513-530) and its lazy aspects (:339, :791-854):
// each aspect a draw needs (bind groups, vertex buffers, index buffer) is judged once and stays
// out of `stale` until a set call touches that aspect; the shader module and the pipeline are
// live handles that can die between draws, so they are read on every draw.
export function checkedDrawState(call: string, indexed: boolean): void {
	const stale = boundFacts.stale & (indexed ? ASPECT_ALL : ASPECT_GROUPS | ASPECT_VERTEX);
	if (stale != 0) { refuse(encoder.drawRefusal(call, indexed)); }
	const p = pipelineRecords.slotIndex(boundFacts.pipeline);
	if (!shaderRecords.alive(pipelineRecords.slots[p].shader)) {
		stop(`the shader module of GPURenderPipeline ${boundFacts.pipeline} was destroyed`);
	}
	if (stale == 0) { return; }
	const groups = (stale & ASPECT_GROUPS) != 0 ? pipelineRecords.slots[p].groups : 0;
	refuse(boundRefusal((stale & ASPECT_VERTEX) != 0 ? pipelineRecords.slots[p].vertexSlots : 0, groups, false));
	if (groups != 0) { checkGroupOwners(groups, false); markGroupsRead(groups); }
	if ((stale & ASPECT_VERTEX) != 0) { markVertexRead(pipelineRecords.slots[p].vertexSlots); }
	if ((stale & ASPECT_INDEX) != 0) { markBufferRead(boundFacts.indexBuffer); }
	if ((stale & ASPECT_INDEX) != 0) { refuse(stripDrawRefusal(pipelineRecords.slots[p].strip, pipelineRecords.slots[p].stripIndexFormat == boundFacts.indexFormat)); }
	if ((stale & ASPECT_VERTEX) != 0) { limitVertexRanges(p); }
	if ((stale & ASPECT_INDEX) != 0) { limitIndexRange(); }
	boundFacts.stale &= ~stale;
}

// WebGPU draw and drawIndexed: every vertex and index a draw fetches lies inside the range bound
// to its slot (Dawn CommandBufferStateTracker.cpp:405-510, RenderEncoderBase.cpp:136-190). An
// indexed draw checks only its instance-step slots, since its indices pick the vertices.
export function drawSignRefusal(call: string, indexed: boolean, count: int32, instanceCount: int32, first: int32, firstInstance: int32): string {
	if (count >= 0 && instanceCount >= 0 && first >= 0 && firstInstance >= 0) { return ""; }
	const unsigned = indexed ? ["indexCount", "instanceCount", "firstIndex", "firstInstance"] : ["vertexCount", "instanceCount", "firstVertex", "firstInstance"];
	const values = [count, instanceCount, first, firstInstance];
	for (let i = 0; i < 4; i++) {
		if (values[i] < 0) { return `${call} with ${unsigned[i]} ${values[i]}: WebGPU takes it as unsigned`; }
	}
	return "";
}

export function vertexRangeRefusal(call: string, slot: int32, layout: VertexBufferRecord, boundSize: int64, first: int32, count: int32): string {
	const strideCount = (first as int64) + (count as int64);
	if (strideCount == 0) { return ""; }
	const required = layout.stride == 0 ? layout.lastStride as int64 : (strideCount - 1) * (layout.stride as int64) + (layout.lastStride as int64);
	if (required <= boundSize) { return ""; }
	const step = layout.instance ? "instance" : "vertex";
	return `${call} ${step} range (first ${first}, count ${count}) needs ${required} bytes of the vertex buffer at slot ${slot}, which has ${boundSize} bound`;
}

export function indexRangeRefusal(call: string, format: GPUIndexFormat | null, boundSize: int64, firstIndex: int32, indexCount: int32): string {
	if (format == null) { return `${call} has no index buffer bound`; }
	const required = ((firstIndex as int64) + (indexCount as int64)) * (format == "uint32" ? 4 : 2);
	if (required <= boundSize) { return ""; }
	return `${call} index range (first ${firstIndex}, count ${indexCount}, ${format}) needs ${required} bytes of the index buffer, which has ${boundSize} bound`;
}

function boundSize(buffer: uint32, offset: int64): int64 { return bufferRecords.slots[bufferRecords.slotIndex(buffer)].size - offset; }

// The strides a bound range holds, judged when its aspect was (wgpu render.rs:583-590 update_limits and
// :507, :525 validate_*_limit; Dawn CommandBufferStateTracker.cpp:405-510): a draw then compares
// first + count with a limit. A destroyed buffer gets the limit that no non-empty draw passes, so
// the slow path below names it as it always did.
function strideLimit(layout: VertexBufferRecord, bound: int64): int64 {
	if (bound < (layout.lastStride as int64)) { return 0; }
	if (layout.stride == 0) { return UNBOUNDED_RANGE; }
	return (bound - (layout.lastStride as int64)) / (layout.stride as int64) + 1;
}

function limitVertexRanges(p: int32): void {
	let vertex = UNBOUNDED_RANGE;
	let instance = UNBOUNDED_RANGE;
	let instanceUsed = 0;
	for (let slot = 0; slot < GPU_MAX_VERTEX_BUFFERS; slot++) {
		if ((pipelineRecords.slots[p].vertexSlots & (1 << slot)) == 0) { continue; }
		const id = boundFacts.vertexBuffers[slot];
		const layout = pipelineRecords.slots[p].vertexBuffers[slot];
		const limit = bufferRecords.alive(id) ? strideLimit(layout, boundSize(id, boundFacts.vertexOffsets[slot])) : 0;
		if (layout.instance) {
			instanceUsed |= 1 << slot;
			if (limit < instance) { instance = limit; }
		} else if (limit < vertex) {
			vertex = limit;
		}
	}
	boundFacts.vertexLimit = vertex;
	boundFacts.instanceLimit = instance;
	boundFacts.vertexUsed = pipelineRecords.slots[p].vertexSlots;
	boundFacts.instanceUsed = instanceUsed;
}

function limitIndexRange(): void {
	const id = boundFacts.indexBuffer;
	if (!bufferRecords.alive(id)) { boundFacts.indexLimit = -1; return; }
	boundFacts.indexLimit = boundSize(id, boundFacts.indexOffset) / (boundFacts.indexFormat == "uint32" ? 4 : 2);
}

function boundBuffersAlive(slots: int32): boolean {
	for (let slot = 0; slot < GPU_MAX_VERTEX_BUFFERS; slot++) {
		if ((slots & (1 << slot)) != 0 && !bufferRecords.alive(boundFacts.vertexBuffers[slot])) { return false; }
	}
	return true;
}

export function checkedDrawRange(call: string, indexed: boolean, count: int32, instanceCount: int32, first: int32, firstInstance: int32): void {
	const instances = (firstInstance as int64) + (instanceCount as int64);
	const fits = (first as int64) + (count as int64) <= (indexed ? boundFacts.indexLimit : boundFacts.vertexLimit);
	if (fits && count >= 0 && instanceCount >= 0 && first >= 0 && firstInstance >= 0 && instances <= boundFacts.instanceLimit
		&& boundBuffersAlive(indexed ? boundFacts.instanceUsed : boundFacts.vertexUsed)
		&& (!indexed || bufferRecords.alive(boundFacts.indexBuffer))) { return; }
	refuse(drawSignRefusal(call, indexed, count, instanceCount, first, firstInstance));
	if (indexed) {
		refuse(indexRangeRefusal(call, boundFacts.indexFormat, boundSize(boundFacts.indexBuffer, boundFacts.indexOffset), first, count));
	}
	const p = pipelineRecords.slotIndex(boundFacts.pipeline);
	for (let slot = 0; slot < GPU_MAX_VERTEX_BUFFERS; slot++) {
		if ((pipelineRecords.slots[p].vertexSlots & (1 << slot)) == 0) { continue; }
		const instance = pipelineRecords.slots[p].vertexBuffers[slot].instance;
		if (indexed && !instance) { continue; }
		const size = boundSize(boundFacts.vertexBuffers[slot], boundFacts.vertexOffsets[slot]);
		refuse(vertexRangeRefusal(call, slot, pipelineRecords.slots[p].vertexBuffers[slot], size,
			instance ? firstInstance : first, instance ? instanceCount : count));
	}
}

export function checkedDispatchBound(): void {
	const groups = pipelineRecords.slots[pipelineRecords.slotIndex(boundFacts.pipeline)].groups;
	refuse(boundRefusal(0, groups, true));
	if ((boundFacts.stale & ASPECT_GROUPS) == 0) { return; }
	checkGroupOwners(groups, true);
	markGroupsRead(groups);
	boundFacts.stale &= ~ASPECT_GROUPS;
}

// WebGPU (Validate encoder bind groups): a bind group is group-equivalent with the pipeline's layout
// only when it was made from that pipeline's own getBindGroupLayout, since every layout here is a
// default layout with that pipeline as its [[exclusivePipeline]]. Checked when the pipeline or a group was set.
export function groupOwnerRefusal(bindGroup: uint32, index: int32, owner: uint32, bound: uint32, compute: boolean): string {
	if (owner == bound) { return ""; }
	return `bind group ${bindGroup} (group ${index}) was made for ${compute ? "GPUComputePipeline" : "GPURenderPipeline"} ${owner}, not the bound pipeline ${bound}`;
}

function checkGroupOwners(groups: int32, compute: boolean): void {
	for (let index = 0; index <= GPU_RESOURCE_GROUP; index++) {
		if ((groups & (1 << index)) == 0) { continue; }
		const id = boundFacts.bindGroups[index];
		refuse(groupOwnerRefusal(id, index, bindGroupRecords.slots[bindGroupRecords.slotIndex(id)].pipeline, boundFacts.pipeline, compute));
	}
}

// A slot or group the pipeline reads and the pass never set, as sokol refuses it at apply_bindings
// (sokol_gfx.h:25153 VALIDATE_ABND_EXPECTED_VBUF, 25196 views and 25268 samplers).
export function boundRefusal(vertexSlots: int32, groups: int32, compute: boolean): string {
	const missingGroups = groups & ~boundFacts.groupSet;
	if (missingGroups != 0) {
		const group = (missingGroups & 1) != 0 ? GPU_UNIFORM_GROUP : GPU_RESOURCE_GROUP;
		return `the ${compute ? "compute pipeline" : "pipeline"} reads bind group ${group}, which is not set`;
	}
	const missingSlots = vertexSlots & ~boundFacts.vertexSet;
	if (missingSlots != 0) {
		return `the pipeline reads vertex buffer ${(missingSlots & 1) != 0 ? 0 : 1}, which is not set`;
	}
	return "";
}

export function vertexBufferRecordOf(layout: GPUVertexBufferLayout): VertexBufferRecord {
	let lastStride = 0;
	for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
		const format = layout.attributes[a].format;
		if (format == null) { continue; }
		const end = layout.attributes[a].offset + vertexFormatSize(format);
		if (end > lastStride) { lastStride = end; }
	}
	return { stride: layout.arrayStride, lastStride: lastStride, instance: layout.stepMode == "instance" };
}

export function vertexSlotsOf(descriptor: GPURenderPipelineDescriptor): int32 {
	let slots = 0;
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		if (descriptor.vertex.buffers[b].arrayStride != 0) { slots |= 1 << b; }
		for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
			if (descriptor.vertex.buffers[b].attributes[a].format != null) { slots |= 1 << b; }
		}
	}
	return slots;
}

export function checkedBeginOcclusion(queryIndex: int32): void { refuse(encoder.beginOcclusionRefusal(queryIndex)); }
export function checkedEndOcclusion(): void { refuse(encoder.endOcclusionRefusal()); }
export function checkedOcclusionRange(queryIndex: int32, count: int32): void { refuse(occlusionRangeRefusal(queryIndex, count)); }
export function checkedOcclusionReuse(queryIndex: int32, lastPass: int64): void { refuse(encoder.occlusionReuseRefusal(queryIndex, lastPass)); }
export function checkedOcclusionSetKind(isTimestampSet: boolean): void { refuse(occlusionSetKindRefusal(isTimestampSet)); }
export function checkedShutdown(): void { refuse(encoder.shutdownRefusal()); }
export function checkedCreateEncoder(): void { refuse(encoder.createRefusal()); }
export function checkedFinish(): void { refuse(encoder.finishRefusal()); }
export function checkedBeginPass(kind: int32): void {
	refuse(encoder.beginPassRefusal(kind));
	resetBoundFacts();
}

function resetBoundFacts(): void {
	boundFacts.pipeline = 0;
	for (let slot = 0; slot < GPU_MAX_VERTEX_BUFFERS; slot++) { boundFacts.vertexBuffers[slot] = 0; }
	boundFacts.indexBuffer = 0;
	boundFacts.bindGroups[GPU_UNIFORM_GROUP] = 0;
	boundFacts.bindGroups[GPU_RESOURCE_GROUP] = 0;
	boundFacts.vertexSet = 0;
	boundFacts.groupSet = 0;
	boundFacts.stale = ASPECT_ALL;
}
export function checkedEndPass(kind: int32): void { refuse(encoder.endPassRefusal(kind)); }
export function checkedOutsidePass(call: string): void { refuse(encoder.outsidePassRefusal(call)); }
export function checkedPushGroup(): void { refuse(encoder.pushGroupRefusal()); }
export function checkedPopGroup(): void { refuse(encoder.popGroupRefusal()); }
export function checkedMarker(): void { refuse(encoder.markerRefusal()); }

@inline export function checkedInPass(kind: int32, call: string): void {
	if (encoder.pass != kind) { stop(encoder.inPassRefusal(kind, call)); }
}

// A shader binding lives in the group its kind names, so a bind group entry addresses only the
// bindings of its own group: group 1 binding 0 is not the uniform block at binding 0.
export function groupOfKind(kind: BindingKind): int32 {
	return kind == BindingKind.Uniform ? GPU_UNIFORM_GROUP : GPU_RESOURCE_GROUP;
}

export function addressesBinding(group: int32, entryBinding: int32, binding: int32, kind: BindingKind): boolean {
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
		return `bind group entry ${entry.binding} offset ${entry.offset} is not a multiple of ${alignment}`;
	}
	if (entry.offset + (blockSize as int64) > bufferSize) {
		return `bind group entry ${entry.binding} offset ${entry.offset} overruns its buffer`;
	}
	if (entry.size != 0 && entry.size < (blockSize as int64)) {
		return `bind group entry ${entry.binding} size ${entry.size} is below its block of ${blockSize}`;
	}
	return "";
}

export function checkedUniformEntry(entry: GPUBindGroupEntry, bufferIsUniform: boolean, bufferSize: int64, blockSize: int32, alignment: int64): void {
	refuse(uniformEntryRefusal(entry, bufferIsUniform, bufferSize, blockSize, alignment));
}

// WebGPU lets a mappable buffer carry only the one copy usage that matches its map direction.
export function bufferRefusal(size: int64, usage: int32): string {
	const mapRead = GPUBufferUsage.MAP_READ as int32;
	const mapWrite = GPUBufferUsage.MAP_WRITE as int32;
	if (size <= 0) { return "GPUBufferDescriptor.size must be positive"; }
	if ((usage & mapRead) != 0 && usage != (mapRead | (GPUBufferUsage.COPY_DST as int32))) {
		return "GPUBufferUsage MAP_READ combines only with COPY_DST";
	}
	if ((usage & mapWrite) != 0 && usage != (mapWrite | (GPUBufferUsage.COPY_SRC as int32))) {
		return "GPUBufferUsage MAP_WRITE combines only with COPY_SRC";
	}
	return "";
}

export function isDepthFormat(format: string): boolean {
	return format == "depth16unorm" || format == "depth32float" || format == "depth24plus-stencil8";
}

export function isStencilFormat(format: string): boolean {
	return format == "depth24plus-stencil8";
}

export function isIntegerFormat(format: string): boolean {
	return format == "r32uint" || format == "rgba8uint" || format == "rgba8sint" || format == "rgba16uint" || format == "rgba32uint";
}

// `limits` is the backend's own query. The rules run in the order a descriptor is read: size,
// layers, the mip chain the largest side allows, multisample, then format against dimension.
export function textureRefusal(descriptor: GPUTextureDescriptor, limits: GPUSupportedLimits): string {
	const texture = textureRecordOf(0, descriptor);
	const width = texture.width;
	const height = texture.height;
	const volume = texture.volume;
	if (width <= 0 || height <= 0) { return "GPUTextureDescriptor.size needs a positive width and height"; }
	if (descriptor.size.depthOrArrayLayers < 0) { return "GPUTextureDescriptor.size.depthOrArrayLayers is negative"; }
	const layers = texture.layers;
	const largestSide = volume ? Math.max(Math.max(width, height), layers) : Math.max(width, height);
	const sideLimit = volume ? limits.maxTextureDimension3D : limits.maxTextureDimension2D;
	if (largestSide > sideLimit || (!volume && layers > limits.maxTextureArrayLayers)) {
		return `GPUTextureDescriptor.size ${width}x${height}x${layers} is over the limits ${sideLimit} per side and ${limits.maxTextureArrayLayers} array layers`;
	}
	const mipLevels = texture.mipLevels;
	let possible = 1;
	while ((largestSide >> possible) > 0) { possible += 1; }
	if (mipLevels < 1 || mipLevels > possible) {
		return `GPUTextureDescriptor.mipLevelCount ${mipLevels} is outside 1..${possible} for a ${width}x${height} texture`;
	}
	const sampleCount = texture.sampleCount;
	if (sampleCount > 1 && (volume || layers > 1 || mipLevels > 1)) {
		return "WebGPU allows a multisampled texture only as a 2d texture with one mip level and one array layer";
	}
	if (sampleCount > 1 && (descriptor.usage & (GPUTextureUsage.RENDER_ATTACHMENT as int32)) == 0) {
		return "a multisampled texture must be a RENDER_ATTACHMENT";
	}
	if (volume && isDepthFormat(descriptor.format)) { return "WebGPU allows a depth or stencil format only on a 2d texture"; }
	const transient = GPUTextureUsage.TRANSIENT_ATTACHMENT as int32;
	if ((descriptor.usage & transient) != 0 && (volume || descriptor.usage != (transient | (GPUTextureUsage.RENDER_ATTACHMENT as int32)))) {
		return "GPUTextureUsage TRANSIENT_ATTACHMENT combines only with RENDER_ATTACHMENT, on a 2d texture";
	}
	return "";
}

export function textureRecordOf(id: uint32, descriptor: GPUTextureDescriptor): TextureRecord {
	const width = descriptor.size.width;
	const height = descriptor.size.height;
	const dimension = descriptor.dimension;
	const volume = dimension == "3d";
	const layers = descriptor.size.depthOrArrayLayers == 0 ? 1 : descriptor.size.depthOrArrayLayers;
	const sampleCount = descriptor.sampleCount == 0 ? 1 : descriptor.sampleCount;
	return {
		id: id,
		width: width,
		height: height,
		format: descriptor.format,
		usage: descriptor.usage,
		sampleCount: sampleCount,
		mipLevels: descriptor.mipLevelCount == 0 ? 1 : descriptor.mipLevelCount,
		layers: layers,
		volume: volume,
		cube: cubeCapable(volume, layers, width, height, descriptor.usage, sampleCount),
		arrayBinding: descriptor.textureBindingViewDimension == "2d-array",
		swapchainView: 0,
		readFrame: -1,
	};
}

export function bufferRewriteRefusal(buffer: BufferRecord, member: string, offset: int64, frame: int64): string {
	if (buffer.writtenFrame == frame && offset < buffer.writtenEnd) {
		return `${member} at ${offset} on GPUBuffer ${buffer.id} rewrites bytes this frame already wrote, up to ${buffer.writtenEnd}`;
	}
	return "";
}

export function writeBufferRefusal(buffer: BufferRecord, offset: int64, bytes: int64, frame: int64): string {
	if (buffer.mapMode != 0) { return `writeBuffer on GPUBuffer ${buffer.id}, which is mapped`; }
	if ((buffer.usage & (GPUBufferUsage.COPY_DST as int32)) == 0) { return `GPUBuffer ${buffer.id} was created without COPY_DST`; }
	if (offset < 0 || offset + bytes > buffer.size) { return `writeBuffer of ${bytes} bytes at ${offset} overruns GPUBuffer ${buffer.id} of ${buffer.size}`; }
	if ((offset & 3) != 0) { return `writeBuffer offset ${offset} is not a multiple of 4`; }
	if (!buffer.transient && buffer.usedFrame == frame) {
		return `writeBuffer on GPUBuffer ${buffer.id} after a command this frame read it: write it before its first use in the frame, or create it transient`;
	}
	return bufferRewriteRefusal(buffer, "writeBuffer", offset, frame);
}

export function checkedBuffer(size: int64, usage: int32): void { refuse(bufferRefusal(size, usage)); }
export function checkedWriteBuffer(index: int32, offset: int64, bytes: int64): void { refuse(writeBufferRefusal(bufferRecords.slots[index], offset, bytes, frame)); }
export function checkedBufferRewrite(index: int32, member: string, offset: int64): void { refuse(bufferRewriteRefusal(bufferRecords.slots[index], member, offset, frame)); }

// Runs after the backend's write: a backend reads writtenFrame to tell a frame's first write (sokol_gfx.h:27536).
export function markBufferWritten(index: int32, offset: int64, bytes: int64): void {
	bufferRecords.slots[index].writtenFrame = frame;
	bufferRecords.slots[index].writtenEnd = offset + bytes;
	bufferRecords.slots[index].writtenExtent = Math.max(bufferRecords.slots[index].writtenExtent, offset + bytes);
}

export function replacesWrittenBytes(index: int32, offset: int64, bytes: int64): boolean {
	return offset == 0 && bytes >= bufferRecords.slots[index].writtenExtent;
}

// After a command of the frame uses a buffer, a writeBuffer to it is refused unless it is transient,
// and after one reads a texture, a writeTexture to it is refused, so an immediate backend and a recording one
// draw the same frame.
export function markBufferUsed(id: uint32): void {
	if (id != 0) { bufferRecords.slots[bufferRecords.slotIndex(id)].usedFrame = frame; }
}

export function markBufferRead(id: uint32): void {
	if (id == 0) { return; }
	const index = bufferRecords.slotIndex(id);
	if (bufferRecords.slots[index].transient && bufferRecords.slots[index].writtenFrame != frame) {
		stop(`transient GPUBuffer ${id} is read in a frame that has not written it`);
	}
	bufferRecords.slots[index].usedFrame = frame;
}

export function markTextureRead(id: uint32): void {
	if (id != 0) { textureRecords.slots[textureRecords.slotIndex(id)].readFrame = frame; }
}

export function markLoadedAttachments(descriptor: GPURenderPassDescriptor): void {
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const attachment = descriptor.colorAttachments[i];
		if (attachment.view.id != 0 && attachment.loadOp == "load") { markTextureRead(viewRecords.record(attachment.view.id).texture); }
	}
	const depth = descriptor.depthStencilAttachment;
	if (depth.view.id != 0 && (depth.depthLoadOp == "load" || depth.stencilLoadOp == "load")) {
		markTextureRead(viewRecords.record(depth.view.id).texture);
	}
}

export function textureReadThisFrame(id: uint32): boolean {
	return textureRecords.record(id).readFrame == frame;
}

export function writeTextureRefusal(texture: TextureRecord, call: string, frame: int64): string {
	if (texture.readFrame == frame) {
		return `${call} on GPUTexture ${texture.id} after a command this frame read it: write it before its first use in the frame, or write a texture no command read this frame`;
	}
	return "";
}

export function textureWriteRefusal(id: uint32, call: string): string {
	return writeTextureRefusal(textureRecords.record(id), call, frame);
}

export function checkedWriteTexture(id: uint32, call: string): void { refuse(textureWriteRefusal(id, call)); }

export function entryTexturesOf(descriptor: GPUBindGroupDescriptor): uint32[GPU_MAX_BIND_GROUP_ENTRIES] {
	let textures: uint32[GPU_MAX_BIND_GROUP_ENTRIES] = [0];
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		const view = descriptor.entries[i].textureView.id;
		if (view != 0) { textures[i] = viewRecords.record(view).texture; }
	}
	return textures;
}

function markGroupsRead(groups: int32): void {
	for (let index = 0; index <= GPU_RESOURCE_GROUP; index++) {
		if ((groups & (1 << index)) == 0) { continue; }
		const group = bindGroupRecords.slotIndex(boundFacts.bindGroups[index]);
		for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
			markBufferRead(bindGroupRecords.slots[group].buffers[i]);
			markTextureRead(bindGroupRecords.slots[group].textures[i]);
		}
	}
}

function markVertexRead(slots: int32): void {
	for (let slot = 0; slot < GPU_MAX_VERTEX_BUFFERS; slot++) {
		if ((slots & (1 << slot)) != 0) { markBufferRead(boundFacts.vertexBuffers[slot]); }
	}
}
// Dawn Texture.cpp:430-441: without texture-compression-unaligned level 0 is a multiple of the block.
export function compressedTextureRefusal(descriptor: GPUTextureDescriptor, features: GPUSupportedFeatures): string {
	const format: string = descriptor.format;
	const feature = compressionFeature(format);
	if (feature == null) { return ""; }
	if ((features.bits & featureBit(feature)) == 0) { return `texture format ${format} needs the feature ${feature}, which this device does not have`; }
	const block = textureFormatFacts(format, "GPUTextureDescriptor.format", "device").blockSide;
	const width = descriptor.size.width;
	const height = descriptor.size.height;
	if (width % block != 0 || height % block != 0) { return `a texture of ${format}, ${width}x${height}, is not whole ${block}x${block} blocks`; }
	const drawn = (GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.STORAGE_BINDING as int32);
	if (descriptor.dimension == "3d" || descriptor.sampleCount > 1 || (descriptor.usage & drawn) != 0) {
		return `a texture of ${format} is 2d, single-sampled and only sampled and copied to`;
	}
	return "";
}

export function checkedTexture(descriptor: GPUTextureDescriptor, limits: GPUSupportedLimits): void {
	refuse(textureRefusal(descriptor, limits));
	refuse(compressedTextureRefusal(descriptor, deviceFeatures));
}

// The descriptor-only rules of a shader module: one kind of code, each binding's stages and group,
// the binding counts a bind group holds, a uniform block's size against the uniform limit, the
// integer textures' samplers, and the workgroup against the compute limits.
export function shaderModuleRefusal(descriptor: GPUShaderModuleDescriptor, limits: GPUSupportedLimits): string {
	const compute = descriptor.computeCode != "" || descriptor.computeBytecode.length > 0;
	if (compute && (descriptor.vertexCode != "" || descriptor.fragmentCode != "" || descriptor.vertexBytecode.length > 0 || descriptor.fragmentBytecode.length > 0)) {
		return "a GPUShaderModule is either a compute module or a vertex and fragment module";
	}
	if (descriptor.bindings.length > GPU_MAX_SHADER_BINDINGS) {
		return `a shader module declares ${descriptor.bindings.length} bindings, over the limit of ${GPU_MAX_SHADER_BINDINGS}`;
	}
	const bindings = shaderBindingsRefusal(descriptor.bindings, compute, limits.maxUniformBufferBindingSize);
	if (bindings != "") { return bindings; }
	const stages = shaderStageRefusal(descriptor.bindings, compute, limits);
	if (stages != "") { return stages; }
	const x = descriptor.workgroupSize[0];
	const y = descriptor.workgroupSize[1];
	const z = descriptor.workgroupSize[2];
	if (compute && (x > limits.maxComputeWorkgroupSizeX || y > limits.maxComputeWorkgroupSizeY
		|| z > limits.maxComputeWorkgroupSizeZ || x * y * z > limits.maxComputeInvocationsPerWorkgroup)) {
		return `workgroupSize ${x}x${y}x${z} is over the limits ${limits.maxComputeWorkgroupSizeX}x${limits.maxComputeWorkgroupSizeY}x${limits.maxComputeWorkgroupSizeZ} and ${limits.maxComputeInvocationsPerWorkgroup} invocations`;
	}
	return "";
}

export function isStripTopology(topology: string | null): boolean {
	return topology == "line-strip" || topology == "triangle-strip";
}

// createRenderPipeline: unclippedDepth is valid only on a device with "depth-clip-control".
export function unclippedDepthRefusal(primitive: GPUPrimitiveState, depthClipControl: boolean): string {
	if (primitive.unclippedDepth && !depthClipControl) {
		return "primitive.unclippedDepth needs the 'depth-clip-control' feature, which this device does not have";
	}
	return "";
}

// createRenderPipeline: polygonMode "line" is valid only on a device with "polygon-mode-line".
export function polygonModeRefusal(primitive: GPUPrimitiveState, polygonModeLine: boolean): string {
	const mode: string = primitive.polygonMode ?? "fill";
	if (mode != "fill" && mode != "line") {
		return `primitive.polygonMode '${mode}' is not supported`;
	}
	if (mode == "line" && !polygonModeLine) {
		return "primitive.polygonMode 'line' needs the 'polygon-mode-line' feature, which this device does not have";
	}
	return "";
}

export function primitiveRefusal(primitive: GPUPrimitiveState): string {
	const format = primitive.stripIndexFormat;
	if (format != null && !isStripTopology(primitive.topology)) {
		return `primitive.stripIndexFormat '${format}' needs a strip topology`;
	}
	return "";
}

export function resolvedRenderPipeline(descriptor: GPURenderPipelineDescriptor): GPURenderPipelineDescriptor {
	let resolved = descriptor;
	if (resolved.multisample.count == 0) { resolved.multisample.count = 1; }
	return resolved;
}

export function stencilMask(mask: uint32 | null): uint32 { return mask ?? 0xFFFFFFFF; }
export function colorWriteBits(mask: int32 | null): int32 { return mask ?? GPUColorWrite.ALL as int32; }
export function stencil8Mask(mask: uint32 | null): int32 { return (stencilMask(mask) & 0xFF) as int32; }

// A depth bias only offsets triangles, and its slope and clamp are finite numbers (Dawn
// RenderPipeline.cpp:342-343, :390-400).
export function depthBiasRefusal(descriptor: GPURenderPipelineDescriptor): string {
	const depth = descriptor.depthStencil;
	if (!Number.isFinite(depth.depthBiasSlopeScale)) { return `depthStencil.depthBiasSlopeScale ${depth.depthBiasSlopeScale} is not a finite number`; }
	if (!Number.isFinite(depth.depthBiasClamp)) { return `depthStencil.depthBiasClamp ${depth.depthBiasClamp} is not a finite number`; }
	const biased = depth.depthBias != 0 || depth.depthBiasSlopeScale != 0.0 || depth.depthBiasClamp != 0.0;
	const topology = descriptor.primitive.topology;
	if (biased && (topology == "point-list" || topology == "line-list" || topology == "line-strip")) {
		return `a depth bias on primitive.topology '${topology}': only triangles take one`;
	}
	return "";
}

export function renderPipelineRefusal(descriptor: GPURenderPipelineDescriptor): string {
	if (descriptor.fragment.module.id != descriptor.vertex.module.id) {
		return "vertex and fragment stages come from one GPUShaderModule in Void";
	}
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const format = descriptor.fragment.targets[i].format;
		if (descriptor.fragment.targets[i].blendEnabled && format != null && isIntegerFormat(format)) { return `fragment.targets[${i}] blends ${format}, an integer format`; }
	}
	const bias = depthBiasRefusal(descriptor);
	if (bias != "") { return bias; }
	const clip = unclippedDepthRefusal(descriptor.primitive, (deviceFeatures.bits & featureBit("depth-clip-control")) != 0);
	if (clip != "") { return clip; }
	const polygon = polygonModeRefusal(descriptor.primitive, (deviceFeatures.bits & featureBit("polygon-mode-line")) != 0);
	if (polygon != "") { return polygon; }
	return primitiveRefusal(descriptor.primitive);
}

// A backend passes whether its module holds compute code: the module record is the backend's own.
export function renderModuleRefusal(moduleIsCompute: boolean): string {
	return moduleIsCompute ? "a compute GPUShaderModule cannot make a GPURenderPipeline" : "";
}

export function computeModuleRefusal(moduleIsCompute: boolean, entry: string, moduleEntry: string): string {
	if (!moduleIsCompute) { return "createComputePipeline needs a GPUShaderModule made with computeCode"; }
	if (entry != moduleEntry) { return `compute.entryPoint '${entry}' differs from the module's computeEntryPoint '${moduleEntry}'`; }
	return "";
}

export function computePipelineRefusal(pipeline: uint32, isCompute: boolean): string {
	return isCompute ? "" : `GPUPipeline ${pipeline} is not a compute pipeline`;
}

export function renderPassPipelineRefusal(pipeline: uint32, isCompute: boolean): string {
	return isCompute ? `GPUPipeline ${pipeline} is a compute pipeline: setPipeline on a render pass takes a render pipeline` : "";
}

export function drawOffsetRefusal(pipeline: PipelineRecord, call: string, vertexMember: string, vertexOffset: int32, firstInstance: int32): string {
	if (firstInstance != 0 && pipeline.readsInstanceIndex) { return firstInstanceRefusal(call, labelOf(pipeline.label), firstInstance); }
	if (vertexOffset != 0 && pipeline.readsVertexIndex) { return vertexOffsetRefusal(call, labelOf(pipeline.label), vertexMember, vertexOffset); }
	return "";
}

export function checkedDrawOffsets(call: string, vertexMember: string, vertexOffset: int32, firstInstance: int32): void {
	refuse(drawOffsetRefusal(pipelineRecords.slots[pipelineRecords.slotIndex(boundFacts.pipeline)], call, vertexMember, vertexOffset, firstInstance));
}

export function drawIndirectRefusal(call: string, buffer: uint32, usage: int32, bufferSize: int64, offset: int64, drawCount: int32): string {
	if ((usage & (GPUBufferUsage.INDIRECT as int32)) == 0) { return `${call}: GPUBuffer ${buffer} was created without INDIRECT`; }
	if (drawCount < 0) { return `${call} with maxDrawCount ${drawCount}: the count cannot be negative`; }
	if (offset < 0 || offset % 4 != 0 || offset + (drawCount as int64) * GPU_DRAW_INDEXED_INDIRECT_STRIDE > bufferSize) {
		return `${call} offset ${offset} is not a multiple of 4 with ${drawCount} records of ${GPU_DRAW_INDEXED_INDIRECT_STRIDE} bytes inside GPUBuffer ${buffer} of ${bufferSize}`;
	}
	return "";
}

export function indirectPipelineRefusal(pipeline: PipelineRecord, call: string): string {
	if (pipeline.readsInstanceIndex) {
		return `${call} on pipeline ${labelOf(pipeline.label)}: the vertex stage reads instance_index, which backends count from different bases, and an indirect record sets its firstInstance on the GPU`;
	}
	if (pipeline.readsVertexIndex) {
		return `${call} on pipeline ${labelOf(pipeline.label)}: the vertex stage reads vertex_index, which backends count from different bases, and an indirect record sets its baseVertex on the GPU`;
	}
	return "";
}

export function indirectFeatureRefusal(call: string, firstInstance: boolean): string {
	if (firstInstance) { return ""; }
	return `${call} on a device without 'indirect-first-instance': a record's firstInstance would be undefined there`;
}

// The checks of a record that holds counts alone.
export function checkedDrawCounted(call: string, buffer: uint32, offset: int64, drawCount: int32): void {
	checkedDrawState(call, true);
	const b = bufferRecords.slotIndex(buffer);
	refuse(drawIndirectRefusal(call, buffer, bufferRecords.slots[b].usage, bufferRecords.slots[b].size, offset, drawCount));
}

export function checkedDrawIndirect(call: string, buffer: uint32, offset: int64, drawCount: int32): void {
	checkedDrawCounted(call, buffer, offset, drawCount);
	refuse(indirectPipelineRefusal(pipelineRecords.slots[pipelineRecords.slotIndex(boundFacts.pipeline)], call));
	refuse(indirectFeatureRefusal(call, (deviceFeatures.bits & featureBit("indirect-first-instance")) != 0));
}

// `matches` is whether the pipeline's strip index format is the bound index format; none never matches.
export function stripDrawRefusal(strip: boolean, matches: boolean): string {
	if (strip && !matches) { return "an indexed strip draw needs primitive.stripIndexFormat equal to the setIndexBuffer format"; }
	return "";
}

export function samplerRefusal(descriptor: GPUSamplerDescriptor): string {
	const mag: string = descriptor.magFilter ?? "";
	const min: string = descriptor.minFilter ?? "";
	const mip: string = descriptor.mipmapFilter ?? "";
	if (descriptor.maxAnisotropy < 0) { return `GPUSamplerDescriptor.maxAnisotropy ${descriptor.maxAnisotropy} is below 1`; }
	if (descriptor.maxAnisotropy > 1 && (mag != "linear" || min != "linear" || mip != "linear")) {
		return "GPUSamplerDescriptor.maxAnisotropy above 1 needs linear magFilter, minFilter and mipmapFilter";
	}
	if (descriptor.lodMinClamp < 0) { return `GPUSamplerDescriptor.lodMinClamp ${descriptor.lodMinClamp} is negative`; }
	const maxLod = samplerMaxLod(descriptor.lodMaxClamp);
	if (maxLod < descriptor.lodMinClamp) { return `GPUSamplerDescriptor.lodMaxClamp ${maxLod} is below lodMinClamp ${descriptor.lodMinClamp}`; }
	return "";
}

// WebGPU createSampler: the used maxAnisotropy is clamped to what the platform supports.
export function clampedAnisotropy(maxAnisotropy: int32): int32 {
	return maxAnisotropy == 0 ? 1 : Math.min(maxAnisotropy, GPU_MAX_ANISOTROPY);
}

export function querySetRefusal(descriptor: GPUQuerySetDescriptor, timestamps: boolean): string {
	const kind: string = descriptor.type ?? "";
	if (kind != "timestamp" && kind != "occlusion") { return `GPUQuerySetDescriptor.type '${kind}' is neither 'timestamp' nor 'occlusion'`; }
	if (descriptor.count < 1 || descriptor.count > 4096) { return `GPUQuerySetDescriptor.count ${descriptor.count} is outside 1..4096`; }
	if (kind == "timestamp" && !timestamps) { return "this device has no timestamp queries: features().has('timestamp-query') is false"; }
	return "";
}

export function queriesWrittenRefusal(set: QuerySetRecord, firstQuery: int32, queryCount: int32): string {
	for (let i = firstQuery; i < firstQuery + queryCount; i++) {
		if (set.state[i] == QueryState.Unwritten) { return `resolveQuerySet: query ${i} was never written`; }
		if (set.state[i] == QueryState.Open) { return `resolveQuerySet: query ${i} is still open`; }
	}
	return "";
}

export function scissorRefusal(x: int32, y: int32, width: int32, height: int32, passWidth: int32, passHeight: int32): string {
	if (x < 0 || y < 0 || width < 0 || height < 0 || (x as int64) + (width as int64) > (passWidth as int64) || (y as int64) + (height as int64) > (passHeight as int64)) {
		return `setScissorRect ${x},${y} ${width}x${height} lies outside the ${passWidth}x${passHeight} attachment`;
	}
	return "";
}

export function viewportRefusal(width: float32, height: float32, minDepth: float32, maxDepth: float32): string {
	if (width < 0 || height < 0 || minDepth < 0 || maxDepth > 1 || minDepth > maxDepth) {
		return `setViewport ${width}x${height} depth ${minDepth}..${maxDepth} is outside WebGPU's valid range`;
	}
	return "";
}

// `limit` is the backend's maxComputeWorkgroupsPerDimension.
export function dispatchRefusal(x: int32, y: int32, z: int32, limit: int32): string {
	if (x < 0 || y < 0 || z < 0 || x > limit || y > limit || z > limit) { return `dispatchWorkgroups ${x},${y},${z} is outside 0..${limit}`; }
	return "";
}

export function checkedShaderModule(descriptor: GPUShaderModuleDescriptor, limits: GPUSupportedLimits): void { refuse(shaderModuleRefusal(descriptor, limits)); }
export function checkedRenderPipeline(descriptor: GPURenderPipelineDescriptor): void {
	refuse(renderPipelineRefusal(descriptor));
	refuse(vertexInputRefusal(descriptor, shaderRecords.record(descriptor.vertex.module.id)));
}

// WebGPU createRenderPipeline: an attribute's format feeds the vertex input at its shaderLocation only
// when the format's base type is the input's scalar type, so a float input never reads uint bits.
export function vertexInputRefusal(descriptor: GPURenderPipelineDescriptor, shader: ShaderRecord): string {
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		for (let a = 0; a < GPU_MAX_VERTEX_ATTRIBUTES; a++) {
			const format = descriptor.vertex.buffers[b].attributes[a].format;
			if (format == null) { continue; }
			const location = descriptor.vertex.buffers[b].attributes[a].shaderLocation;
			for (let i = 0; i < GPU_MAX_VERTEX_ATTRIBUTES; i++) {
				const input = shader.attributes[i].baseType;
				if (input == null || shader.attributes[i].location != location) { continue; }
				const fed = vertexFormatBaseType(format);
				if (fed != input) {
					return `vertex.buffers[${b}].attributes[${a}] feeds ${format} (${fed}) to shader location ${location}, which the vertex stage reads as ${input}`;
				}
			}
		}
	}
	return "";
}
export function checkedRenderModule(moduleIsCompute: boolean): void { refuse(renderModuleRefusal(moduleIsCompute)); }
export function checkedComputeModule(moduleIsCompute: boolean, entry: string, moduleEntry: string): void { refuse(computeModuleRefusal(moduleIsCompute, entry, moduleEntry)); }
export function checkedComputePipeline(pipeline: uint32, isCompute: boolean): void { refuse(computePipelineRefusal(pipeline, isCompute)); }
export function checkedRenderPassPipeline(pipeline: uint32, isCompute: boolean): void { refuse(renderPassPipelineRefusal(pipeline, isCompute)); }
export function checkedSampler(descriptor: GPUSamplerDescriptor): void { refuse(samplerRefusal(descriptor)); }
export function checkedQuerySet(descriptor: GPUQuerySetDescriptor, timestamps: boolean): void { refuse(querySetRefusal(descriptor, timestamps)); }

export function checkedResolveQueries(querySet: uint32, firstQuery: int32, queryCount: int32, destination: uint32, destinationOffset: int64): void {
	const q = querySetRecords.slotIndex(querySet);
	const b = bufferRecords.slotIndex(destination);
	checkedResolveQuerySet(querySetRecords.slots[q].count, firstQuery, queryCount, destination, bufferRecords.slots[b].usage, bufferRecords.slots[b].size, destinationOffset);
	refuse(queriesWrittenRefusal(querySetRecords.slots[q], firstQuery, queryCount));
}

export function checkedPassQueries(member: string, writes: GPUPassTimestampWrites, occlusionSet: uint32): void {
	if (writes.querySet.id != 0) {
		const q = querySetRecords.slotIndex(writes.querySet.id);
		checkedTimestampWrites(member, writes, querySetRecords.slots[q].timestamp, querySetRecords.slots[q].count);
	}
	if (occlusionSet != 0) { checkedOcclusionSetKind(querySetRecords.slots[querySetRecords.slotIndex(occlusionSet)].timestamp); }
}

export function markTimestampsWritten(writes: GPUPassTimestampWrites): void {
	if (writes.querySet.id == 0) { return; }
	const q = querySetRecords.slotIndex(writes.querySet.id);
	if (writes.beginningOfPassWriteIndex >= 0) { querySetRecords.slots[q].state[writes.beginningOfPassWriteIndex] = QueryState.Written; }
	if (writes.endOfPassWriteIndex >= 0) { querySetRecords.slots[q].state[writes.endOfPassWriteIndex] = QueryState.Written; }
}

export function checkedOcclusionQuery(queryIndex: int32): void {
	const q = querySetRecords.slotIndex(encoder.occlusionSet);
	checkedOcclusionRange(queryIndex, querySetRecords.slots[q].count);
	checkedOcclusionReuse(queryIndex, querySetRecords.slots[q].usedPass[queryIndex]);
}

export function markOcclusionBegun(queryIndex: int32): void {
	const q = querySetRecords.slotIndex(encoder.occlusionSet);
	querySetRecords.slots[q].usedPass[queryIndex] = encoder.serial;
	querySetRecords.slots[q].state[queryIndex] = QueryState.Open;
}

export function markOcclusionEnded(): void {
	querySetRecords.slots[querySetRecords.slotIndex(encoder.occlusionSet)].state[encoder.occlusionIndex] = QueryState.Written;
}
export function checkedScissor(x: int32, y: int32, width: int32, height: int32): void { refuse(scissorRefusal(x, y, width, height, encoder.width, encoder.height)); }
export function checkedViewport(width: float32, height: float32, minDepth: float32, maxDepth: float32): void { refuse(viewportRefusal(width, height, minDepth, maxDepth)); }
export function checkedDispatch(x: int32, y: int32, z: int32, limit: int32): void { refuse(dispatchRefusal(x, y, z, limit)); }

// A view without a dimension takes its texture's; a 3d view needs a 3d texture and no other does.
export function resolvedViewDimension(dimension: string | null, volume: boolean, layers: int32): string {
	if (dimension != null) { return dimension; }
	return volume ? "3d" : (layers > 1 ? "2d-array" : "2d");
}

export function viewDimensionRefusal(name: string, volume: boolean, texture: uint32): string {
	if ((name == "3d") != volume) {
		return `GPUTextureViewDescriptor.dimension '${name}' does not match the ${volume ? "3d" : "2d"} GPUTexture ${texture}`;
	}
	return "";
}

export function checkedViewDimension(dimension: string | null, volume: boolean, layers: int32, texture: uint32): string {
	const name = resolvedViewDimension(dimension, volume, layers);
	refuse(viewDimensionRefusal(name, volume, texture));
	return name;
}

export function cubeCapable(volume: boolean, layers: int32, width: int32, height: int32, usage: int32, sampleCount: int32): boolean {
	return !volume && layers % 6 == 0 && width == height && (usage & (GPUTextureUsage.TEXTURE_BINDING as int32)) != 0 && sampleCount == 1;
}

export struct ViewRange {
	dimension: string;
	baseMip: int32;
	mipCount: int32;
	baseLayer: int32;
	layerCount: int32;
}

// A count of 0 is the rest of the texture; a 2d view is one layer, a cube six, a 3d view the whole volume.
export function resolvedViewRange(descriptor: GPUTextureViewDescriptor, mipLevels: int32, layers: int32, volume: boolean): ViewRange {
	const dimension = resolvedViewDimension(descriptor.dimension, volume, layers);
	const baseMip = descriptor.baseMipLevel;
	const mipCount = descriptor.mipLevelCount == 0 ? mipLevels - baseMip : descriptor.mipLevelCount;
	let layerCount = descriptor.arrayLayerCount;
	if (dimension == "2d" || dimension == "3d") { layerCount = 1; }
	if (dimension == "cube") { layerCount = 6; }
	if (layerCount == 0) { layerCount = layers - descriptor.baseArrayLayer; }
	const baseLayer = dimension == "3d" ? 0 : descriptor.baseArrayLayer;
	return { dimension: dimension, baseMip: baseMip, mipCount: mipCount, baseLayer: baseLayer, layerCount: layerCount };
}

// sokol _sg_validate_view_desc (sokol_gfx.h:24606), in its order: mips, dimension, layers, cube.
export function viewRangeRefusal(
	descriptor: GPUTextureViewDescriptor,
	range: ViewRange,
	texture: uint32,
	mipLevels: int32,
	layers: int32,
	volume: boolean,
	cube: boolean,
): string {
	const mips = viewMipsRefusal(texture, mipLevels, range.baseMip, range.mipCount);
	if (mips != "") { return mips; }
	const dimension = viewDimensionRefusal(range.dimension, volume, texture);
	if (dimension != "") { return dimension; }
	if (range.dimension == "3d") { return view3dRefusal(descriptor.baseArrayLayer, descriptor.arrayLayerCount); }
	const span = viewLayersRefusal(texture, layers, range.baseLayer, range.layerCount);
	if (span != "" || (range.dimension != "cube" && range.dimension != "cube-array")) { return span; }
	return cubeViewRefusal(texture, cube, range.baseLayer, range.layerCount);
}

export function checkedViewRange(
	descriptor: GPUTextureViewDescriptor,
	texture: uint32,
	mipLevels: int32,
	layers: int32,
	volume: boolean,
	cube: boolean,
): ViewRange {
	const range = resolvedViewRange(descriptor, mipLevels, layers, volume);
	refuse(viewRangeRefusal(descriptor, range, texture, mipLevels, layers, volume, cube));
	return range;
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
	if (madeFor != index) { return `setBindGroup(${index}) with a bind group made for group ${madeFor}`; }
	if ((dynamicOffsets.length as int32) != dynamicCount) {
		return `setBindGroup(${index}) takes ${dynamicCount} dynamic offsets, got ${dynamicOffsets.length}`;
	}
	for (let i = 0; i < dynamicCount; i++) {
		if (dynamicOffsets[i] % alignment != 0) { return `dynamic offset ${dynamicOffsets[i]} is not a multiple of ${alignment}`; }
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
export function entryBuffersOf(descriptor: GPUBindGroupDescriptor): uint32[GPU_MAX_BIND_GROUP_ENTRIES] {
	let buffers: uint32[GPU_MAX_BIND_GROUP_ENTRIES] = [0];
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) { buffers[i] = descriptor.entries[i].buffer.id; }
	return buffers;
}

export function dynamicIndexOf(descriptor: GPUBindGroupDescriptor): int32[GPU_MAX_BIND_GROUP_ENTRIES] {
	let ranks: int32[GPU_MAX_BIND_GROUP_ENTRIES] = [0];
	let stored = 0;
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		const buffer = descriptor.entries[i].buffer.id;
		if (buffer == 0 && descriptor.entries[i].textureView.id == 0 && descriptor.entries[i].sampler.id == 0) { continue; }
		if (buffer != 0) { ranks[stored] = dynamicRankOf(descriptor, descriptor.entries[i].binding); }
		stored += 1;
	}
	return ranks;
}

function dynamicRankOf(descriptor: GPUBindGroupDescriptor, binding: int32): int32 {
	let rank = 0;
	for (let j = 0; j < GPU_MAX_BIND_GROUP_ENTRIES; j++) {
		if (descriptor.entries[j].buffer.id != 0 && descriptor.entries[j].binding < binding) { rank += 1; }
	}
	return rank;
}

// The most each dynamic offset may add, by dynamic rank: what is left of the entry's buffer past
// its offset and the shader's uniform block, which setBindGroup holds the offset to.
export function dynamicRoomOf(descriptor: GPUBindGroupDescriptor, shader: ShaderRecord): int64[GPU_MAX_DYNAMIC_OFFSETS] {
	let room: int64[GPU_MAX_DYNAMIC_OFFSETS] = [0];
	for (let i = 0; i < GPU_MAX_BIND_GROUP_ENTRIES; i++) {
		const buffer = descriptor.entries[i].buffer.id;
		if (buffer == 0) { continue; }
		const binding = descriptor.entries[i].binding;
		const u = shaderBindingAt(shader, GPU_UNIFORM_GROUP, binding, BindingKind.Uniform);
		if (u < 0) { continue; }
		room[dynamicRankOf(descriptor, binding)] = bufferRecords.slots[bufferRecords.slotIndex(buffer)].size - descriptor.entries[i].offset - (shader.bindings[u].size as int64);
	}
	return room;
}

// WebGPU (GPURenderCommandsMixin.setBindGroup, "dynamic offset + binding size <= buffer size"):
// the offset is held to its entry's buffer when it is set, so a draw or dispatch need not look again.
export function dynamicRoomRefusal(room: int64[GPU_MAX_DYNAMIC_OFFSETS], dynamicCount: int32, dynamicOffsets: Readonly<Span<uint32>>): string {
	for (let i = 0; i < dynamicCount; i++) {
		if ((dynamicOffsets[i] as int64) > room[i]) { return `dynamic offset ${dynamicOffsets[i]} at index ${i} overruns its uniform buffer`; }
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
export function storageEntryRefusal(entry: GPUBindGroupEntry, bufferIsStorage: boolean, bufferSize: int64, alignment: int64, limit: int64): string {
	if (!bufferIsStorage) { return `bind group entry ${entry.binding} needs a STORAGE buffer`; }
	if (entry.offset < 0 || entry.offset % alignment != 0) {
		return `bind group entry ${entry.binding} offset ${entry.offset} is not a multiple of ${alignment}`;
	}
	const bytes = entryBytes(entry, bufferSize);
	if (bytes <= 0 || bytes % 4 != 0 || entry.offset + bytes > bufferSize) {
		return `bind group entry ${entry.binding} range ${entry.offset}+${bytes} is not a positive multiple of 4 inside its buffer of ${bufferSize}`;
	}
	if (bytes > limit) { return `bind group entry ${entry.binding} range of ${bytes} bytes is over the limit of ${limit}`; }
	return "";
}

export function sampledViewRefusal(binding: int32, textureIsSampled: boolean): string {
	return textureIsSampled ? "" : `bind group entry ${binding}: the view's texture lacks TEXTURE_BINDING`;
}

export function storageViewRefusal(binding: int32, textureIsStorage: boolean, mipCount: int32, declared: GPUTextureFormat | null, actual: GPUTextureFormat): string {
	if (!textureIsStorage) { return `bind group entry ${binding}: the view's texture lacks STORAGE_BINDING`; }
	if (mipCount != 1) { return `bind group entry ${binding}: a storage texture view takes exactly one mip`; }
	if (declared != null && declared != actual) {
		return `bind group entry ${binding}: the shader declares storage format '${declared}' and the view's texture is '${actual}'`;
	}
	return "";
}

export function checkedBindGroupIndex(index: int32): void { refuse(bindGroupIndexRefusal(index)); }

export function checkedBindGroupSet(index: int32, record: BindGroupRecord, dynamicOffsets: Readonly<Span<uint32>>, alignment: uint32): void {
	refuse(bindGroupSetRefusal(index, record.group, record.dynamicCount, dynamicOffsets, alignment));
	refuse(dynamicRoomRefusal(record.dynamicRoom, record.dynamicCount, dynamicOffsets));
}

export function checkedStorageEntry(entry: GPUBindGroupEntry, bufferIsStorage: boolean, bufferSize: int64, alignment: int64, limit: int64): void {
	refuse(storageEntryRefusal(entry, bufferIsStorage, bufferSize, alignment, limit));
}

export function shaderBindingAt(shader: ShaderRecord, group: int32, binding: int32, kind: BindingKind): int32 {
	for (let i = 0; i < shader.bindingCount; i++) {
		if (shader.bindings[i].kind == kind && addressesBinding(group, binding, shader.bindings[i].binding, kind)) { return i; }
	}
	return -1;
}

@noinline function notABinding(group: int32, entry: GPUBindGroupEntry, what: string): never {
	stop(`bind group ${group} entry ${entry.binding} (${what}) is not a binding of the pipeline's shader`);
}

// The entry against the shader's own reflection, as sokol checks apply_bindings against shd->cmn.views
// (sokol_gfx.h:25196) and shd->cmn.samplers (sokol_gfx.h:25268). Returns the index of the shader binding it fills.
export function checkedBindGroupEntry(entry: GPUBindGroupEntry, group: int32, shader: ShaderRecord): int32 {
	const limits = cachedLimits();
	if (entry.buffer.id != 0) {
		const b = bufferRecords.slotIndex(entry.buffer.id);
		const u = shaderBindingAt(shader, group, entry.binding, BindingKind.Uniform);
		if (u >= 0) {
			const usage = (bufferRecords.slots[b].usage & (GPUBufferUsage.UNIFORM as int32)) != 0;
			checkedUniformEntry(entry, usage, bufferRecords.slots[b].size, shader.bindings[u].size, limits.minUniformBufferOffsetAlignment as int64);
			return u;
		}
		const s = shaderBindingAt(shader, group, entry.binding, BindingKind.StorageBuffer);
		if (s < 0) { notABinding(group, entry, "buffer"); }
		const usage = (bufferRecords.slots[b].usage & (GPUBufferUsage.STORAGE as int32)) != 0;
		checkedStorageEntry(entry, usage, bufferRecords.slots[b].size, limits.minStorageBufferOffsetAlignment as int64, limits.maxStorageBufferBindingSize);
		return s;
	}
	if (entry.textureView.id != 0) {
		const v = viewRecords.slotIndex(entry.textureView.id);
		const t = shaderBindingAt(shader, group, entry.binding, BindingKind.Texture);
		if (t >= 0) {
			const sampled = textureRecords.record(viewRecords.slots[v].texture);
			checkedSampledView(entry.binding, (sampled.usage & (GPUTextureUsage.TEXTURE_BINDING as int32)) != 0);
			refuse(float32FilterableRefusal(entry.binding, shader.bindings[t].sampleType ?? "", sampled.format, (deviceFeatures.bits & featureBit("float32-filterable")) != 0));
			refuse(depthViewRefusal(entry.binding, shader.bindings[t].sampleType ?? "", sampled.format));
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
	refuse(comparisonSamplerRefusal(entry.binding, shader.bindings[s].samplerType ?? "filtering", samplerRecords.slots[sampler].comparison));
	return s;
}

// sokol_gfx.h:25225 (a depth sample type needs a depth image) and WebGPU createBindGroup.
export function depthViewRefusal(binding: int32, sampleType: string, format: GPUTextureFormat): string {
	if (sampleType != "depth" || isDepthFormat(format)) { return ""; }
	return `bind group entry ${binding}: the shader binding samples 'depth' and the view's texture is '${format}', which holds no depth`;
}

// sokol_gfx.h:25279-25281 and WebGPU createBindGroup: a comparison binding takes a sampler made
// with a compare function, and every other binding a sampler made without one.
export function comparisonSamplerRefusal(binding: int32, samplerType: string, comparison: boolean): string {
	if (samplerType == "comparison" && !comparison) {
		return `bind group entry ${binding}: the shader binding is a comparison sampler and the sampler has no compare function`;
	}
	if (samplerType != "comparison" && comparison) {
		return `bind group entry ${binding}: the shader binding is a '${samplerType}' sampler and the sampler has a compare function, which only a comparison binding takes`;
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
	return `bind group entry ${binding}: the shader binding samples '${format}' as 'float', which a filtering sampler needs, and this device lacks float32-filterable; declare the binding unfilterable_float with a non-filtering sampler`;
}

export function checkedSampledView(binding: int32, textureIsSampled: boolean): void { refuse(sampledViewRefusal(binding, textureIsSampled)); }
export function checkedStorageView(binding: int32, v: int32, declared: GPUTextureFormat | null): void {
	const texture = textureRecords.record(viewRecords.slots[v].texture);
	const storage = (texture.usage & (GPUTextureUsage.STORAGE_BINDING as int32)) != 0;
	refuse(storageViewRefusal(binding, storage, viewRecords.slots[v].mipCount, declared, texture.format));
}

export function checkedCopyRegion<T>(member: string, texture: T, info: GPUTexelCopyTextureInfo, size: GPUExtent3D): void {
	checkedTexelCopyRegion(member, texture.id, texture.width, texture.height, texture.mipLevels, texture.layers, texture.volume, info, size);
}

export function copyBufferRefusal(call: string, buffer: BufferRecord, source: boolean): string {
	const side = source ? "source" : "destination";
	const flag = source ? GPUBufferUsage.COPY_SRC as int32 : GPUBufferUsage.COPY_DST as int32;
	if ((buffer.usage & flag) == 0) { return `${call} ${side}: GPUBuffer ${buffer.id} was created without ${source ? "COPY_SRC" : "COPY_DST"}`; }
	if (buffer.mapMode != 0) { return `${call} ${side}: GPUBuffer ${buffer.id} is mapped`; }
	return "";
}

export function copyTextureRefusal(call: string, texture: TextureRecord, source: boolean): string {
	const side = source ? "source" : "destination";
	const flag = source ? GPUTextureUsage.COPY_SRC as int32 : GPUTextureUsage.COPY_DST as int32;
	if ((texture.usage & flag) == 0) { return `${call} ${side}: GPUTexture ${texture.id} was created without ${source ? "COPY_SRC" : "COPY_DST"}`; }
	if (texture.swapchainView == 0 && texture.sampleCount != 1) { return `${call} ${side}: GPUTexture ${texture.id} is multisampled`; }
	return "";
}

export function checkedCopyBuffer(call: string, buffer: GPUBuffer, source: boolean): void { refuse(copyBufferRefusal(call, bufferRecords.slots[bufferRecords.slotIndex(buffer.id)], source)); }

export function checkedCopyTexture(call: string, info: GPUTexelCopyTextureInfo, source: boolean, size: GPUExtent3D): void {
	const t = textureRecords.slotIndex(info.texture.id);
	refuse(copyTextureRefusal(call, textureRecords.slots[t], source));
	if (isCompressedFormat(textureRecords.slots[t].format)) {
		stop(`${call} of GPUTexture ${info.texture.id}, which is ${textureRecords.slots[t].format}: Void ports only writeTexture for a compressed format`);
	}
	checkedCopyRegion(`${call} ${source ? "source" : "destination"}`, textureRecords.slots[t], info, size);
}

export function checkedExternalImageCopy(sourceId: int32, sourceWidth: int32, sourceHeight: int32, destination: GPUTexelCopyTextureInfo, size: GPUExtent3D): void {
	const call = "copyExternalImageToTexture";
	checkedCopyTexture(call, destination, false, size);
	const texture = textureRecords.slots[textureRecords.slotIndex(destination.texture.id)];
	if ((texture.usage & (GPUTextureUsage.RENDER_ATTACHMENT as int32)) == 0) { stop(`${call} destination: GPUTexture ${texture.id} was created without RENDER_ATTACHMENT`); }
	if (texture.volume || texture.cube) { stop(`${call} destination: GPUTexture ${texture.id} is not a 2d texture`); }
	const format = texture.format;
	if (format != "rgba8unorm" && format != "rgba8unorm-srgb" && format != "bgra8unorm" && format != "bgra8unorm-srgb") {
		stop(`${call} destination: GPUTexture ${texture.id} is ${format}; Void copies an external image into rgba8unorm or bgra8unorm, with or without -srgb`);
	}
	if (size.depthOrArrayLayers != 1) { stop(`${call} size.depthOrArrayLayers ${size.depthOrArrayLayers}, which must be 1`); }
	if (size.width > sourceWidth || size.height > sourceHeight) {
		stop(`${call} of ${size.width}x${size.height} overruns external image ${sourceId}, ${sourceWidth}x${sourceHeight}`);
	}
}

export function checkedBufferToBuffer(source: GPUBuffer, sourceOffset: int64, destination: GPUBuffer, destinationOffset: int64, size: int64): void {
	checkedCopyBuffer("copyBufferToBuffer", source, true);
	checkedCopyBuffer("copyBufferToBuffer", destination, false);
	checkedBufferCopy(source.id, bufferRecords.slots[bufferRecords.slotIndex(source.id)].size, sourceOffset, destination.id, bufferRecords.slots[bufferRecords.slotIndex(destination.id)].size, destinationOffset, size);
}

export function checkedTextureToTexture(source: GPUTexelCopyTextureInfo, destination: GPUTexelCopyTextureInfo, size: GPUExtent3D): void {
	checkedCopyTexture("copyTextureToTexture", source, true, size);
	checkedCopyTexture("copyTextureToTexture", destination, false, size);
	const from = textureRecords.slotIndex(source.texture.id);
	const to = textureRecords.slotIndex(destination.texture.id);
	checkedTextureToTextureCopy(source, destination, size, textureRecords.slots[from].format, textureRecords.slots[to].format, textureRecords.slots[from].volume, textureRecords.slots[to].volume, isDepthFormat(textureRecords.slots[from].format), textureRecords.slots[from].width, textureRecords.slots[from].height);
}

export function entryOf<T>(group: T, binding: int32): int32 {
	for (let e = 0; e < group.entryCount; e++) {
		if (group.entries[e].binding == binding) { return e; }
	}
	stop(`a bound bind group has no entry for binding ${binding}`);
}

// A view used as a render attachment. `width`, `height` and `layers` are
// the texture's own; `single` is one mip of one layer; `volume` is a 3d view.
export struct AttachmentFacts {
	texture: uint32;
	depth: boolean;
	stencil: boolean;
	renderable: boolean;
	transient: boolean;
	single: boolean;
	volume: boolean;
	baseMip: int32;
	width: int32;
	height: int32;
	layers: int32;
	sampleCount: int32;
}

export struct RenderPassFacts {
	colors: AttachmentFacts[GPU_MAX_COLOR_ATTACHMENTS];
	resolves: AttachmentFacts[GPU_MAX_COLOR_ATTACHMENTS];
	depth: AttachmentFacts;
}

export function attachmentFactsOf(view: ViewRecord, texture: TextureRecord): AttachmentFacts {
	return {
		texture: texture.id,
		depth: isDepthFormat(texture.format),
		stencil: isStencilFormat(texture.format),
		renderable: (texture.usage & (GPUTextureUsage.RENDER_ATTACHMENT as int32)) != 0,
		transient: (texture.usage & (GPUTextureUsage.TRANSIENT_ATTACHMENT as int32)) != 0,
		single: view.attachable,
		volume: view.dimension == "3d",
		baseMip: view.baseMip,
		width: texture.width,
		height: texture.height,
		layers: texture.layers,
		sampleCount: texture.sampleCount,
	};
}

@inline function mipWidth(view: AttachmentFacts): int32 { return Math.max(1, view.width >> view.baseMip); }
@inline function mipHeight(view: AttachmentFacts): int32 { return Math.max(1, view.height >> view.baseMip); }

// Dawn's rule (CommandEncoder.cpp:735-748, :848-870 @465f8e5): a transient attachment has no memory
// for a pass to load from or store to.
function transientOpsRefusal(member: string, transient: boolean, load: string | null, store: string | null): string {
	if (!transient || (load == "clear" && store == "discard")) { return ""; }
	return `${member} is a TRANSIENT_ATTACHMENT, which a pass clears and discards`;
}

function colorAttachmentRefusal(i: int32, descriptor: GPURenderPassDescriptor, view: AttachmentFacts, resolve: AttachmentFacts): string {
	if (view.depth || !view.renderable) { return `colorAttachments[${i}].view is not a color RENDER_ATTACHMENT`; }
	const single = singleSubresourceRefusal(i, "view", view.single);
	if (single != "") { return single; }
	const transient = transientOpsRefusal(`colorAttachments[${i}].view`, view.transient, descriptor.colorAttachments[i].loadOp, descriptor.colorAttachments[i].storeOp);
	if (transient != "") { return transient; }
	const slice = descriptor.colorAttachments[i].depthSlice;
	const slices = view.volume ? depthSliceRefusal(i, slice, Math.max(1, view.layers >> view.baseMip), view.baseMip, view.texture) : noDepthSliceRefusal(i, slice);
	if (slices != "" || descriptor.colorAttachments[i].resolveTarget.id == 0) { return slices; }
	const resolveSingle = singleSubresourceRefusal(i, "resolveTarget", resolve.single);
	if (resolveSingle != "") { return resolveSingle; }
	const sizes = resolveTargetRefusal(i, view.sampleCount, view.width, view.height, mipWidth(resolve), mipHeight(resolve));
	if (sizes != "") { return sizes; }
	if (resolve.sampleCount != 1 || resolve.depth || !resolve.renderable || resolve.transient) {
		return `colorAttachments[${i}].resolveTarget needs a single-sample color RENDER_ATTACHMENT`;
	}
	return "";
}

function stencilOpsRefusal(load: string | null, store: string | null, stencil: boolean): string {
	if (stencil && (load == null || store == null)) {
		return "depthStencilAttachment.view has a stencil aspect, so stencilLoadOp and stencilStoreOp are required";
	}
	if (!stencil && (load != null || store != null)) {
		return "depthStencilAttachment.view has no stencil aspect, so stencilLoadOp and stencilStoreOp must be left out";
	}
	return "";
}

// sokol _sg_validate_begin_pass (sokol_gfx.h:24757): every attachment is a renderable view of one
// mip and layer, all of one size, and a resolve target matches its multisampled view.
export function renderPassRefusal(descriptor: GPURenderPassDescriptor, facts: RenderPassFacts): string {
	let width: int32 = 0;
	let height: int32 = 0;
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if (descriptor.colorAttachments[i].view.id == 0) { continue; }
		const view = facts.colors[i];
		const color = colorAttachmentRefusal(i, descriptor, view, facts.resolves[i]);
		if (color != "") { return color; }
		const extent = passExtentRefusal(width, height, mipWidth(view), mipHeight(view));
		if (extent != "") { return extent; }
		width = mipWidth(view);
		height = mipHeight(view);
	}
	if (descriptor.depthStencilAttachment.view.id != 0) {
		const view = facts.depth;
		if (!view.depth || !view.renderable) { return "depthStencilAttachment.view is not a depth RENDER_ATTACHMENT"; }
		const stencilOps = stencilOpsRefusal(descriptor.depthStencilAttachment.stencilLoadOp, descriptor.depthStencilAttachment.stencilStoreOp, view.stencil);
		if (stencilOps != "") { return stencilOps; }
		const depth = descriptor.depthStencilAttachment;
		const transient = transientOpsRefusal("depthStencilAttachment.view", view.transient, depth.depthLoadOp, depth.depthStoreOp);
		if (transient != "") { return transient; }
		const transientStencil = transientOpsRefusal("depthStencilAttachment.view", view.transient && view.stencil, depth.stencilLoadOp, depth.stencilStoreOp);
		if (transientStencil != "") { return transientStencil; }
		const single = singleSubresourceRefusal(-1, "view", view.single);
		if (single != "") { return single; }
		const extent = passExtentRefusal(width, height, mipWidth(view), mipHeight(view));
		if (extent != "") { return extent; }
		width = mipWidth(view);
	}
	return width == 0 ? "beginRenderPass without an attachment" : "";
}

// The first attachment's mip size; renderPassRefusal has checked that every other one matches.
export function renderPassExtent(descriptor: GPURenderPassDescriptor, facts: RenderPassFacts): GPUExtent3D {
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if (descriptor.colorAttachments[i].view.id != 0) {
			return { width: mipWidth(facts.colors[i]), height: mipHeight(facts.colors[i]), depthOrArrayLayers: 1 };
		}
	}
	return { width: mipWidth(facts.depth), height: mipHeight(facts.depth), depthOrArrayLayers: 1 };
}

export function checkedRenderPass(descriptor: GPURenderPassDescriptor, facts: RenderPassFacts): GPUExtent3D {
	refuse(renderPassRefusal(descriptor, facts));
	const extent = renderPassExtent(descriptor, facts);
	encoder.width = extent.width;
	encoder.height = extent.height;
	return extent;
}
