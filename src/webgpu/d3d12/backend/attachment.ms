import { dx12DepthStencilView, dx12RenderTargetView, dx12ResolveSubresource } from "../d3d12.h";
import { TextureRecord, ViewRecord, textureRecords, viewRecords } from "../../pool.ms";
import * as descriptor from "../descriptor.ms";
import { stop } from "../frame.ms";
import * as resources from "../resources.ms";
import {
	STATE_DEPTH_WRITE,
	STATE_RENDER_TARGET,
	STATE_RESOLVE_DEST,
	STATE_RESOLVE_SOURCE,
	SubresourceRange,
	flushTransitions,
	transitionRange,
} from "../tracker.ms";
import { canvasMsaa, swapchainColor } from "./canvas.ms";
import { commanded, descriptors, device, natives, ring, stopOnFrame } from "./device.ms";

const VIEW_2D: int32 = 0;
const VIEW_2D_ARRAY: int32 = 1;
const VIEW_3D: int32 = 4;

@noinline function stopOnUnboundSwapchain(texture: uint32): never {
	stop(
		`a render pass on swapchain GPUTexture ${texture} ` +
			"before getCurrentTexture bound a back buffer",
	);
}

@inline export function attachedNative(texture: uint32, slot: int32): resources.TextureNative {
	const native = texture == swapchainColor && textureRecords.slots[slot].sampleCount > 1
		? canvasMsaa
		: natives.textures[slot];
	if (native.native == 0) { stopOnUnboundSwapchain(texture); }
	return native;
}

export function attachmentTarget(view: uint32, depthSlice: int32, depthStencil: boolean): uint64 {
	const record = viewRecords.record(view);
	const t = textureRecords.slotIndex(record.texture);
	const texture = textureRecords.slots[t];
	const native = attachedNative(record.texture, t);
	const range: SubresourceRange = {
		baseMip: record.baseMip,
		mips: 1,
		baseLayer: texture.volume ? 0 : record.baseLayer,
		layers: 1,
	};
	transitionRange(
		natives.tracker,
		native.tracked,
		depthStencil ? STATE_DEPTH_WRITE : STATE_RENDER_TARGET,
		range,
	);
	if (native.target != resources.NO_TARGET) {
		return descriptors.attachmentHandle(depthStencil, native.target);
	}
	return scratchTarget(native, record, texture, depthSlice, depthStencil);
}

function scratchTarget(
	native: resources.TextureNative,
	view: ViewRecord,
	texture: TextureRecord,
	depthSlice: int32,
	depthStencil: boolean,
): uint64 {
	const dimension = texture.volume ? VIEW_3D : (texture.layers > 1 ? VIEW_2D_ARRAY : VIEW_2D);
	const layer = texture.volume ? depthSlice : view.baseLayer;
	const multisampled = texture.sampleCount > 1 ? 1 : 0;
	const handle = depthStencil
		? descriptor.depthStencilHandle(descriptors, ring)
		: descriptor.renderTargetHandle(descriptors, ring);
	if (!handle.ok) { stopOnFrame("beginRenderPass", handle.error); }
	if (depthStencil) {
		commanded(dx12DepthStencilView(
			device,
			native.native,
			native.info.depthStencil,
			dimension,
			multisampled,
			view.baseMip as uint32,
			layer as uint32,
			handle.value,
		));
	} else {
		commanded(dx12RenderTargetView(
			device,
			native.native,
			native.info.renderTarget,
			dimension,
			multisampled,
			view.baseMip as uint32,
			layer as uint32,
			handle.value,
		));
	}
	return handle.value;
}

function attachmentMember(index: int32, field: string): string {
	return index < 0 ? `depthStencilAttachment.${field}` : `colorAttachments[${index}].${field}`;
}

@noinline function stopOnAttachment(index: int32, field: string, value: string): never {
	stop(`GPURenderPassDescriptor ${attachmentMember(index, field)} '${value}' is not supported`);
}

@inline export function isClear(loadOp: string | null, index: int32, field: string): boolean {
	const name = loadOp ?? "";
	return match (name) {
		"clear" => true,
		"load" => false,
		_ => stopOnAttachment(index, field, name),
	};
}

@inline export function checkStoreOp(storeOp: string | null, index: int32, field: string): void {
	const name = storeOp ?? "";
	if (name != "store" && name != "discard") { stopOnAttachment(index, field, name); }
}

function subresourceOf(view: ViewRecord): uint32 {
	const mips = textureRecords.slots[textureRecords.slotIndex(view.texture)].mipLevels;
	return (view.baseMip + view.baseLayer * mips) as uint32;
}

function resolveRange(view: ViewRecord): SubresourceRange {
	return { baseMip: view.baseMip, mips: 1, baseLayer: view.baseLayer, layers: 1 };
}

export function resolveInto(
	source: resources.TextureNative,
	sourceView: ViewRecord,
	target: resources.TextureNative,
	targetView: ViewRecord,
): void {
	transitionRange(
		natives.tracker,
		source.tracked,
		STATE_RESOLVE_SOURCE,
		resolveRange(sourceView),
	);
	transitionRange(natives.tracker, target.tracked, STATE_RESOLVE_DEST, resolveRange(targetView));
	commanded(flushTransitions(natives.tracker, ring.list));
	commanded(dx12ResolveSubresource(
		ring.list,
		target.native,
		subresourceOf(targetView),
		source.native,
		subresourceOf(sourceView),
		source.info.renderTarget,
	));
}
