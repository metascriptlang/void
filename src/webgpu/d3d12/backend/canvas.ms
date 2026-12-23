import { TextureRecord, put, slotOf, textureRecords } from "../../pool.ms";
import { GPUTextureUsage } from "../../types.ms";
import { formatInfo } from "../conv.ms";
import * as descriptor from "../descriptor.ms";
import { NativeError, retire } from "../frame.ms";
import { COMMITTED } from "../memory.ms";
import * as resources from "../resources.ms";
import { untrack } from "../tracker.ms";
import { descriptors, natives, ring } from "./device.ms";
import { untarget } from "./texture.ms";

struct Canvas {
	depth: resources.TextureNative;
	msaa: resources.TextureNative;
	width: int32;
	height: int32;
	samples: int32;
}

export const NO_CANVAS: Canvas = { depth: resources.NO_TEXTURE, msaa: resources.NO_TEXTURE, width: 0, height: 0, samples: 0 };

export let canvases: Vec<Canvas> = [];
export let canvasMsaa: resources.TextureNative = resources.NO_TEXTURE;
export let setupSamples: int32 = 1;
export let swapchainColor: uint32 = 0;
let swapchainDepth: uint32 = 0;

export function adoptSwapchain(color: uint32, depth: uint32): void {
	swapchainColor = color;
	swapchainDepth = depth;
	const info = formatInfo(textureRecords.record(color).format, "NativeEnvironment.colorFormat");
	put(natives.textures, color, { native: 0, placement: COMMITTED, info: info, tracked: resources.NO_TRACKING, target: resources.NO_TARGET });
	if (depth != 0) { put(natives.textures, depth, resources.NO_TEXTURE); }
}

export function holdSamples(count: int32): void { setupSamples = count == 0 ? 1 : count; }

export function dropSwapchain(): void {
	canvasMsaa = resources.NO_TEXTURE;
	swapchainColor = 0;
	swapchainDepth = 0;
}

export function releaseCanvas(at: int32): void {
	const canvas = canvases[at];
	untarget(canvas.depth);
	untarget(canvas.msaa);
	if (canvas.depth.native != 0) {
		if (natives.textures[slotOf(swapchainDepth)].native == canvas.depth.native) { put(natives.textures, swapchainDepth, resources.NO_TEXTURE); }
		retire(ring, canvas.depth.native);
		untrack(natives.tracker, canvas.depth.tracked);
	}
	if (canvas.msaa.native != 0) {
		if (canvasMsaa.native == canvas.msaa.native) { canvasMsaa = resources.NO_TEXTURE; }
		retire(ring, canvas.msaa.native);
		untrack(natives.tracker, canvas.msaa.tracked);
	}
	canvases[at] = NO_CANVAS;
}

export function sizeCanvas(at: int32, width: int32, height: int32, samples: int32): Result<void, NativeError> {
	if (canvases[at].width == width && canvases[at].height == height && canvases[at].samples == samples) { return Result.ok(null); }
	releaseCanvas(at);
	if (swapchainDepth != 0) {
		let record: TextureRecord = textureRecords.record(swapchainDepth);
		record.width = width;
		record.height = height;
		record.sampleCount = samples;
		canvases[at].depth = try resources.makeTexture(natives, record);
		canvases[at].depth.target = try descriptor.makeAttachment(descriptors, canvases[at].depth.native, canvases[at].depth.info, samples > 1);
	}
	if (samples > 1) {
		let record: TextureRecord = textureRecords.record(swapchainColor);
		record.width = width;
		record.height = height;
		record.sampleCount = samples;
		record.usage = GPUTextureUsage.RENDER_ATTACHMENT as int32;
		canvases[at].msaa = try resources.makeTexture(natives, record);
		canvases[at].msaa.target = try descriptor.makeAttachment(descriptors, canvases[at].msaa.native, canvases[at].msaa.info, true);
	}
	canvases[at].width = width;
	canvases[at].height = height;
	canvases[at].samples = samples;
	return Result.ok(null);
}

export function bindCanvas(at: int32): void {
	if (swapchainDepth != 0) { put(natives.textures, swapchainDepth, canvases[at].depth); }
	canvasMsaa = canvases[at].msaa;
}
