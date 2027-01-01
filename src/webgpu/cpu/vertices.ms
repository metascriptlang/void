import {
	GPUCpuProgram,
	GPUCpuStage,
	GPURenderPipelineDescriptor,
	GPU_MAX_VERTEX_ATTRIBUTES,
	GPU_MAX_VERTEX_BUFFERS,
	GPU_UNIFORM_GROUP,
} from "../types.ms";
import { boundFacts, entryOf } from "../validate.ms";
import { bindGroupRecords, bufferRecords, slotIndex } from "../pool.ms";
import { bindGroups } from "../dummy/bindGroup";
import { buffers } from "../dummy/buffer";
import { floatAt } from "../dummy/bytes.ms";
import { readAttribute } from "./attributes";

function grow(list: float32[], length: int32): void {
	while (list.length < length) {
		list.push(0.0);
	}
}

function holds(g: int32, binding: int32): boolean {
	for (let e = 0; e < bindGroups[g].entryCount; e++) {
		if (bindGroups[g].entries[e].binding == binding) {
			return true;
		}
	}
	return false;
}

export function readUniforms(stage: GPUCpuStage, program: GPUCpuProgram): void {
	grow(stage.varyings, program.varyings);
	grow(stage.slopesX, program.varyings);
	grow(stage.slopesY, program.varyings);
	grow(stage.lows, program.varyings);
	grow(stage.highs, program.varyings);
	while (stage.axes.length < program.varyings) {
		stage.axes.push(0);
	}
	grow(stage.attributes, GPU_MAX_VERTEX_ATTRIBUTES * 4);
	grow(stage.uniforms, program.firstFeature + program.features.length);
	for (let i = 0; i < program.features.length; i++) {
		stage.uniforms[program.firstFeature + i] = program.features[i];
	}
	if (program.blocks.length == 0) {
		return;
	}
	const g = bindGroupRecords.slotIndex(boundFacts.bindGroups[GPU_UNIFORM_GROUP]);
	for (const block of program.blocks) {
		grow(stage.uniforms, block.first + block.floats);
		// A row of a table binds the blocks its features read, not all its program knows.
		if (program.features.length > 0 && !holds(g, block.binding)) {
			continue;
		}
		const e = entryOf(bindGroups[g], block.binding);
		const entry = bindGroups[g].entries[e];
		const from =
			(entry.offset as int32) +
			(boundFacts.dynamicOffsets[bindGroupRecords.slots[g].dynamicIndex[e]] as int32);
		const slot = bufferRecords.slotIndex(entry.buffer.id);
		for (let i = 0; i < block.floats; i++) {
			const at = from + i * 4;
			stage.uniforms[block.first + i] =
				at + 4 <= buffers[slot].bytes.length ? floatAt(buffers[slot].bytes, at) : 0.0;
		}
	}
}

// Reads one vertex buffer's attributes, four floats a location.
function readBuffer(
	stage: GPUCpuStage,
	program: GPUCpuProgram,
	descriptor: GPURenderPipelineDescriptor,
	b: int32,
	index: int32,
): void {
	const slot = bufferRecords.slotIndex(boundFacts.vertexBuffers[b]);
	const at =
		(boundFacts.vertexOffsets[b] as int32) + index * descriptor.vertex.buffers[b].arrayStride;
	for (const attribute of descriptor.vertex.buffers[b].attributes) {
		const format = attribute.format;
		if (format == null) {
			continue;
		}
		const location = attribute.shaderLocation;
		const to = (program.inputs.length > 0 ? program.inputs[location] : location) * 4;
		readAttribute(
			stage.attributes[to .. to + 4],
			buffers[slot].bytes,
			at + attribute.offset,
			format,
		);
	}
}

export function readAttributes(
	stage: GPUCpuStage,
	program: GPUCpuProgram,
	descriptor: GPURenderPipelineDescriptor,
	instance: boolean,
	index: int32,
): void {
	for (let b = 0; b < GPU_MAX_VERTEX_BUFFERS; b++) {
		if (descriptor.vertex.buffers[b].arrayStride == 0) {
			continue;
		}
		if ((descriptor.vertex.buffers[b].stepMode == "instance") != instance) {
			continue;
		}
		readBuffer(stage, program, descriptor, b as int32, index);
	}
}

export function vertexAt(indexed: boolean, i: int32): int32 {
	if (!indexed) {
		return i;
	}
	const slot = bufferRecords.slotIndex(boundFacts.indexBuffer);
	const wide = boundFacts.indexFormat == "uint32";
	const at = (boundFacts.indexOffset as int32) + i * (wide ? 4 : 2);
	let index: uint32 = 0;
	for (let k = (wide ? 4 : 2) - 1; k >= 0; k--) {
		index = (index << 8) | (buffers[slot].bytes[at + k] as uint32);
	}
	return index as int32;
}
