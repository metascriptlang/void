// The draws of a CPU build (-d:voidCpu) that reach the screen, given to SceneKit instead of
// src/webgpu/cpu/raster.ms (-d:voidSceneKit). A draw into a texture stays on the CPU, whose texels
// then reach SceneKit as an image.

import { BindingKind, GPU_MAX_VERTEX_BUFFERS, GPU_RESOURCE_GROUP, GPU_UNIFORM_GROUP } from "../types.ms";
import { boundFacts, entryOf } from "../validate.ms";
import {
	bindGroupRecords, bufferRecords, pipelineRecords, samplerRecords, shaderRecords, slotIndex,
	textureRecords, viewRecords,
} from "../pool.ms";
import { bindGroups } from "../dummy/bindGroup";
import { buffers } from "../dummy/buffer";
import { shaders } from "../dummy/shader";
import { stop } from "../dummy/stop";
import { descriptors } from "../cpu/pipeline";
import { samplers } from "../cpu/sampler";
import { codes, programs } from "../cpu/shader";
import { changes, texelSlot, textures } from "../cpu/texture";
import { vertexAt } from "../cpu/vertices";
import { STREAM_BYTES, snippetsOf } from "./program";
import {
	voidSceneBytes, voidSceneDraw, voidSceneImage, voidSceneProgram,
} from "./scene.h";

@compile("./scene.m", "-fobjc-arc");
@passL("-framework SceneKit");
when (macos) {
	@passL("-framework Foundation -framework Metal -framework CoreGraphics");
}

let made: uint32[] = [];
let ids: int32[] = [];

function programText(pipeline: uint32, shader: int32, slot: int32): void {
	if (made.includes(pipeline)) { return; }
	const code = codes[shader];
	if (code.vertex == "") {
		stop(`a draw to the screen with '${code.label}', which SceneKit cannot draw`);
	}
	const text = snippetsOf(code.vertex, code.fragment, descriptors[slot]);
	voidSceneProgram(pipeline, text.vertex, text.fragment);
	made.push(pipeline);
}

function sendStreams(slot: int32, firstVertex: int32, firstRow: int32, rows: int32, last: int32): void {
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		const layout = descriptors[slot].vertex.buffers[b];
		if (layout.arrayStride == 0) { continue; }
		const instance = layout.stepMode == "instance";
		const count = instance ? rows : last - firstVertex + 1;
		const first = instance ? firstRow : firstVertex;
		const bytes = buffers[bufferRecords.slotIndex(boundFacts.vertexBuffers[b])].bytes;
		const from = (boundFacts.vertexOffsets[b] as int32) + first * layout.arrayStride;
		const length = Math.min(count * layout.arrayStride, (bytes.length as int32) - from);
		if (length > STREAM_BYTES || length <= 0) {
			stop(`a draw to the screen with ${length} bytes of vertices, where SceneKit takes ` +
				`${STREAM_BYTES}`);
		}
		voidSceneBytes(`voidStream${b}`, bytes[from], length, STREAM_BYTES);
	}
}

function sendUniforms(shader: int32): void {
	const blocks = programs[shader].blocks;
	if (blocks.length == 0) { return; }
	const g = bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_UNIFORM_GROUP]);
	for (const block of blocks) {
		const e = entryOf(bindGroups[g], block.binding);
		const entry = bindGroups[g].entries[e];
		const from = (entry.offset as int32) +
			(boundFacts.dynamicOffsets[bindGroupRecords.slots[g].dynamicIndex[e]] as int32);
		const bytes = buffers[bufferRecords.slotIndex(entry.buffer.id)].bytes;
		const size = block.floats * 4;
		const length = Math.min(size, (bytes.length as int32) - from);
		for (const stage of ["Vertex", "Fragment"]) {
			const name = `void${stage}${block.binding}`;
			const code = stage == "Vertex" ? codes[shader].vertex : codes[shader].fragment;
			if (code.includes(` ${name};`)) { voidSceneBytes(name, bytes[from], length, size); }
		}
	}
}

function sendImages(shader: int32): void {
	const slots = shaders[shader];
	if (slots.resourceCount == 0) { return; }
	const g = bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_RESOURCE_GROUP]);
	const views: uint32[] = [];
	const filters: uint32[] = [];
	for (let r = 0; r < slots.resourceCount; r++) {
		const resource = slots.resources[r];
		const entry = bindGroups[g].entries[entryOf(bindGroups[g], resource.binding)];
		if (resource.kind == BindingKind.Texture) { views.push(entry.textureView.id); }
		if (resource.kind == BindingKind.Sampler) { filters.push(entry.sampler.id); }
	}
	for (let i = 0; i < views.length; i++) {
		const seen = viewRecords.slots[viewRecords.slotIndex(views[i])];
		const at = texelSlot("a texture sample", seen.texture);
		const texture = textureRecords.slots[at];
		if (seen.baseMip != 0 || seen.baseLayer != 0) {
			stop(`a view of level ${seen.baseMip} and layer ${seen.baseLayer} drawn to the screen`);
		}
		const channels = match (texture.format) {
			"r8unorm" => 1,
			"rgba8unorm" => 4,
			"bgra8unorm" => -4,
			_ => stop(`a texture sample of GPUTexture ${texture.id}, which is ${texture.format}`),
		};
		const filter = samplers[samplerRecords.slotIndex(filters[Math.min(i, filters.length - 1)])];
		voidSceneImage(
			i as int32, texture.id, changes[at], textures[at].levels[0][0], texture.width,
			texture.height, channels, filter.magFilter == "linear" ? 0 : 1,
			filter.addressModeU == "repeat" ? 1 : 0, filter.addressModeV == "repeat" ? 1 : 0,
		);
	}
}

export function drawToScene(
	indexed: boolean, count: int32, instanceCount: int32, first: int32, baseVertex: int32,
	firstInstance: int32,
): void {
	const pipeline = boundFacts.pipeline;
	const slot = pipelineRecords.slotIndex(pipeline);
	const shader = shaderRecords.slotIndex(pipelineRecords.slots[slot].shader);
	programText(pipeline, shader, slot);
	let low = 0;
	let high = 0;
	ids.length = 0;
	for (let i = 0; i < count; i++) {
		const id = vertexAt(indexed, first + (i as int32)) + baseVertex;
		if (i == 0 || id < low) { low = id; }
		if (i == 0 || id > high) { high = id; }
		ids.push(id);
	}
	for (let i = 0; i < ids.length; i++) { ids[i] -= low; }
	let room = instanceCount == 1 ? 1 : STREAM_BYTES;
	for (const layout of descriptors[slot].vertex.buffers) {
		if (layout.arrayStride > 0 && layout.stepMode == "instance") {
			room = Math.min(STREAM_BYTES / layout.arrayStride, room > 1 ? room : STREAM_BYTES);
		}
	}
	for (let row = 0; row < instanceCount; row += room) {
		const rows = Math.min(room, instanceCount - row);
		voidSceneDraw(pipeline, ids[0], count, rows, room);
		sendStreams(slot, low, firstInstance + row, rows, high);
		sendUniforms(shader);
		sendImages(shader);
	}
}
