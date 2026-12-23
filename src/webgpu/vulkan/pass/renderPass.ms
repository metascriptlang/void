import {
	vulkanCmdEmptyQuery,
	vulkanCmdResetQuery,
	vulkanCmdTurn,
	vulkanPassBegin,
	vulkanPassEnd,
	vulkanQueryPoolCreate,
} from "../vulkan.h";
import {
	ACCESS_COLOR_ATTACHMENT_READ,
	ACCESS_COLOR_ATTACHMENT_WRITE,
	ACCESS_DEPTH_STENCIL_ATTACHMENT_READ,
	ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE,
	ASPECT_STENCIL,
	LAYOUT_COLOR_ATTACHMENT,
	LAYOUT_DEPTH_STENCIL_ATTACHMENT,
	LOAD_OP_DONT_CARE,
	QUERY_OCCLUSION,
	STAGE_COLOR_ATTACHMENT_OUTPUT,
	STAGE_EARLY_FRAGMENT_TESTS,
	STAGE_LATE_FRAGMENT_TESTS,
	STORE_OP_DONT_CARE,
} from "../constants";
import { loadOp, storeOp } from "../conv";
import { keepFramebuffer, passBuffer } from "../queue";
import { ResourceError, checked, commanded } from "../status";
import { writeToTexture } from "../tracker";
import { UPRIGHT, quarterTurn, turnWords } from "../turn";
import { TextureNative, VulkanResources, flush, settle } from "../resources";
import {
	GPUExtent3D,
	GPURenderPassColorAttachment,
	GPURenderPassDepthStencilAttachment,
	GPURenderPassDescriptor,
	GPU_MAX_COLOR_ATTACHMENTS,
	stop,
} from "../../types.ms";
import { slotOf, textureRecords, viewRecords } from "../../pool.ms";
import {
	RenderPassCache,
	colorKeyWords,
	depthKeyWords,
	newPassKey,
	noDepthKeyWords,
	renderPassFor,
	unusedColorKeyWords,
} from "./renderPassCache";

const COLOR_ACCESS: uint32 = ACCESS_COLOR_ATTACHMENT_READ | ACCESS_COLOR_ATTACHMENT_WRITE;
const DEPTH_ACCESS: uint32 = ACCESS_DEPTH_STENCIL_ATTACHMENT_READ |
	ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE;
const DEPTH_STAGES: uint32 = STAGE_EARLY_FRAGMENT_TESTS | STAGE_LATE_FRAGMENT_TESTS;

struct PassAttachments {
	key: Vec<uint32>;
	views: Vec<uint64>;
	clears: Vec<float32>;
	resolves: boolean;
}

@noinline function refuseSlice(member: string): never {
	stop(`${member} is a 3d view: a depth-slice attachment is not built on Vulkan`);
}

function attached(member: string, id: uint32): int32 {
	const view = viewRecords.record(id);
	if (view.dimension == "3d") { refuseSlice(member); }
	return slotOf(view.texture);
}

function writesColor(ref r: VulkanResources, texture: TextureNative, mip: int32): void {
	writeToTexture(
		r.tracker,
		texture.native,
		mip,
		texture.rest,
		STAGE_COLOR_ATTACHMENT_OUTPUT,
		COLOR_ACCESS,
		LAYOUT_COLOR_ATTACHMENT,
	);
}

function unusedColor(ref pass: PassAttachments): void {
	unusedColorKeyWords(pass.key);
	for (let c = 0; c < 4; c++) { pass.clears.push(0.0); }
}

function attachColor(
	ref r: VulkanResources,
	ref pass: PassAttachments,
	attachment: GPURenderPassColorAttachment,
	i: int32,
	extent: GPUExtent3D,
): void {
	const t = attached(`colorAttachments[${i}].view`, attachment.view.id);
	const screen = viewRecords.record(attachment.view.id).swapchain;
	if (screen) {
		r.passTurn = { degrees: r.canvasTurn, width: extent.width, height: extent.height };
	}
	const canvas = screen && r.canvasMsaa.native != 0;
	const texture = canvas ? r.canvasMsaa : r.textures[t];
	let resolveFormat: int32 = 0;
	pass.views.push(canvas ? r.canvasMsaaView : r.views[slotOf(attachment.view.id)].native);
	if (canvas) {
		if (attachment.resolveTarget.id != 0) {
			stop(
				`colorAttachments[${i}].resolveTarget is set on the multisampled canvas, which ` +
					`resolves into the swapchain image itself`,
			);
		}
		const swapchain = r.textures[t];
		resolveFormat = swapchain.info.native;
		pass.views.push(r.views[slotOf(attachment.view.id)].native);
		writesColor(r, swapchain, 0);
	} else if (attachment.resolveTarget.id != 0) {
		const resolve = r.textures[attached(
			`colorAttachments[${i}].resolveTarget`,
			attachment.resolveTarget.id,
		)];
		resolveFormat = resolve.info.native;
		pass.views.push(r.views[slotOf(attachment.resolveTarget.id)].native);
		writesColor(r, resolve, viewRecords.record(attachment.resolveTarget.id).baseMip);
	}
	if (resolveFormat != 0) { pass.resolves = true; }
	colorKeyWords(
		pass.key,
		texture.info.native,
		textureRecords.slots[t].sampleCount,
		loadOp(attachment.loadOp, `colorAttachments[${i}].loadOp`),
		storeOp(attachment.storeOp, `colorAttachments[${i}].storeOp`),
		resolveFormat,
	);
	pass.clears.push(attachment.clearValue.r as float32);
	pass.clears.push(attachment.clearValue.g as float32);
	pass.clears.push(attachment.clearValue.b as float32);
	pass.clears.push(attachment.clearValue.a as float32);
	writesColor(r, texture, viewRecords.record(attachment.view.id).baseMip);
}

function attachDepth(
	ref r: VulkanResources,
	ref pass: PassAttachments,
	depth: GPURenderPassDepthStencilAttachment,
): void {
	const t = attached("depthStencilAttachment.view", depth.view.id);
	const texture = r.textures[t];
	const stencil = (texture.info.aspect & ASPECT_STENCIL) != 0;
	depthKeyWords(
		pass.key,
		texture.info.native,
		textureRecords.slots[t].sampleCount,
		loadOp(depth.depthLoadOp, "depthStencilAttachment.depthLoadOp"),
		storeOp(depth.depthStoreOp, "depthStencilAttachment.depthStoreOp"),
		stencil
			? loadOp(depth.stencilLoadOp, "depthStencilAttachment.stencilLoadOp")
			: LOAD_OP_DONT_CARE,
		stencil
			? storeOp(depth.stencilStoreOp, "depthStencilAttachment.stencilStoreOp")
			: STORE_OP_DONT_CARE,
		false,
	);
	pass.views.push(r.views[slotOf(depth.view.id)].native);
	pass.clears.push(depth.depthClearValue);
	pass.clears.push((depth.stencilClearValue & 0xFF) as float32);
	writeToTexture(
		r.tracker,
		texture.native,
		viewRecords.record(depth.view.id).baseMip,
		texture.rest,
		DEPTH_STAGES,
		DEPTH_ACCESS,
		LAYOUT_DEPTH_STENCIL_ATTACHMENT,
	);
}

// A Qualcomm driver skips the resolve of a pass without work, so one that draws nothing runs an
// occlusion query (Dawn, PhysicalDeviceVk.cpp:1071-1074, CommandBufferVk.cpp:2022-2030,
// DeviceVk.cpp:1423-1453 @da6952f30).
function readyWork(ref cache: RenderPassCache): Result<void, ResourceError> {
	if (cache.work == 0) {
		try checked(vulkanQueryPoolCreate(QUERY_OCCLUSION, 1, cache.work));
		cache.workSpent = true;
	}
	if (cache.workSpent) { try checked(vulkanCmdResetQuery(cache.work, 0)); }
	cache.workSpent = false;
	return Result.ok(null);
}

export function beginRenderPass(
	ref r: VulkanResources,
	ref cache: RenderPassCache,
	descriptor: GPURenderPassDescriptor,
	extent: GPUExtent3D,
): Result<void, ResourceError> {
	settle(r);
	let pass: PassAttachments = { key: newPassKey(), views: [], clears: [], resolves: false };
	let colors: int32 = 0;
	r.passTurn = UPRIGHT;
	for (let i: int32 = 0; i < GPU_MAX_COLOR_ATTACHMENTS; i++) {
		if (descriptor.colorAttachments[i].view.id != 0) { colors = i + 1; }
	}
	for (let i: int32 = 0; i < colors; i++) {
		if (descriptor.colorAttachments[i].view.id == 0) {
			unusedColor(pass);
		} else {
			attachColor(r, pass, descriptor.colorAttachments[i], i, extent);
		}
	}
	if (descriptor.depthStencilAttachment.view.id != 0) {
		attachDepth(r, pass, descriptor.depthStencilAttachment);
	} else {
		noDepthKeyWords(pass.key);
	}
	try flush(r);
	const native = try renderPassFor(cache, pass.key);
	try passBuffer(r.commandQueue);
	cache.resolves = pass.resolves;
	if (pass.resolves) { try readyWork(cache); }
	let framebuffer: uint64 = 0;
	const sideways = quarterTurn(r.passTurn.degrees);
	try checked(vulkanPassBegin(
		native,
		pass.key[0],
		pass.key.length as uint32,
		pass.views[0],
		pass.views.length as uint32,
		(sideways ? extent.height : extent.width) as uint32,
		(sideways ? extent.width : extent.height) as uint32,
		pass.clears[0],
		pass.clears.length as uint32,
		framebuffer,
	));
	keepFramebuffer(r.commandQueue, framebuffer);
	const words = turnWords(r.passTurn);
	try checked(vulkanCmdTurn(words[0]));
	return Result.ok(null);
}

export function endRenderPass(ref cache: RenderPassCache, drew: boolean): void {
	if (cache.resolves && !drew) {
		commanded(vulkanCmdEmptyQuery(cache.work, 0));
		cache.workSpent = true;
	}
	commanded(vulkanPassEnd());
}
