import { GPUBufferUsage, GPUTextureUsage } from "../webgpu/types.ms";
import {
	ACCESS_COLOR_ATTACHMENT_WRITE,
	ACCESS_HOST_READ,
	ACCESS_SHADER_READ,
	ACCESS_TRANSFER_WRITE,
	ASPECT_COLOR,
	LAYOUT_COLOR_ATTACHMENT,
	LAYOUT_GENERAL,
	LAYOUT_SHADER_READ_ONLY,
	LAYOUT_TRANSFER_DST,
	STAGE_COLOR_ATTACHMENT_OUTPUT,
	STAGE_COMPUTE_SHADER,
	STAGE_FRAGMENT_SHADER,
	STAGE_HOST,
	STAGE_VERTEX_SHADER,
	bufferRest,
	compareOp,
	cubeCompatible,
	depthStencilNative,
	formatInfo,
	rowLength,
	textureRest,
} from "../webgpu/vulkan/conv";
import {
	ACCESS_TRANSFER_READ,
	ALL_MIPS,
	LAYOUT_TRANSFER_SRC,
	LAYOUT_UNDEFINED,
	STAGE_TRANSFER,
	cleared,
	copyFromBuffer,
	copyFromTexture,
	endPass,
	endPassKeepingSampled,
	forgetTexture,
	holdsWrite,
	initTexture,
	newTracker,
	readFromTexture,
	sampleTexture,
	writeToBuffer,
	writeToTexture,
} from "../webgpu/vulkan/tracker";

const SHADER_STAGES: uint32 = STAGE_VERTEX_SHADER | STAGE_FRAGMENT_SHADER | STAGE_COMPUTE_SHADER;

function readback(): int32 { return (GPUBufferUsage.MAP_READ as int32) | (GPUBufferUsage.COPY_DST as int32); }

function sampled(): int32 {
	return (GPUTextureUsage.COPY_SRC as int32) | (GPUTextureUsage.COPY_DST as int32) |
		(GPUTextureUsage.TEXTURE_BINDING as int32);
}

test "a readback buffer rests in host reads with transfer added for its copy usage" {
	const rest = bufferRest(readback());
	assert rest.stages == (STAGE_HOST | STAGE_TRANSFER);
	assert rest.access == ACCESS_HOST_READ;
	const staging = bufferRest((GPUBufferUsage.MAP_WRITE as int32) | (GPUBufferUsage.COPY_SRC as int32));
	assert staging.stages == STAGE_TRANSFER;
	assert staging.access == ACCESS_TRANSFER_READ;
}

test "a sampled texture rests in shader-read-only with its copy stages, a copy-only one in general" {
	const rest = textureRest(sampled(), ASPECT_COLOR);
	assert rest.layout == LAYOUT_SHADER_READ_ONLY;
	assert rest.stages == (SHADER_STAGES | STAGE_TRANSFER);
	assert rest.access == (ACCESS_SHADER_READ | ACCESS_TRANSFER_READ);
	const copyOnly = textureRest(GPUTextureUsage.COPY_DST as int32, ASPECT_COLOR);
	assert copyOnly.layout == LAYOUT_GENERAL;
	assert copyOnly.stages == STAGE_TRANSFER;
}

test "a buffer copy waits on the target's resting reads, sees the writes before them, and endPass returns it to them" {
	let t = newTracker();
	const staging = bufferRest((GPUBufferUsage.MAP_WRITE as int32) | (GPUBufferUsage.COPY_SRC as int32));
	const target = bufferRest(readback());
	copyFromBuffer(t, 1);
	writeToBuffer(t, 2, target, STAGE_TRANSFER, ACCESS_TRANSFER_WRITE);
	assert t.sourceStages == target.stages;
	assert t.targetStages == STAGE_TRANSFER;
	assert t.sourceAccess == 0 && t.targetAccess == ACCESS_TRANSFER_WRITE;
	cleared(t);
	endPass(t);
	assert t.sourceStages == STAGE_TRANSFER;
	assert t.targetStages == target.stages;
	assert t.sourceAccess == ACCESS_TRANSFER_WRITE;
	assert t.targetAccess == ACCESS_HOST_READ;
	assert t.copyBuffers.length == 0 && t.writtenBuffers.length == 0;
	assert staging.stages == STAGE_TRANSFER;
}

test "a second write to one buffer is a write-after-write on the first" {
	let t = newTracker();
	const target = bufferRest(readback());
	writeToBuffer(t, 2, target, STAGE_TRANSFER, ACCESS_TRANSFER_WRITE);
	cleared(t);
	writeToBuffer(t, 2, target, STAGE_TRANSFER, ACCESS_TRANSFER_WRITE);
	assert t.sourceStages == STAGE_TRANSFER;
	assert t.sourceAccess == ACCESS_TRANSFER_WRITE;
	assert t.targetAccess == ACCESS_TRANSFER_WRITE;
	assert t.writtenBuffers.length == 1;
}

test "a new texture goes from undefined to transfer-dst for its zero fill, and a copy from it waits on that write" {
	let t = newTracker();
	const rest = textureRest(sampled(), ASPECT_COLOR);
	initTexture(t, 5, rest, STAGE_TRANSFER, ACCESS_TRANSFER_WRITE, LAYOUT_TRANSFER_DST);
	assert t.images.length == 1 && t.images[0].mip == ALL_MIPS;
	assert t.images[0].oldLayout == LAYOUT_UNDEFINED && t.images[0].newLayout == LAYOUT_TRANSFER_DST;
	assert t.images[0].sourceAccess == 0 && t.images[0].targetAccess == ACCESS_TRANSFER_WRITE;
	assert t.sourceStages == 0 && t.targetStages == STAGE_TRANSFER;
	assert t.writtenTextures.length == 1;
	cleared(t);
	copyFromTexture(t, 5, ALL_MIPS, rest);
	assert t.sourceStages == STAGE_TRANSFER;
	assert t.images[0].oldLayout == LAYOUT_TRANSFER_DST && t.images[0].newLayout == LAYOUT_TRANSFER_SRC;
	assert t.images[0].sourceAccess == ACCESS_TRANSFER_WRITE && t.images[0].targetAccess == ACCESS_TRANSFER_READ;
}

test "a copy that leaves a target's layout before the flush carries the attachment write endPass settled" {
	let t = newTracker();
	const rest = textureRest((GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.COPY_SRC as int32), ASPECT_COLOR);
	assert rest.layout == LAYOUT_COLOR_ATTACHMENT;
	writeToTexture(t, 5, 0, rest, STAGE_COLOR_ATTACHMENT_OUTPUT, ACCESS_COLOR_ATTACHMENT_WRITE, LAYOUT_COLOR_ATTACHMENT);
	cleared(t);
	endPass(t);
	assert t.images.length == 0;
	copyFromTexture(t, 5, 0, rest);
	assert t.images.length == 1;
	assert t.images[0].oldLayout == LAYOUT_COLOR_ATTACHMENT && t.images[0].newLayout == LAYOUT_TRANSFER_SRC;
	assert t.images[0].sourceAccess == ACCESS_COLOR_ATTACHMENT_WRITE;
	assert (t.sourceStages & STAGE_COLOR_ATTACHMENT_OUTPUT) != 0;
}

test "after a flush the settled write is gone, so a copy leaves the resting layout from its reads" {
	let t = newTracker();
	const rest = textureRest((GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.COPY_SRC as int32), ASPECT_COLOR);
	writeToTexture(t, 5, 0, rest, STAGE_COLOR_ATTACHMENT_OUTPUT, ACCESS_COLOR_ATTACHMENT_WRITE, LAYOUT_COLOR_ATTACHMENT);
	cleared(t);
	endPass(t);
	cleared(t);
	copyFromTexture(t, 5, 0, rest);
	assert t.images.length == 1;
	assert t.images[0].sourceAccess == 0;
	assert t.sourceStages == rest.stages;
}

test "a layout change on a read waits on the stages it leaves" {
	let t = newTracker();
	const rest = textureRest(sampled(), ASPECT_COLOR);
	copyFromTexture(t, 5, 0, rest);
	assert t.sourceStages == rest.stages;
	assert t.targetStages == STAGE_TRANSFER;
	cleared(t);
	readFromTexture(t, 5, 0, rest, rest.stages, rest.access, rest.layout);
	assert t.sourceStages == STAGE_TRANSFER;
	assert t.images[0].oldLayout == LAYOUT_TRANSFER_SRC && t.images[0].newLayout == LAYOUT_SHADER_READ_ONLY;
	cleared(t);
	readFromTexture(t, 5, 0, rest, rest.stages, rest.access, rest.layout);
	assert t.sourceStages == 0;
	assert t.images.length == 0;
}

function target(): int32 {
	return (GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.TEXTURE_BINDING as int32);
}

test "a target a later pass samples waits only in the stage that samples it, and a later vertex read extends the fragment read" {
	let t = newTracker();
	const rest = textureRest(target(), ASPECT_COLOR);
	writeToTexture(t, 5, 0, rest, STAGE_COLOR_ATTACHMENT_OUTPUT, ACCESS_COLOR_ATTACHMENT_WRITE, LAYOUT_COLOR_ATTACHMENT);
	cleared(t);
	endPassKeepingSampled(t);
	assert !t.pending();
	assert sampleTexture(t, 5, 0, 1, rest, STAGE_FRAGMENT_SHADER);
	assert t.sourceStages == STAGE_COLOR_ATTACHMENT_OUTPUT && t.targetStages == STAGE_FRAGMENT_SHADER;
	assert t.images.length == 1;
	assert t.images[0].oldLayout == LAYOUT_COLOR_ATTACHMENT && t.images[0].newLayout == LAYOUT_SHADER_READ_ONLY;
	assert t.images[0].sourceAccess == ACCESS_COLOR_ATTACHMENT_WRITE && t.images[0].targetAccess == ACCESS_SHADER_READ;
	cleared(t);
	assert sampleTexture(t, 5, 0, 1, rest, STAGE_FRAGMENT_SHADER);
	assert !t.pending();
	assert sampleTexture(t, 5, 0, 1, rest, STAGE_VERTEX_SHADER);
	assert t.sourceStages == STAGE_FRAGMENT_SHADER && t.targetStages == STAGE_VERTEX_SHADER;
	assert t.images.length == 0 && t.targetAccess == ACCESS_SHADER_READ;
	cleared(t);
	assert sampleTexture(t, 5, 0, 1, rest, STAGE_VERTEX_SHADER);
	assert !t.pending();
}

test "a pass draws mip 2 while it samples mip 1 of the same image, and may not sample the mip it draws" {
	let t = newTracker();
	const rest = textureRest(target(), ASPECT_COLOR);
	writeToTexture(t, 5, 1, rest, STAGE_COLOR_ATTACHMENT_OUTPUT, ACCESS_COLOR_ATTACHMENT_WRITE, LAYOUT_COLOR_ATTACHMENT);
	assert t.images.length == 1 && t.images[0].mip == 1;
	cleared(t);
	endPassKeepingSampled(t);
	writeToTexture(t, 5, 2, rest, STAGE_COLOR_ATTACHMENT_OUTPUT, ACCESS_COLOR_ATTACHMENT_WRITE, LAYOUT_COLOR_ATTACHMENT);
	cleared(t);
	assert sampleTexture(t, 5, 1, 1, rest, STAGE_FRAGMENT_SHADER);
	assert t.images.length == 1 && t.images[0].mip == 1;
	assert t.images[0].oldLayout == LAYOUT_COLOR_ATTACHMENT && t.images[0].newLayout == LAYOUT_SHADER_READ_ONLY;
	assert !sampleTexture(t, 5, 0, 3, rest, STAGE_FRAGMENT_SHADER);
	cleared(t);
	endPassKeepingSampled(t);
	assert sampleTexture(t, 5, 0, 3, rest, STAGE_FRAGMENT_SHADER);
	assert t.images.length == 1 && t.images[0].mip == 2;
	assert !t.holdsWrite(5);
}

test "a target no pass sampled settles for every stage at the submit, and a destroyed one leaves the tracker" {
	let t = newTracker();
	const rest = textureRest(target(), ASPECT_COLOR);
	writeToTexture(t, 5, 0, rest, STAGE_COLOR_ATTACHMENT_OUTPUT, ACCESS_COLOR_ATTACHMENT_WRITE, LAYOUT_COLOR_ATTACHMENT);
	writeToTexture(t, 6, 0, rest, STAGE_COLOR_ATTACHMENT_OUTPUT, ACCESS_COLOR_ATTACHMENT_WRITE, LAYOUT_COLOR_ATTACHMENT);
	cleared(t);
	endPassKeepingSampled(t);
	forgetTexture(t, 6);
	assert t.holdsWrite(5) && !t.holdsWrite(6);
	endPass(t);
	assert t.images.length == 1 && t.images[0].image == 5;
	assert (t.targetStages & SHADER_STAGES) == SHADER_STAGES;
	assert !t.holdsWrite(5);
}

test "endPass returns a copied-from texture to its rest after the transfer" {
	let t = newTracker();
	const rest = textureRest(sampled(), ASPECT_COLOR);
	copyFromTexture(t, 5, 0, rest);
	cleared(t);
	endPass(t);
	assert t.sourceStages == STAGE_TRANSFER;
	assert t.targetStages == rest.stages;
	assert t.images.length == 1;
	assert t.images[0].oldLayout == LAYOUT_TRANSFER_SRC && t.images[0].newLayout == LAYOUT_SHADER_READ_ONLY;
	assert t.copyTextures.length == 0;
}

test "formats, rows and members map onto their Vulkan values" {
	assert formatInfo("rgb10a2unorm", 0, "format").native == 64;
	assert formatInfo("rgba8unorm", 0, "format").texelBytes == 4;
	assert formatInfo("depth24plus-stencil8", 129, "format").native == 129;
	assert depthStencilNative(0x200) == 129;
	assert depthStencilNative(0) == 130;
	assert rowLength(256, 4) == 64;
	assert rowLength(52, 4) == 13;
	assert compareOp(null, "compare") == -1;
	assert compareOp("greater-equal", "compare") == 6;
	assert cubeCompatible(false, 64, 64, 6, 1);
	assert !cubeCompatible(false, 64, 64, 6, 4);
	assert !cubeCompatible(true, 64, 64, 6, 1);
}
