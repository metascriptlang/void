import {
	GPUBuffer,
	GPUCommandEncoder,
	GPUExtent3D,
	GPURenderPassDescriptor,
	GPURenderPassEncoder,
	GPU_MAX_COLOR_ATTACHMENTS,
} from "../types.ms";
import { encoder } from "../validate/encoder.ms";
import { slotIndex, textureRecords, viewRecords } from "../pool.ms";
import { copyBytes } from "../dummy/bytes.ms";
import {
	beginRenderPass as beginCheckedPass,
	endPass as endCheckedPass,
} from "../dummy/pass";
import { stop } from "../dummy/stop";
import { drawTriangles, openTarget } from "./raster";
import { isScreen } from "./surface";
import { clearLayer, texelOffset, texelSlot, textures, touch } from "./texture";

when (voidSceneKit) {
	import { voidSceneClear } from "../scenekit/scene.h";
}

struct Resolve {
	from: uint32;
	to: uint32;
}

let resolves: Resolve[GPU_MAX_COLOR_ATTACHMENTS] = [];

export function beginRenderPass(
	passEncoder: GPUCommandEncoder,
	descriptor: GPURenderPassDescriptor,
	extent: GPUExtent3D,
): GPURenderPassEncoder {
	const pass = beginCheckedPass(passEncoder, descriptor, extent);
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		const attachment = descriptor.colorAttachments[i];
		resolves[i] = { from: attachment.view.id, to: attachment.resolveTarget.id };
		if (attachment.view.id == 0 || attachment.loadOp != "clear") { continue; }
		const view = viewRecords.slots[viewRecords.slotIndex(attachment.view.id)];
		when (voidSceneKit) {
			if (isScreen(view.texture)) {
				const c = attachment.clearValue;
				voidSceneClear(c.r as float32, c.g as float32, c.b as float32, c.a as float32);
				continue;
			}
		}
		clearLayer(view.texture, view.baseMip, view.baseLayer, attachment.clearValue);
	}
	openTarget(descriptor.colorAttachments[0].view.id, encoder.width, encoder.height);
	return pass;
}

export function endPass(): void {
	for (const resolve of resolves) {
		if (resolve.from != 0 && resolve.to != 0) { copyView(resolve); }
	}
	endCheckedPass();
}

function copyView(resolve: Resolve): void {
	const from = viewRecords.slots[viewRecords.slotIndex(resolve.from)];
	const to = viewRecords.slots[viewRecords.slotIndex(resolve.to)];
	const source = texelSlot("a resolve", from.texture);
	const target = texelSlot("a resolve", to.texture);
	const texture = textureRecords.slots[source];
	touch(target);
	const start = texelOffset(texture, from.baseMip, 0, 0, from.baseLayer);
	copyBytes(
		textures[target].levels[to.baseMip],
		texelOffset(textureRecords.slots[target], to.baseMip, 0, 0, to.baseLayer),
		textures[source].levels[from.baseMip],
		start,
		texelOffset(texture, from.baseMip, 0, 0, from.baseLayer + 1) - start,
	);
}

@noinline function stopOnShader(call: string): never {
	stop(`${call}: a CPU build (-d:voidCpu) runs no shader`);
}

export function draw(
	vertexCount: int32, instanceCount: int32, firstVertex: int32, firstInstance: int32,
): void {
	if (instanceCount != 0) {
		drawTriangles(false, vertexCount, instanceCount, firstVertex, 0, firstInstance);
	}
}

export function drawIndexed(
	indexCount: int32,
	instanceCount: int32,
	firstIndex: int32,
	baseVertex: int32,
	firstInstance: int32,
): void {
	if (instanceCount != 0) {
		drawTriangles(true, indexCount, instanceCount, firstIndex, baseVertex, firstInstance);
	}
}

export function multiDrawIndexedIndirect(
	_buffer: GPUBuffer, _offset: int64, _drawCount: int32,
): void {
	stopOnShader("multiDrawIndexedIndirect");
}

export function dispatchWorkgroups(_x: int32, _y: int32, _z: int32): void {
	stopOnShader("dispatchWorkgroups");
}

export function dispatchWorkgroupsIndirect(_buffer: GPUBuffer, _offset: int64): void {
	stopOnShader("dispatchWorkgroupsIndirect");
}
