import {
	vulkanCmdEmptyQuery,
	vulkanCmdResetQuery,
	vulkanCmdTurn,
	vulkanPassBegin,
	vulkanPassEnd,
	vulkanQueryPoolCreate,
	vulkanRenderPassCreate,
	vulkanRenderPassDestroy,
} from "./vulkan.h";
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
	loadOp,
	storeOp,
} from "./conv";
import { writeToTexture } from "./tracker";
import { keepFramebuffer, passBuffer } from "./queue";
import { UPRIGHT, quarterTurn, turnWords } from "./turn";
import { slotOf, textureRecords, viewRecords } from "../pool.ms";
import {
	ResourceError,
	TextureNative,
	VULKAN_OK,
	VulkanResources,
	checked,
	flush,
	settle,
	stopOnVulkan,
} from "./resources";
import {
	GPUExtent3D,
	GPU_MAX_COLOR_ATTACHMENTS,
	GPURenderPassColorAttachment,
	GPURenderPassDepthStencilAttachment,
	GPURenderPassDescriptor,
	stop,
} from "../types.ms";

@passC("-I../../../deps/vulkan-headers/include");

export const COLOR_KEY_WORDS: int32 = 5;
export const DEPTH_KEY_WORDS: int32 = 8;

const COLOR_ACCESS: uint32 = ACCESS_COLOR_ATTACHMENT_READ | ACCESS_COLOR_ATTACHMENT_WRITE;
const DEPTH_ACCESS: uint32 = ACCESS_DEPTH_STENCIL_ATTACHMENT_READ | ACCESS_DEPTH_STENCIL_ATTACHMENT_WRITE;
const DEPTH_STAGES: uint32 = STAGE_EARLY_FRAGMENT_TESTS | STAGE_LATE_FRAGMENT_TESTS;

struct CachedPass {
	start: int32;
	words: int32;
	native: uint64;
}

export struct RenderPassCache {
	keys: Vec<uint32>;
	passes: Vec<CachedPass>;
	resolves: boolean;
	work: uint64;
	workSpent: boolean;
}

export function newRenderPassCache(): RenderPassCache {
	return { keys: [], passes: [], resolves: false, work: 0, workSpent: false };
}

export function newPassKey(): Vec<uint32> {
	return [0];
}

export function colorKeyWords(ref key: Vec<uint32>, format: int32, samples: int32, load: uint32, store: uint32, resolveFormat: int32): void {
	key[0] += 1;
	key.push(format as uint32);
	key.push(samples as uint32);
	key.push(load);
	key.push(store);
	key.push(resolveFormat as uint32);
}

export function unusedColorKeyWords(ref key: Vec<uint32>): void {
	colorKeyWords(key, 0, 1, LOAD_OP_DONT_CARE, STORE_OP_DONT_CARE, 0);
}

export function depthKeyWords(
	ref key: Vec<uint32>,
	format: int32,
	samples: int32,
	load: uint32,
	store: uint32,
	stencilLoad: uint32,
	stencilStore: uint32,
	readOnly: boolean,
): void {
	key.push(1);
	key.push(format as uint32);
	key.push(samples as uint32);
	key.push(load);
	key.push(store);
	key.push(stencilLoad);
	key.push(stencilStore);
	key.push(readOnly ? 1 : 0);
}

export function noDepthKeyWords(ref key: Vec<uint32>): void {
	for (let i: int32 = 0; i < DEPTH_KEY_WORDS; i++) { key.push(0); }
}

export function cachedPass(this cache: RenderPassCache, key: Readonly<Span<uint32>>): uint64 {
	for (const pass of cache.passes) {
		if (pass.words != key.length) { continue; }
		let same = true;
		for (let i: int32 = 0; i < pass.words && same; i++) { same = cache.keys[pass.start + i] == key[i]; }
		if (same) { return pass.native; }
	}
	return 0;
}

export function rememberPass(ref cache: RenderPassCache, key: Readonly<Span<uint32>>, native: uint64): void {
	cache.passes.push({ start: cache.keys.length, words: key.length, native: native });
	for (const word of key) { cache.keys.push(word); }
}

export function renderPassFor(
	ref cache: RenderPassCache,
	key: Readonly<Span<uint32>>,
): Result<uint64, ResourceError> {
	let native = cache.cachedPass(key);
	if (native == 0) {
		try checked(vulkanRenderPassCreate(key[0], key.length as uint32, native));
		rememberPass(cache, key, native);
	}
	return Result.ok(native);
}

export function closeRenderPasses(ref cache: RenderPassCache): void {
	for (const pass of cache.passes) { vulkanRenderPassDestroy(pass.native); }
	cache.passes.length = 0;
	cache.keys.length = 0;
}

@noinline function refuseSlice(member: string): never {
	stop(`${member} is a 3d view: a depth-slice attachment is not built on Vulkan`);
}

function attached(member: string, id: uint32): int32 {
	const view = viewRecords.record(id);
	if (view.dimension == "3d") { refuseSlice(member); }
	return slotOf(view.texture);
}

struct PassAttachments {
	key: Vec<uint32>;
	views: Vec<uint64>;
	clears: Vec<float32>;
	resolves: boolean;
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

// A Qualcomm driver skips the resolve of a pass without work, so one that draws nothing runs an occlusion query
// (Dawn, PhysicalDeviceVk.cpp:1071-1074, CommandBufferVk.cpp:2022-2030, DeviceVk.cpp:1423-1453 @da6952f30).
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
	try checked(passBuffer(r.commandQueue));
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
		if (vulkanCmdEmptyQuery(cache.work, 0) != VULKAN_OK) { stopOnVulkan(); }
		cache.workSpent = true;
	}
	if (vulkanPassEnd() != VULKAN_OK) { stopOnVulkan(); }
}
