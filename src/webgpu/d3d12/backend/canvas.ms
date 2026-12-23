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

export const NO_CANVAS: Canvas = {
	depth: resources.NO_TEXTURE,
	msaa: resources.NO_TEXTURE,
	width: 0,
	height: 0,
	samples: 0,
};

export let canvases: Vec<Canvas> = [];
export let canvasMsaa: resources.TextureNative = resources.NO_TEXTURE;
export let setupSamples: int32 = 1;
export let swapchainColor: uint32 = 0;
let swapchainDepth: uint32 = 0;

export function adoptSwapchain(color: uint32, depth: uint32): void {
	swapchainColor = color;
	swapchainDepth = depth;
	const info = formatInfo(textureRecords.record(color).format, "NativeEnvironment.colorFormat");
	put(natives.textures, color, {
		native: 0,
		placement: COMMITTED,
		info: info,
		tracked: resources.NO_TRACKING,
		target: resources.NO_TARGET,
	});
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
	if (
		canvas.depth.native != 0 &&
		natives.textures[slotOf(swapchainDepth)].native == canvas.depth.native
	) {
		put(natives.textures, swapchainDepth, resources.NO_TEXTURE);
	}
	if (canvas.msaa.native != 0 && canvasMsaa.native == canvas.msaa.native) {
		canvasMsaa = resources.NO_TEXTURE;
	}
	releaseTexture(canvas.depth);
	releaseTexture(canvas.msaa);
	canvases[at] = NO_CANVAS;
}

function releaseTexture(texture: resources.TextureNative): void {
	untarget(texture);
	if (texture.native == 0) { return; }
	retire(ring, texture.native);
	untrack(natives.tracker, texture.tracked);
}

export function sizeCanvas(
	at: int32,
	width: int32,
	height: int32,
	samples: int32,
): Result<void, NativeError> {
	if (
		canvases[at].width == width &&
		canvases[at].height == height &&
		canvases[at].samples == samples
	) {
		return Result.ok(null);
	}
	releaseCanvas(at);
	if (swapchainDepth != 0) {
		canvases[at].depth = try makeTarget(sized(swapchainDepth, width, height, samples));
	}
	if (samples > 1) {
		let color = sized(swapchainColor, width, height, samples);
		color.usage = GPUTextureUsage.RENDER_ATTACHMENT as int32;
		canvases[at].msaa = try makeTarget(color);
	}
	canvases[at].width = width;
	canvases[at].height = height;
	canvases[at].samples = samples;
	return Result.ok(null);
}

function sized(id: uint32, width: int32, height: int32, samples: int32): TextureRecord {
	let record: TextureRecord = textureRecords.record(id);
	record.width = width;
	record.height = height;
	record.sampleCount = samples;
	return record;
}

function makeTarget(record: TextureRecord): Result<resources.TextureNative, NativeError> {
	let texture = try resources.makeTexture(natives, record);
	texture.target = try descriptor.makeAttachment(
		descriptors,
		texture.native,
		texture.info,
		record.sampleCount > 1,
	);
	return Result.ok(texture);
}

export function bindCanvas(at: int32): void {
	if (swapchainDepth != 0) { put(natives.textures, swapchainDepth, canvases[at].depth); }
	canvasMsaa = canvases[at].msaa;
}
