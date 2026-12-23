import { GPUTextureUsage, GPU_MAX_COLOR_ATTACHMENTS } from "../types/constants.ms";
import { GPUExtent3D, GPURenderPassDescriptor } from "../types/descriptors.ms";
import { hasFlag } from "../types/flags.ms";
import { isDepthFormat, isStencilFormat } from "../types/formats.ms";
import { refuse } from "../types/stop.ms";
import { TextureRecord, ViewRecord } from "../pool/records.ms";
import { encoder } from "./encoder.ms";

// `slices` is the depth of the 3d view's mip.
export function depthSliceRefusal(
	attachment: int32,
	slice: int32,
	slices: int32,
	baseMip: int32,
	textureId: uint32,
): string {
	if (slice < 0 || slice >= slices) {
		return `colorAttachments[${attachment}].depthSlice ${slice} is outside the ${slices} ` +
			`slices of mip ${baseMip} of GPUTexture ${textureId}`;
	}
	return "";
}

export function noDepthSliceRefusal(attachment: int32, slice: int32): string {
	return slice != 0 ? `colorAttachments[${attachment}].depthSlice ${slice} needs a 3d view` : "";
}

// A pass width of 0 means no attachment has set the extent yet.
export function passExtentRefusal(
	passWidth: int32,
	passHeight: int32,
	width: int32,
	height: int32,
): string {
	return passWidth != 0 && (passWidth != width || passHeight != height)
		? "render pass attachments differ in size"
		: "";
}

// `attachment` is the color attachment's index, or -1 for depthStencilAttachment.
export function singleSubresourceRefusal(
	attachment: int32,
	field: string,
	attachable: boolean,
): string {
	if (attachable) { return ""; }
	const member = attachment < 0
		? `depthStencilAttachment.${field}`
		: `colorAttachments[${attachment}].${field}`;
	return `${member} spans several mips or layers: a render attachment is one mip of one layer`;
}

// The sizes are the color view's and the resolve view's own mip.
export function resolveTargetRefusal(
	attachment: int32,
	colorSamples: int32,
	colorWidth: int32,
	colorHeight: int32,
	resolveWidth: int32,
	resolveHeight: int32,
): string {
	if (colorSamples == 1) {
		return `colorAttachments[${attachment}].resolveTarget needs a multisampled view`;
	}
	if (resolveWidth != colorWidth || resolveHeight != colorHeight) {
		return `colorAttachments[${attachment}].resolveTarget differs in size from its ` +
			"multisampled view";
	}
	return "";
}

export function checkedNoDepthSlice(attachment: int32, slice: int32): void {
	refuse(noDepthSliceRefusal(attachment, slice));
}
export function checkedPassExtent(
	passWidth: int32,
	passHeight: int32,
	width: int32,
	height: int32,
): void {
	refuse(passExtentRefusal(passWidth, passHeight, width, height));
}
export function checkedSingleSubresource(
	attachment: int32,
	field: string,
	attachable: boolean,
): void {
	refuse(singleSubresourceRefusal(attachment, field, attachable));
}

export function checkedResolveTarget(
	attachment: int32,
	colorSamples: int32,
	colorWidth: int32,
	colorHeight: int32,
	resolveWidth: int32,
	resolveHeight: int32,
): void {
	refuse(
		resolveTargetRefusal(
			attachment,
			colorSamples,
			colorWidth,
			colorHeight,
			resolveWidth,
			resolveHeight,
		),
	);
}

export function scissorRefusal(
	x: int32,
	y: int32,
	width: int32,
	height: int32,
	passWidth: int32,
	passHeight: int32,
): string {
	if (
		x < 0 ||
		y < 0 ||
		width < 0 ||
		height < 0 ||
		(x as int64) + (width as int64) > (passWidth as int64) ||
		(y as int64) + (height as int64) > (passHeight as int64)
	) {
		return `setScissorRect ${x},${y} ${width}x${height} lies outside the ` +
			`${passWidth}x${passHeight} attachment`;
	}
	return "";
}

export function viewportRefusal(
	width: float32,
	height: float32,
	minDepth: float32,
	maxDepth: float32,
): string {
	if (width < 0 || height < 0 || minDepth < 0 || maxDepth > 1 || minDepth > maxDepth) {
		return `setViewport ${width}x${height} depth ${minDepth}..${maxDepth} is outside ` +
			"WebGPU's valid range";
	}
	return "";
}

export function checkedScissor(x: int32, y: int32, width: int32, height: int32): void {
	refuse(scissorRefusal(x, y, width, height, encoder.width, encoder.height));
}
export function checkedViewport(
	width: float32,
	height: float32,
	minDepth: float32,
	maxDepth: float32,
): void {
	refuse(viewportRefusal(width, height, minDepth, maxDepth));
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
		renderable: hasFlag(texture.usage, GPUTextureUsage.RENDER_ATTACHMENT as int32),
		transient: hasFlag(texture.usage, GPUTextureUsage.TRANSIENT_ATTACHMENT as int32),
		single: view.attachable,
		volume: view.dimension == "3d",
		baseMip: view.baseMip,
		width: texture.width,
		height: texture.height,
		layers: texture.layers,
		sampleCount: texture.sampleCount,
	};
}

@inline function mipWidth(view: AttachmentFacts): int32 {
	return Math.max(1, view.width >> view.baseMip);
}
@inline function mipHeight(view: AttachmentFacts): int32 {
	return Math.max(1, view.height >> view.baseMip);
}

// Dawn's rule (CommandEncoder.cpp:735-748, :848-870 @465f8e5): a transient attachment has no memory
// for a pass to load from or store to.
function transientOpsRefusal(
	member: string,
	transient: boolean,
	load: string | null,
	store: string | null,
): string {
	if (!transient || (load == "clear" && store == "discard")) { return ""; }
	return `${member} is a TRANSIENT_ATTACHMENT, which a pass clears and discards`;
}

function colorAttachmentRefusal(
	i: int32,
	descriptor: GPURenderPassDescriptor,
	view: AttachmentFacts,
	resolve: AttachmentFacts,
): string {
	if (view.depth || !view.renderable) {
		return `colorAttachments[${i}].view is not a color RENDER_ATTACHMENT`;
	}
	const single = singleSubresourceRefusal(i, "view", view.single);
	if (single != "") { return single; }
	const transient = transientOpsRefusal(
		`colorAttachments[${i}].view`,
		view.transient,
		descriptor.colorAttachments[i].loadOp,
		descriptor.colorAttachments[i].storeOp,
	);
	if (transient != "") { return transient; }
	const slice = descriptor.colorAttachments[i].depthSlice;
	const slices = view.volume
		? depthSliceRefusal(
			i,
			slice,
			Math.max(1, view.layers >> view.baseMip),
			view.baseMip,
			view.texture,
		)
		: noDepthSliceRefusal(i, slice);
	if (slices != "" || descriptor.colorAttachments[i].resolveTarget.id == 0) { return slices; }
	const resolveSingle = singleSubresourceRefusal(i, "resolveTarget", resolve.single);
	if (resolveSingle != "") { return resolveSingle; }
	const sizes = resolveTargetRefusal(
		i,
		view.sampleCount,
		view.width,
		view.height,
		mipWidth(resolve),
		mipHeight(resolve),
	);
	if (sizes != "") { return sizes; }
	if (resolve.sampleCount != 1 || resolve.depth || !resolve.renderable || resolve.transient) {
		return `colorAttachments[${i}].resolveTarget needs a single-sample color RENDER_ATTACHMENT`;
	}
	return "";
}

function stencilOpsRefusal(load: string | null, store: string | null, stencil: boolean): string {
	if (stencil && (load == null || store == null)) {
		return "depthStencilAttachment.view has a stencil aspect, so stencilLoadOp and " +
			"stencilStoreOp are required";
	}
	if (!stencil && (load != null || store != null)) {
		return "depthStencilAttachment.view has no stencil aspect, so stencilLoadOp and " +
			"stencilStoreOp must be left out";
	}
	return "";
}

// sokol _sg_validate_begin_pass (sokol_gfx.h:24757): every attachment is a renderable view of one
// mip and layer, all of one size, and a resolve target matches its multisampled view.
export function renderPassRefusal(
	descriptor: GPURenderPassDescriptor,
	facts: RenderPassFacts,
): string {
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
		if (!view.depth || !view.renderable) {
			return "depthStencilAttachment.view is not a depth RENDER_ATTACHMENT";
		}
		const stencilOps = stencilOpsRefusal(
			descriptor.depthStencilAttachment.stencilLoadOp,
			descriptor.depthStencilAttachment.stencilStoreOp,
			view.stencil,
		);
		if (stencilOps != "") { return stencilOps; }
		const depth = descriptor.depthStencilAttachment;
		const transient = transientOpsRefusal(
			"depthStencilAttachment.view",
			view.transient,
			depth.depthLoadOp,
			depth.depthStoreOp,
		);
		if (transient != "") { return transient; }
		const transientStencil = transientOpsRefusal(
			"depthStencilAttachment.view",
			view.transient && view.stencil,
			depth.stencilLoadOp,
			depth.stencilStoreOp,
		);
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
export function renderPassExtent(
	descriptor: GPURenderPassDescriptor,
	facts: RenderPassFacts,
): GPUExtent3D {
	for (let i = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if (descriptor.colorAttachments[i].view.id != 0) {
			return {
				width: mipWidth(facts.colors[i]),
				height: mipHeight(facts.colors[i]),
				depthOrArrayLayers: 1,
			};
		}
	}
	return { width: mipWidth(facts.depth), height: mipHeight(facts.depth), depthOrArrayLayers: 1 };
}

export function checkedRenderPass(
	descriptor: GPURenderPassDescriptor,
	facts: RenderPassFacts,
): GPUExtent3D {
	refuse(renderPassRefusal(descriptor, facts));
	const extent = renderPassExtent(descriptor, facts);
	encoder.width = extent.width;
	encoder.height = extent.height;
	return extent;
}
