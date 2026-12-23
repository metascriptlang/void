import {
	vulkanCmdBindIndexBuffer,
	vulkanCmdBindPipeline,
	vulkanCmdBindSet,
	vulkanCmdBindVertexBuffer,
	vulkanCmdBlendConstants,
	vulkanCmdDispatch,
	vulkanCmdDispatchIndirect,
	vulkanCmdDraw,
	vulkanCmdDrawIndexed,
	vulkanCmdDrawIndexedIndirect,
	vulkanCmdScissor,
	vulkanCmdStencilReference,
	vulkanCmdViewport,
} from "../vulkan.h";
import {
	ACCESS_SHADER_READ,
	ACCESS_SHADER_WRITE,
	LAYOUT_GENERAL,
	STAGE_COMPUTE_SHADER,
	has,
	indexType,
} from "../conv";
import { readFromBuffer, sampleTexture, writeToBuffer, writeToTexture } from "../tracker";
import {
	FRAME_SLOTS,
	ResourceError,
	VULKAN_OK,
	VulkanResources,
	checked,
	flush,
	frameBase,
	stopOnVulkan,
} from "../resources";
import { ScreenTurn, turned } from "../turn";
import {
	BindingKind,
	GPUBuffer,
	GPUBufferUsage,
	GPUColor,
	GPUIndexFormat,
	GPU_UNIFORM_GROUP,
	stop,
} from "../../types.ms";
import { boundFacts } from "../../validate.ms";
import { bindGroupRecords, bufferRecords, pipelineRecords, slotOf } from "../../pool.ms";
import { BindGroupNative, GROUPS, GroupAccess, VulkanPipelines } from "./state";

@passC("-I../../../../deps/vulkan-headers/include");

export function beginBindings(ref p: VulkanPipelines, compute: boolean): void {
	p.bound = { compute: compute };
}

function commanded(code: int32): void {
	if (code != VULKAN_OK) { stopOnVulkan(); }
}

export function setPipeline(ref p: VulkanPipelines, id: uint32): void {
	commanded(vulkanCmdBindPipeline(p.bound.compute ? 1 : 0, p.pipelines[slotOf(id)].native));
}

export function setBindGroup(ref p: VulkanPipelines, index: int32): void {
	p.bound.dirty[index] = true;
}

// Sets are bound at the draw or dispatch, against the pipeline current then, because WebGPU
// lets setBindGroup come before setPipeline and Vulkan binds a set through a pipeline layout.
function applyBindings(ref p: VulkanPipelines, ref r: VulkanResources): void {
	p.bound.drew = true;
	const pipeline = slotOf(boundFacts.pipeline);
	const layout = p.pipelines[pipeline].layout;
	const groups = pipelineRecords.slots[pipeline].groups;
	const relayout = p.bound.appliedLayout != layout;
	for (let g = 0; g < GROUPS; g++) {
		if ((groups & (1 << g)) == 0) { continue; }
		const id = boundFacts.bindGroups[g];
		const native = p.bindGroups[slotOf(id)];
		if (p.bound.compute) { accessGroup(r, native); }
		if (!relayout && !p.bound.dirty[g]) { continue; }
		if (!p.bound.compute) { sampleGroup(r, native); }
		const dynamics = g == GPU_UNIFORM_GROUP
			? bindGroupRecords.slots[slotOf(id)].dynamicCount
			: 0;
		const odd = r.frames % FRAME_SLOTS == 1;
		commanded(vulkanCmdBindSet(
			p.bound.compute ? 1 : 0,
			layout,
			g as uint32,
			odd && native.rotated.set != 0 ? native.rotated.set : native.allocation.set,
			boundFacts.dynamicOffsets[0],
			dynamics as uint32,
		));
		p.bound.dirty[g] = false;
	}
	p.bound.appliedLayout = layout;
}

function sampleAccess(ref r: VulkanResources, access: GroupAccess): void {
	const index = slotOf(access.id);
	const native = r.textures[index].native;
	if (
		!sampleTexture(
			r.tracker,
			native,
			access.firstMip,
			access.mipCount,
			r.textures[index].rest,
			access.stages,
		)
	) {
		stop(
			`a draw samples GPUTexture ${access.id} at a mip level its own render pass draws into`,
		);
	}
}

function sampleGroup(ref r: VulkanResources, group: BindGroupNative): void {
	for (let a = 0; a < group.accessCount; a++) {
		if (group.accesses[a].kind == BindingKind.Texture) { sampleAccess(r, group.accesses[a]); }
	}
}

function accessGroup(ref r: VulkanResources, group: BindGroupNative): void {
	for (let a = 0; a < group.accessCount; a++) {
		const access = group.accesses[a];
		if (access.kind == BindingKind.Uniform || access.kind == BindingKind.StorageBuffer) {
			const buffer = r.buffers[slotOf(access.id)];
			if (access.writable) {
				writeToBuffer(
					r.tracker,
					buffer.native,
					buffer.rest,
					STAGE_COMPUTE_SHADER,
					ACCESS_SHADER_READ | ACCESS_SHADER_WRITE,
				);
			} else {
				readFromBuffer(r.tracker, buffer.native, buffer.rest.stages, buffer.rest.access);
			}
			continue;
		}
		const texture = r.textures[slotOf(access.id)];
		if (access.kind == BindingKind.Texture) {
			sampleAccess(r, access);
		} else {
			writeToTexture(
				r.tracker,
				texture.native,
				access.firstMip,
				texture.rest,
				STAGE_COMPUTE_SHADER,
				ACCESS_SHADER_READ | ACCESS_SHADER_WRITE,
				LAYOUT_GENERAL,
			);
		}
	}
}

export function setVertexBuffer(
	ref r: VulkanResources,
	slot: int32,
	buffer: GPUBuffer,
	offset: int64,
): void {
	if (buffer.id == 0) { return; }
	const b = bufferRecords.slotIndex(buffer.id);
	if (!has(bufferRecords.slots[b].usage, GPUBufferUsage.VERTEX as int32)) {
		stop(`setVertexBuffer: GPUBuffer ${buffer.id} was created without VERTEX`);
	}
	if (offset < 0 || offset > bufferRecords.slots[b].size) {
		stop(
			`setVertexBuffer offset ${offset} is outside GPUBuffer ${buffer.id} of ` +
				`${bufferRecords.slots[b].size}`,
		);
	}
	commanded(vulkanCmdBindVertexBuffer(
		slot as uint32,
		r.buffers[b].native,
		r.buffers[b].frameBase(r) + (offset as uint64),
	));
}

export function setIndexBuffer(
	ref r: VulkanResources,
	buffer: GPUBuffer,
	format: GPUIndexFormat,
	offset: int64,
): void {
	const b = bufferRecords.slotIndex(buffer.id);
	if (!has(bufferRecords.slots[b].usage, GPUBufferUsage.INDEX as int32)) {
		stop(`setIndexBuffer: GPUBuffer ${buffer.id} was created without INDEX`);
	}
	const kind = indexType(format, "setIndexBuffer format");
	const alignment: int64 = kind == 0 ? 2 : 4;
	if (offset < 0 || offset % alignment != 0 || offset > bufferRecords.slots[b].size) {
		stop(
			`setIndexBuffer offset ${offset} is not a multiple of ${alignment} inside GPUBuffer ` +
				`${buffer.id} of ${bufferRecords.slots[b].size}`,
		);
	}
	commanded(vulkanCmdBindIndexBuffer(
		r.buffers[b].native,
		r.buffers[b].frameBase(r) + (offset as uint64),
		kind,
	));
}

export function setViewport(
	turn: ScreenTurn,
	x: float32,
	y: float32,
	width: float32,
	height: float32,
	minDepth: float32,
	maxDepth: float32,
): void {
	const at = turn.turned(x, y, width, height);
	commanded(vulkanCmdViewport(at.x, at.y, at.width, at.height, minDepth, maxDepth));
}

export function setScissorRect(
	turn: ScreenTurn,
	x: int32,
	y: int32,
	width: int32,
	height: int32,
): void {
	const at = turn.turned(x as float32, y as float32, width as float32, height as float32);
	commanded(vulkanCmdScissor(
		at.x as int32,
		at.y as int32,
		at.width as uint32,
		at.height as uint32,
	));
}

export function setBlendConstant(color: GPUColor): void {
	commanded(vulkanCmdBlendConstants(
		color.r as float32,
		color.g as float32,
		color.b as float32,
		color.a as float32,
	));
}

export function setStencilReference(reference: uint32): void {
	commanded(vulkanCmdStencilReference(reference));
}

export function draw(
	ref p: VulkanPipelines,
	ref r: VulkanResources,
	vertexCount: int32,
	instanceCount: int32,
	firstVertex: int32,
	firstInstance: int32,
): void {
	applyBindings(p, r);
	commanded(vulkanCmdDraw(
		vertexCount as uint32,
		instanceCount as uint32,
		firstVertex as uint32,
		firstInstance as uint32,
	));
}

export function drawIndexed(
	ref p: VulkanPipelines,
	ref r: VulkanResources,
	indexCount: int32,
	instanceCount: int32,
	firstIndex: int32,
	baseVertex: int32,
	firstInstance: int32,
): void {
	applyBindings(p, r);
	commanded(vulkanCmdDrawIndexed(
		indexCount as uint32,
		instanceCount as uint32,
		firstIndex as uint32,
		baseVertex,
		firstInstance as uint32,
	));
}

export function multiDrawIndexedIndirect(
	ref p: VulkanPipelines,
	ref r: VulkanResources,
	buffer: GPUBuffer,
	offset: int64,
	drawCount: int32,
): void {
	applyBindings(p, r);
	const native = r.buffers[slotOf(buffer.id)];
	commanded(vulkanCmdDrawIndexedIndirect(
		native.native,
		native.frameBase(r) + (offset as uint64),
		drawCount as uint32,
	));
}

export function dispatchWorkgroups(
	ref p: VulkanPipelines,
	ref r: VulkanResources,
	x: int32,
	y: int32,
	z: int32,
): Result<void, ResourceError> {
	applyBindings(p, r);
	try flush(r);
	return checked(vulkanCmdDispatch(x as uint32, y as uint32, z as uint32));
}

export function dispatchWorkgroupsIndirect(
	ref p: VulkanPipelines,
	ref r: VulkanResources,
	buffer: GPUBuffer,
	offset: int64,
): Result<void, ResourceError> {
	applyBindings(p, r);
	const native = r.buffers[slotOf(buffer.id)];
	readFromBuffer(r.tracker, native.native, native.rest.stages, native.rest.access);
	try flush(r);
	return checked(vulkanCmdDispatchIndirect(
		native.native,
		native.frameBase(r) + (offset as uint64),
	));
}
