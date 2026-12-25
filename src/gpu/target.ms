// Render targets and passes, through the GPU door: the target half of h3d.mat.Texture (a
// texture allocated with TextureFlags.Target) plus the attachments + clear that Heaps splits
// between Engine.pushTargets and Engine.clear. sokol wants both at sg_begin_pass, so here they
// are one call. A target keeps its size and format, so it can be allocated again after context
// loss. Any layer draws through this (docs/VOID3D.md, "Shared with void2d").

import { Vec4 } from "../math/math3d";
import {
	PixelFormat,
	LoadAction,
	StoreAction,
	makeTargetImage,
	makeTextureView,
	makeLevelView,
	destroyImage,
	destroyView,
	imageAlive,
	viewAlive,
	contextGeneration,
	beginPassWith,
	beginScreenPassWith,
	passAttachesView,
} from "./door";
import { ColorAttachment, DepthAttachment } from "./doorGpu/passes";
import { fullMipChain } from "./doorGpu/textureBytes";
import { stop } from "./stop";
import { stopOnTooManyColors } from "./target/layout";
import { stopOnOtherContext, stopOnReleased } from "./target/owner";

export { ColorAttachment, DepthAttachment } from "./doorGpu/passes";
export { TargetLayout } from "./doorGpu/pipelineDescriptor";
export {
	SWAPCHAIN_LAYOUT,
	layoutOf,
	environment,
	resolvedIn,
	namesEnvironment,
	resolved,
	formatBits,
	fromFormatBits,
	toString,
} from "./target/layout";
import { ImageId, ImageViewId, NO_IMAGE, NO_VIEW } from "./handles";
export { Sampler, create, comparing, released, asHandle } from "./target/sampler";

export interface RenderTarget {
	width: int32;
	height: int32;
	format: PixelFormat;
	sampled: boolean;
	// Has every level down to one texel; `attachment` is the first, and makeLevelView gives the others.
	mipped: boolean;
	// A depth target that runs from 1 at the near plane to 0 at the far one.
	reversed: boolean;
	image: ImageId;
	attachment: ImageViewId;
	texture: ImageViewId;
	generation: int32;
	closed: boolean;
}

export const NO_DEPTH: DepthAttachment = {
	view: NO_VIEW,
	format: PixelFormat.None,
	load: LoadAction.DontCare,
	store: StoreAction.DontCare,
	clear: 1.0,
	stencilClear: null,
	reversed: false,
	generation: 0,
};

// A `sampled` target also gets a texture view, for a later pass to read it.
export function allocate(
	this typeof RenderTarget,
	width: int32,
	height: int32,
	format: PixelFormat,
	sampled: boolean,
): RenderTarget {
	const target: RenderTarget = RenderTarget.unallocated(format, sampled);
	target.resize(width, height);
	return target;
}

function stopOnClosedTarget(call: string): never {
	stop(`${call} on a render target that was closed`);
}

function stopOnDestroyedView(call: string, view: ImageViewId): never {
	stop(`${call} on a render target whose view ${view} was destroyed`);
}

function holdsLive(this target: RenderTarget, call: string): boolean {
	if (target.image == NO_IMAGE || target.generation != contextGeneration()) { return false; }
	if (!imageAlive(target.image)) { stopOnReleased(call, "render target"); }
	return true;
}

export function requireCurrent(this target: RenderTarget, call: string): void {
	if (target.closed) { stopOnClosedTarget(call); }
	if (target.image == NO_IMAGE || target.generation == contextGeneration()) { return; }
	stopOnOtherContext(call, "render target", target.generation, "resize allocates it again");
}

function requireLive(this target: RenderTarget, call: string, view: ImageViewId): void {
	target.requireCurrent(call);
	if (target.image == NO_IMAGE) { return; }
	if (!imageAlive(target.image)) { stopOnReleased(call, "render target"); }
	if (view != NO_VIEW && !viewAlive(view)) { stopOnDestroyedView(call, view); }
}

function destroyHandles(target: RenderTarget): void {
	if (target.texture != NO_VIEW) { destroyView(target.texture); }
	destroyView(target.attachment);
	destroyImage(target.image);
}

export function close(this target: RenderTarget): void {
	if (target.closed) { stopOnClosedTarget("close"); }
	if (target.holdsLive("close")) { destroyHandles(target); }
	forgetHandles(target);
	target.closed = true;
}

export function isClosed(this target: RenderTarget): boolean { return target.closed; }

export function isAttachedToOpenPass(this target: RenderTarget): boolean {
	if (target.attachment == NO_VIEW || target.generation != contextGeneration()) { return false; }
	return passAttachesView(target.attachment);
}

export function unallocated(
	this typeof RenderTarget,
	format: PixelFormat,
	sampled: boolean,
	mipped: boolean = false,
): RenderTarget {
	return {
		width: 0,
		height: 0,
		format: format,
		sampled: sampled,
		mipped: mipped,
		reversed: false,
		image: NO_IMAGE,
		attachment: NO_VIEW,
		texture: NO_VIEW,
		generation: 0,
		closed: false,
	};
}

function forgetHandles(target: RenderTarget): void {
	target.image = NO_IMAGE;
	target.attachment = NO_VIEW;
	target.texture = NO_VIEW;
	target.generation = 0;
}

function stopOnRefusedTarget(target: RenderTarget, what: string): never {
	if (target.texture != NO_VIEW) { destroyView(target.texture); }
	if (target.attachment != NO_VIEW) { destroyView(target.attachment); }
	if (target.image != NO_IMAGE) { destroyImage(target.image); }
	forgetHandles(target);
	stop(`resize refused a ${target.width}x${target.height} ` +
		`${target.format.toString()} target ${what}`);
}

export function resize(
	this target: RenderTarget, width: int32, height: int32, format: PixelFormat | null = null,
): void {
	if (target.closed) { stopOnClosedTarget("resize"); }
	const asked: PixelFormat = format ?? target.format;
	if (target.holdsLive("resize")) {
		if (target.width == width && target.height == height && target.format == asked) { return; }
		destroyHandles(target);
	}
	forgetHandles(target);
	target.format = asked;
	target.width = width;
	target.height = height;
	const levels: int32 = target.mipped ? fullMipChain(Math.max(width, height)) : 1;
	target.image = makeTargetImage(width, height, target.format, levels);
	if (target.image == NO_IMAGE) { stopOnRefusedTarget(target, "image"); }
	target.attachment = target.mipped ? makeLevelView(target.image, 0) : makeTextureView(target.image);
	if (target.attachment == NO_VIEW) { stopOnRefusedTarget(target, "attachment view"); }
	target.texture = target.sampled ? makeTextureView(target.image) : NO_VIEW;
	if (target.sampled && target.texture == NO_VIEW) {
		stopOnRefusedTarget(target, "texture view");
	}
	target.generation = contextGeneration();
}

export function asColor(
	this target: RenderTarget,
	load: LoadAction,
	clear: Vec4,
): ColorAttachment {
	target.requireLive("asColor", target.attachment);
	return {
		view: target.attachment,
		format: target.format,
		load: load,
		clear: clear,
		generation: target.generation,
	};
}

// `clear` is 1 for the far plane, reversed target or not.
export function asDepth(
	this target: RenderTarget,
	load: LoadAction,
	clear: float32,
	store: StoreAction,
	stencilClear: uint8 | null = null,
): DepthAttachment {
	target.requireLive("asDepth", target.attachment);
	return {
		view: target.attachment,
		format: target.format,
		load: load,
		store: store,
		clear: target.reversed ? 1.0 - clear : clear,
		stencilClear: stencilClear,
		reversed: target.reversed,
		generation: target.generation,
	};
}

function stopOnEmptyTarget(): never {
	stop("asTexture on a render target with no GPU objects; " +
		"resize allocates it");
}

function stopOnUnsampledTarget(): never {
	stop("asTexture on a render target allocated without a texture view");
}

export function asTexture(this target: RenderTarget): ImageViewId {
	if (target.closed) { stopOnClosedTarget("asTexture"); }
	if (target.image == NO_IMAGE) { stopOnEmptyTarget(); }
	target.requireLive("asTexture", target.texture);
	if (target.image != NO_IMAGE && target.texture == NO_VIEW) { stopOnUnsampledTarget(); }
	return target.texture;
}

function stopOnEmptyAttachment(index: int32): never {
	const what: string = index < 0 ? "the depth attachment" : `color attachment ${index}`;
	stop(`beginPass on ${what}, which has no view; resize allocates its target`);
}

function stopOnStaleAttachment(index: int32, generation: int32): never {
	const what: string = index < 0 ? "the depth attachment" : `color attachment ${index}`;
	stop(`beginPass on ${what} of GPU context ${generation}; the context is now ` +
		`${contextGeneration()}`);
}

// `name` is what the GPU timer and a frame capture call the pass.
export function beginPass(
	colors: Readonly<Span<ColorAttachment>>, depth: DepthAttachment, name: string = "target",
): void {
	stopOnTooManyColors("beginPass", colors);
	const generation: int32 = contextGeneration();
	for (let i = 0; i < (colors.length as int32); i++) {
		if (colors[i].view == NO_VIEW) { stopOnEmptyAttachment(i); }
		if (colors[i].generation != generation) { stopOnStaleAttachment(i, colors[i].generation); }
	}
	if (depth.view == NO_VIEW && depth.format != PixelFormat.None) { stopOnEmptyAttachment(-1); }
	if (depth.view != NO_VIEW && depth.generation != generation) {
		stopOnStaleAttachment(-1, depth.generation);
	}
	beginPassWith(colors, depth, name);
}

// The host's swapchain, color cleared to `clear` and depth to 1; pipelines use SWAPCHAIN_LAYOUT.
export function beginScreenPass(clear: Vec4): void {
	beginScreenPassWith(clear.x, clear.y, clear.z, clear.w);
}
