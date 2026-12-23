import { GPUBuffer } from "../types.ms";
import { bufferRecords, shaderRecords, slotIndex, slotOf } from "../pool.ms";
import { boundFacts } from "../validate.ms";
import { applyResources, applyUniforms, boundShader } from "./applyBindings";
import { bound } from "./bound";
import { bufferName } from "./buffer";
import { cacheBindBuffer, cacheUseProgram, cachedAttributes, stats } from "./cache";
import { GL_ARRAY_BUFFER, GL_ELEMENT_ARRAY_BUFFER } from "./constants";
import { maxVertexAttributes } from "./context";
import { PipelineSlot, VertexAttribute, pipelines } from "./pipeline";
import {
	drawArraysBaseInstance,
	drawElementsBaseVertex,
	multiDrawElementsIndirect,
	shiftVertexFetch,
} from "./profile";
import {
	applyBlendState,
	applyDepthState,
	applyRasterState,
	applyStencilState,
	applyTargetRows,
} from "./renderState";
import { shaders } from "./shader";
import { stop } from "./stop";
import {
	oglDisableVertexAttribArray,
	oglDrawArrays,
	oglDrawArraysInstanced,
	oglDrawElements,
	oglDrawElementsInstanced,
	oglEnableVertexAttribArray,
	oglVertexAttribDivisor,
	oglVertexAttribIPointer,
	oglVertexAttribPointer,
} from "./glCalls";

export function draw(
	vertexCount: int32,
	instanceCount: int32,
	firstVertex: int32,
	firstInstance: int32,
): void {
	if (instanceCount == 0) { return; }
	shiftVertexFetch(0, firstInstance);
	flush(false);
	const mode = pipelines[slotOf(boundFacts.pipeline)].primitive;
	if (instanceCount > 1 || bound.instanced) {
		if (firstInstance == 0) {
			oglDrawArraysInstanced(mode, firstVertex, vertexCount, instanceCount);
		} else {
			drawArraysBaseInstance(mode, firstVertex, vertexCount, instanceCount, firstInstance);
		}
	} else {
		oglDrawArrays(mode, firstVertex, vertexCount);
	}
}

export function drawIndexed(
	indexCount: int32,
	instanceCount: int32,
	firstIndex: int32,
	baseVertex: int32,
	firstInstance: int32,
): void {
	if (instanceCount == 0) { return; }
	shiftVertexFetch(baseVertex, firstInstance);
	flush(true);
	const mode = pipelines[slotOf(boundFacts.pipeline)].primitive;
	const offset = (firstIndex as int64) * (bound.indexSize as int64) + boundFacts.indexOffset;
	const indexType = bound.indexType;
	if (baseVertex == 0 && firstInstance == 0) {
		if (instanceCount > 1 || bound.instanced) {
			oglDrawElementsInstanced(mode, indexCount, indexType, offset, instanceCount);
		} else {
			oglDrawElements(mode, indexCount, indexType, offset);
		}
		return;
	}
	drawElementsBaseVertex(
		mode,
		indexCount,
		indexType,
		offset,
		instanceCount,
		baseVertex,
		firstInstance,
	);
}

export function multiDrawIndexedIndirect(buffer: GPUBuffer, offset: int64, drawCount: int32): void {
	if (boundFacts.indexOffset != 0) {
		stop(
			"multiDrawIndexedIndirect with the index buffer set at offset " +
				`${boundFacts.indexOffset}: a GL indirect draw reads indices from offset 0, so ` +
				"set it there",
		);
	}
	flush(true);
	multiDrawElementsIndirect(
		pipelines[slotOf(boundFacts.pipeline)].primitive,
		bound.indexType,
		bufferName(slotOf(buffer.id)),
		offset,
		drawCount,
	);
}

function flush(indexed: boolean): void {
	if (bound.appliedPipeline != boundFacts.pipeline) {
		applyPipeline(pipelines[slotOf(boundFacts.pipeline)]);
	}
	if (bound.vertexDirty) { applyVertexBuffers(pipelines[slotOf(boundFacts.pipeline)]); }
	if (indexed && bound.indexDirty) { applyIndexBuffer(); }
	if (bound.resourcesDirty) {
		bound.resourcesDirty = false;
		applyResources(shaders[boundShader()]);
	}
	if (bound.uniformsDirty) { applyUniforms(shaders[boundShader()]); }
}

function applyPipeline(pipeline: PipelineSlot): void {
	const s = shaderRecords.slotIndex(pipeline.shader);
	cacheUseProgram(shaders[s].program);
	applyTargetRows(shaders[s]);
	applyDepthState(pipeline);
	applyStencilState(pipeline);
	if (pipeline.colorCount > 0) { applyBlendState(pipeline); }
	applyRasterState(pipeline);
	bound.instanced = pipeline.instanced;
	bound.appliedPipeline = boundFacts.pipeline;
	bound.vertexDirty = true;
	bound.resourcesDirty = true;
	bound.uniformsDirty = true;
}

function applyVertexBuffers(pipeline: PipelineSlot): void {
	for (let i = 0; i < maxVertexAttributes; i++) {
		const attribute: Borrow<VertexAttribute> = pipeline.attributes[i];
		const cached = cachedAttributes[i];
		if (!attribute.enabled) {
			if (cached.enabled) {
				oglDisableVertexAttribArray(i);
				cachedAttributes[i].enabled = false;
			}
			continue;
		}
		const b = bufferRecords.slotIndex(boundFacts.vertexBuffers[attribute.bufferSlot]);
		const name = bufferName(b);
		const shift = attribute.divisor != 0 ? bound.firstInstance : bound.baseVertex;
		const offset = boundFacts.vertexOffsets[attribute.bufferSlot] +
			(attribute.offset as int64) +
			(shift as int64) * (attribute.stride as int64);
		if (offset < 0) {
			stop(
				`baseVertex ${bound.baseVertex} moves vertex attribute ${i} before the start of ` +
					"its buffer",
			);
		}
		if (
			name != cached.buffer ||
			attribute.size != cached.size ||
			attribute.attributeType != cached.attributeType ||
			attribute.normalized != cached.normalized ||
			attribute.integer != cached.integer ||
			attribute.stride != cached.stride ||
			offset != cached.offset ||
			attribute.divisor != cached.divisor
		) {
			pointAttribute(i, attribute, name, offset, cached.enabled);
		}
		if (!cached.enabled) {
			oglEnableVertexAttribArray(i);
			cachedAttributes[i].enabled = true;
		}
	}
	bound.vertexDirty = false;
}

function pointAttribute(
	i: int32,
	attribute: VertexAttribute,
	name: uint32,
	offset: int64,
	enabled: boolean,
): void {
	cacheBindBuffer(GL_ARRAY_BUFFER, name);
	if (attribute.integer) {
		oglVertexAttribIPointer(
			i,
			attribute.size,
			attribute.attributeType,
			attribute.stride,
			offset,
		);
	} else {
		oglVertexAttribPointer(
			i,
			attribute.size,
			attribute.attributeType,
			attribute.normalized,
			attribute.stride,
			offset,
		);
	}
	stats.vertexBuffers += 1;
	oglVertexAttribDivisor(i, attribute.divisor);
	cachedAttributes[i] = {
		enabled: enabled,
		buffer: name,
		size: attribute.size,
		attributeType: attribute.attributeType,
		normalized: attribute.normalized,
		integer: attribute.integer,
		stride: attribute.stride,
		offset: offset,
		divisor: attribute.divisor,
	};
}

function applyIndexBuffer(): void {
	const b = bufferRecords.slotIndex(boundFacts.indexBuffer);
	cacheBindBuffer(GL_ELEMENT_ARRAY_BUFFER, bufferName(b));
	bound.indexDirty = false;
}
