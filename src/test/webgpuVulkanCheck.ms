import { compileJobs } from "../webgpu/vulkan/warmPipelines.ms";
import { exists, mkdir, writeFileBytes } from "std/fs";
import {
	KeptPipelines,
	QUIET_FRAMES,
	keepRead,
	noKeptPipelines,
	openKeptPipelines,
	pipelineMade,
	quietEnough,
	takePipelines,
} from "../webgpu/vulkan/pipelineCache";
import { writeKept } from "../webgpu/keptFile";
import {
	GPUBindGroup,
	GPUBindGroupDescriptor,
	GPUBuffer,
	GPUBufferUsage,
	GPUCommandEncoder,
	GPUDevice,
	GPUExtent3D,
	GPUMapMode,
	GPURenderPassDescriptor,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
	GPUShaderStage,
	GPUTexture,
	GPUTextureFormat,
	GPUTextureUsage,
	GPUTextureViewDimension,
	GPUTextureView,
	GPU_NO_QUERY_INDEX,
	GPU_RESOURCE_GROUP,
	GPU_UNIFORM_GROUP,
} from "../webgpu/types.ms";
import { requestDevice } from "../webgpu/device.ms";
import {
	beginWindowFrame,
	closedCommandBuffers,
	emptyPassWorked,
	endWindowFrame,
	screenPassBegins,
	submittedSerial,
	takeWindowFrameMs,
} from "../webgpu/vulkan/backend.ms";
import { frameTicks } from "../webgpu/vulkan/frameTime";
import { FRAMES_IN_FLIGHT } from "../webgpu/vulkan/frame";
import {
	vulkanAdapterDriverVersion,
	vulkanAdapterSelect,
	vulkanDeviceCreate,
	vulkanError,
	vulkanInstanceCreate,
	vulkanPipelineCacheSize,
	vulkanLoaderOpen,
	vulkanShutdown,
	vulkanValidationErrors,
} from "../webgpu/vulkan/vulkan.h";
import {
	BLUE,
	GREEN,
	RED,
	SIZE,
	steppedDepthTexture,
	clearingPass,
	colourTarget,
	colourUniforms,
	drawIndirectRows,
	drawMaskedTriangle,
	drawOverLoadedStencil,
	drawTriangleIn,
	pixel,
	readBack,
	readCounters,
	readbackBuffer,
	resolveBuffer,
	texelAt,
	texels,
	uniformGroup,
	vertexBuffer,
} from "./webgpuFixtures.ms";
import { spirvColoured, spirvCompute, spirvFlat, spirvTextured, spirvTint } from "./vulkanSpirv.ms";
import { programModule, programSource, shaderModuleDescriptor } from "../shader/descriptor";
import { glslIr, glslLinkedIr } from "../shader/emit";
import { ShaderTarget } from "../shader/layout";
import {
	SamplerComparison,
	Texture2d,
	TextureDepth2d,
	TextureDepth2dArray,
	Vec2f,
	Vec4f,
	binding,
	builtin,
	textureLoad,
	textureSampleCompare,
	textureSampleCompareLevel,
	vec2f,
	vec2i,
	vec4f,
} from "../shader/std";

@passC("-I../../deps/vulkan-headers/include");
when (linux) {
	@passL("-ldl");
}

const VULKAN_POWER_HIGH: int32 = 2;
const WHITE: uint32 = 0xFFFFFFFF;
const BLACK: uint32 = 0x000000FF;
const ROW = SIZE * 4;
const TINT_BLOCK = 32;

function closeDeviceOfARedTest(): void { vulkanShutdown(); }

function openDevice(): GPUDevice {
	closeDeviceOfARedTest();
	if (vulkanLoaderOpen() != 0 || vulkanInstanceCreate() != 0 || vulkanAdapterSelect(VULKAN_POWER_HIGH, 0) != 0 || vulkanDeviceCreate() != 0) {
		console.log(`webgpuVulkanCheck: ${vulkanError() as string}`);
		unreachable;
	}
	return requestDevice({
		device: null,
		context: null,
		colorFormat: "rgba8unorm",
		depthFormat: "depth32float",
		sampleCount: 1,
	});
}

function validationErrorsAfterClose(device: GPUDevice): int32 {
	device.destroy();
	vulkanShutdown();
	return vulkanValidationErrors();
}

function flatShader(device: GPUDevice): GPUShaderModule {
	let descriptor: GPUShaderModuleDescriptor = {
		label: "flat",
		vertexEntryPoint: "vs",
		fragmentEntryPoint: "fs",
		vertexBytecode: spirvFlat(),
		fragmentBytecode: spirvFlat(),
	};
	descriptor.bindings.push({ group: GPU_UNIFORM_GROUP, binding: 0, kind: "uniform", visibility: GPUShaderStage.FRAGMENT as int32, size: 16 });
	return device.createShaderModule(descriptor);
}

function colouredShader(device: GPUDevice): GPUShaderModule {
	return device.createShaderModule({
		label: "coloured",
		vertexEntryPoint: "vs",
		fragmentEntryPoint: "fs",
		vertexBytecode: spirvColoured(),
		fragmentBytecode: spirvColoured(),
	});
}

function flatDescriptor(module: GPUShaderModule, sampleCount: int32): GPURenderPipelineDescriptor {
	let descriptor: GPURenderPipelineDescriptor = { label: "flat" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 8;
	descriptor.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
	descriptor.multisample.count = sampleCount;
	return descriptor;
}

function flatPipeline(device: GPUDevice, sampleCount: int32): GPURenderPipeline {
	return device.createRenderPipeline(flatDescriptor(flatShader(device), sampleCount));
}

function stencilTester(device: GPUDevice): GPURenderPipeline {
	const module = flatShader(device);
	let descriptor: GPURenderPipelineDescriptor = { label: "stencil equal" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 8;
	descriptor.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
	descriptor.primitive.topology = "triangle-strip";
	descriptor.depthStencil.format = "depth24plus-stencil8";
	descriptor.depthStencil.depthCompare = "always";
	descriptor.depthStencil.stencilFront = { compare: "equal", passOp: "keep" };
	descriptor.depthStencil.stencilBack = { compare: "equal", passOp: "keep" };
	return device.createRenderPipeline(descriptor);
}

function readTexture(device: GPUDevice, texture: GPUTexture): Vec<uint8> {
	const destination = readbackBuffer(device, ROW * SIZE);
	const encoder = device.createCommandEncoder();
	encoder.copyTextureToBuffer(
		{ texture: texture },
		{ buffer: destination, offset: 0, bytesPerRow: ROW, rowsPerImage: SIZE },
		{ width: SIZE, height: SIZE, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	return readBack(destination);
}

function drawTriangle(device: GPUDevice, sampleCount: int32, dynamicOffset: uint32): Vec<uint8> {
	const pipeline = flatPipeline(device, sampleCount);
	const group = uniformGroup(device, pipeline, colourUniforms(device));
	const vertices = vertexBuffer(device, 24);
	const triangle: Vec<float32> = [-0.5, -0.5, 0.0, 0.5, 0.5, -0.5];
	device.queue.writeBuffer(vertices, 0, triangle);
	const target = colourTarget(device, sampleCount);
	let resolved = target;
	let resolveView: GPUTextureView = { id: 0 };
	if (sampleCount > 1) {
		resolved = colourTarget(device, 1);
		resolveView = resolved.createView({ label: null });
	}
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), resolveView));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, vertices, 0);
	const offsets: Vec<uint32> = [dynamicOffset];
	pass.setBindGroup(GPU_UNIFORM_GROUP, group, offsets);
	pass.draw(3, 1, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	return readTexture(device, resolved);
}

function words(values: Readonly<Span<int32>>): Vec<uint8> {
	let bytes: Vec<uint8> = [];
	for (const value of values) {
		const bits = value as uint32;
		for (let shift: uint32 = 0; shift < 32; shift += 8) { bytes.push(((bits >> shift) & 0xFF) as uint8); }
	}
	return bytes;
}

function wordAt(bytes: Vec<uint8>, i: int32): uint32 {
	let value: uint32 = 0;
	for (let b = 3; b >= 0; b--) { value = (value << 8) | (bytes[i * 4 + b] as uint32); }
	return value;
}

test "a Vulkan triangle takes its colour from the uniform block at the dynamic offset" {
	const device = openDevice();
	assert device.getAdapterInfo().originTopLeft && device.getAdapterInfo().depthZeroToOne;
	const pixels = drawTriangle(device, 1, 256);
	assert pixel(pixels, 0, 0) == BLUE;
	assert pixel(pixels, 32, 32) == GREEN;
	assert pixel(pixels, 63, 63) == BLUE;
	const live = device.liveCounts();
	assert live.buffers == 3 && live.textures == 1 && live.views == 1 && live.shaderModules == 1 && live.pipelines == 1;
	assert validationErrorsAfterClose(device) == 0;
}

test "transient uniforms and vertices written each frame draw that frame's colour as their per-frame copies wrap" {
	const device = openDevice();
	const pipeline = flatPipeline(device, 1);
	const uniforms = device.createBuffer({
		label: "transient colour",
		size: 16,
		usage: (GPUBufferUsage.UNIFORM as int32) | (GPUBufferUsage.COPY_DST as int32),
		transient: true,
	});
	const vertices = device.createBuffer({
		label: "transient triangle",
		size: 24,
		usage: (GPUBufferUsage.VERTEX as int32) | (GPUBufferUsage.COPY_DST as int32),
		transient: true,
	});
	const group = uniformGroup(device, pipeline, uniforms);
	const target = colourTarget(device, 1);
	const destination = readbackBuffer(device, ROW * SIZE);
	const colours: Vec<float32> = [1.0, 0.0, 0.0, 1.0, 0.0, 1.0, 0.0, 1.0, 1.0, 1.0, 1.0, 1.0];
	const expected: uint32[3] = [RED, GREEN, WHITE];
	for (let frame = 0; frame < 5; frame++) {
		const c = (frame % 3) * 4;
		const colour: Vec<float32> = [colours[c], colours[c + 1], colours[c + 2], colours[c + 3]];
		device.queue.writeBuffer(uniforms, 0, colour);
		const shift = (frame as float32) * 0.1;
		const triangle: Vec<float32> = [-0.5 + shift, -0.5, 0.0 + shift, 0.5, 0.5 + shift, -0.5];
		device.queue.writeBuffer(vertices, 0, triangle);
		const encoder = device.createCommandEncoder();
		const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 }));
		pass.setPipeline(pipeline);
		pass.setVertexBuffer(0, vertices, 0);
		const offsets: Vec<uint32> = [0];
		pass.setBindGroup(GPU_UNIFORM_GROUP, group, offsets);
		pass.draw(3, 1, 0, 0);
		pass.end();
		encoder.copyTextureToBuffer(
			{ texture: target },
			{ buffer: destination, offset: 0, bytesPerRow: ROW, rowsPerImage: SIZE },
			{ width: SIZE, height: SIZE, depthOrArrayLayers: 1 },
		);
		device.queue.submit(encoder.finish());
		const pixels = readBack(destination);
		const x = 32 + frame * 3;
		assert pixel(pixels, x, 32) == expected[frame % 3];
		assert pixel(pixels, 0, 0) == BLUE;
	}
	assert validationErrorsAfterClose(device) == 0;
}

test "a colour target with writeMask 0 keeps its clear colour where an omitted mask takes the triangle" {
	const device = openDevice();
	const target = colourTarget(device, 1);
	drawMaskedTriangle(device, flatShader(device), 0, target);
	assert pixel(readTexture(device, target), 32, 32) == BLUE;
	drawMaskedTriangle(device, flatShader(device), null, target);
	assert pixel(readTexture(device, target), 32, 32) == RED;
	assert validationErrorsAfterClose(device) == 0;
}

test "two indexed indirect records in one call honour firstIndex, baseVertex and firstInstance" {
	const device = openDevice();
	const target = colourTarget(device, 1);
	drawIndirectRows(device, colouredShader(device), target);
	const pixels = readTexture(device, target);
	assert pixel(pixels, 2, 32) == GREEN;
	assert pixel(pixels, 61, 32) == RED;
	assert pixel(pixels, 32, 32) == BLUE;
	assert validationErrorsAfterClose(device) == 0;
}

test "a stencil cleared to 1 and stored is loaded by the next pass while that pass clears its depth" {
	const device = openDevice();
	const target = colourTarget(device, 1);
	drawOverLoadedStencil(device, stencilTester(device), target);
	const pixels = readTexture(device, target);
	assert pixel(pixels, 0, 0) == GREEN && pixel(pixels, 63, 63) == GREEN;
	assert validationErrorsAfterClose(device) == 0;
}

test "a 4x multisampled target resolves into its single-sample resolve target" {
	const device = openDevice();
	const pixels = drawTriangle(device, 4, 0);
	assert pixel(pixels, 0, 0) == BLUE;
	assert pixel(pixels, 32, 32) == RED;
	assert validationErrorsAfterClose(device) == 0;
}

test "a 4x pass that draws nothing resolves its clear colour and records the work a Qualcomm driver resolves for" {
	const device = openDevice();
	for (let i = 0; i < 2; i++) {
		const resolved = colourTarget(device, 1);
		const encoder = device.createCommandEncoder();
		encoder.beginRenderPass(clearingPass(
			colourTarget(device, 4).createView({ label: null }),
			resolved.createView({ label: null }),
		)).end();
		assert emptyPassWorked();
		device.queue.submit(encoder.finish());
		assert pixel(readTexture(device, resolved), 32, 32) == BLUE;
	}
	assert pixel(drawTriangle(device, 4, 0), 32, 32) == RED;
	assert !emptyPassWorked();
	assert validationErrorsAfterClose(device) == 0;
}

test "two passes draw through one transient multisampled colour and depth, and only the resolve keeps their picture" {
	const device = openDevice();
	const attachment = (GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.TRANSIENT_ATTACHMENT as int32);
	const size = { width: SIZE, height: SIZE, depthOrArrayLayers: 1 } as GPUExtent3D;
	const colour = device.createTexture({ label: "transient colour", size: size, format: "rgba8unorm", usage: attachment, sampleCount: 4 });
	const depth = device.createTexture({ label: "transient depth", size: size, format: "depth32float", usage: attachment, sampleCount: 4 });
	const module = flatShader(device);
	let flat: GPURenderPipelineDescriptor = { label: "flat over depth" };
	flat.vertex.module = module;
	flat.vertex.buffers[0].arrayStride = 8;
	flat.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
	flat.fragment.module = module;
	flat.fragment.targets[0].format = "rgba8unorm";
	flat.multisample.count = 4;
	flat.depthStencil.format = "depth32float";
	flat.depthStencil.depthCompare = "less";
	flat.depthStencil.depthWriteEnabled = true;
	const pipeline = device.createRenderPipeline(flat);
	const group = uniformGroup(device, pipeline, colourUniforms(device));
	const vertices = vertexBuffer(device, 24);
	const triangle: Vec<float32> = [-0.5, -0.5, 0.0, 0.5, 0.5, -0.5];
	device.queue.writeBuffer(vertices, 0, triangle);
	const kept: Vec<GPUTexture> = [colourTarget(device, 1), colourTarget(device, 1)];
	const encoder = device.createCommandEncoder();
	for (let i = 0; i < 2; i++) {
		let descriptor = clearingPass(colour.createView({ label: null }), kept[i].createView({ label: null }));
		descriptor.colorAttachments[0].storeOp = "discard";
		descriptor.depthStencilAttachment = {
			view: depth.createView({ label: null }), depthClearValue: 1.0, depthLoadOp: "clear", depthStoreOp: "discard",
		};
		const pass = encoder.beginRenderPass(descriptor);
		pass.setPipeline(pipeline);
		pass.setVertexBuffer(0, vertices, 0);
		const offsets: Vec<uint32> = [(i * 256) as uint32];
		pass.setBindGroup(GPU_UNIFORM_GROUP, group, offsets);
		pass.draw(3, 1, 0, 0);
		pass.end();
	}
	device.queue.submit(encoder.finish());
	const first = readTexture(device, kept[0]);
	const second = readTexture(device, kept[1]);
	assert pixel(first, 0, 0) == BLUE && pixel(first, 32, 32) == RED;
	assert pixel(second, 0, 0) == BLUE && pixel(second, 32, 32) == GREEN;
	assert validationErrorsAfterClose(device) == 0;
}

test "back-face-culled ccw quads take one uniform group at three dynamic offsets, drawn, indexed and in a top-right viewport" {
	const device = openDevice();
	let shader: GPUShaderModuleDescriptor = {
		label: "tint",
		vertexEntryPoint: "vs",
		fragmentEntryPoint: "fs",
		vertexBytecode: spirvTint(),
		fragmentBytecode: spirvTint(),
	};
	shader.bindings.push({
		group: GPU_UNIFORM_GROUP,
		binding: 0,
		kind: "uniform",
		visibility: (GPUShaderStage.VERTEX as int32) | (GPUShaderStage.FRAGMENT as int32),
		size: TINT_BLOCK,
	});
	const module = device.createShaderModule(shader);
	let descriptor: GPURenderPipelineDescriptor = { label: "tint" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 8;
	descriptor.vertex.buffers[0].attributes[0] = { format: "sint32x2", offset: 0, shaderLocation: 0 };
	descriptor.primitive.frontFace = "ccw";
	descriptor.primitive.cullMode = "back";
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
	const pipeline = device.createRenderPipeline(descriptor);
	const vertices = vertexBuffer(device, 48);
	const quad: int32[12] = [-1, 0, 0, 0, 0, 1, -1, 0, 0, 1, -1, 1];
	device.queue.writeBuffer(vertices, 0, words(quad));
	const indices = device.createBuffer({
		label: "indices",
		size: 12,
		usage: (GPUBufferUsage.INDEX as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	const order: Vec<uint16> = [0, 1, 2, 3, 4, 5];
	device.queue.writeBuffer(indices, 0, order);
	const tints = device.createBuffer({
		label: "tints",
		size: 512 + TINT_BLOCK,
		usage: (GPUBufferUsage.UNIFORM as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	const red: int32[8] = [255, 0, 0, 255, 0, 0, 0, 0];
	const blue: int32[8] = [0, 0, 255, 255, 1, -1, 0, 0];
	const green: int32[8] = [0, 255, 0, 255, 0, 0, 0, 0];
	device.queue.writeBuffer(tints, 0, words(red));
	device.queue.writeBuffer(tints, 256, words(blue));
	device.queue.writeBuffer(tints, 512, words(green));
	let entries: GPUBindGroupDescriptor = { label: "tints", layout: pipeline.getBindGroupLayout(GPU_UNIFORM_GROUP) };
	entries.entries[0] = { binding: 0, buffer: tints, offset: 0, size: TINT_BLOCK };
	const group = device.createBindGroup(entries);
	const target = colourTarget(device, 1);
	let pass: GPURenderPassDescriptor = { label: "tint" };
	pass.colorAttachments[0] = {
		view: target.createView({ label: null }),
		resolveTarget: { id: 0 },
		clearValue: { r: 0.0, g: 0.0, b: 0.0, a: 1.0 },
		loadOp: "clear",
		storeOp: "store",
	};
	const encoder = device.createCommandEncoder();
	const render = encoder.beginRenderPass(pass);
	render.setPipeline(pipeline);
	render.setVertexBuffer(0, vertices, 0);
	const first: Vec<uint32> = [0];
	render.setBindGroup(GPU_UNIFORM_GROUP, group, first);
	render.draw(6, 1, 0, 0);
	const second: Vec<uint32> = [256];
	render.setBindGroup(GPU_UNIFORM_GROUP, group, second);
	render.setIndexBuffer(indices, "uint16", 0);
	render.drawIndexed(6, 1, 0, 0, 0);
	const third: Vec<uint32> = [512];
	render.setBindGroup(GPU_UNIFORM_GROUP, group, third);
	render.setViewport((SIZE / 2) as float32, 0.0, (SIZE / 2) as float32, (SIZE / 2) as float32, 0.0, 1.0);
	render.draw(6, 1, 0, 0);
	render.end();
	device.queue.submit(encoder.finish());
	const pixels = readTexture(device, target);
	assert pixel(pixels, 8, 8) == RED && pixel(pixels, 24, 24) == RED;
	assert pixel(pixels, 40, 40) == BLUE && pixel(pixels, 56, 56) == BLUE;
	assert pixel(pixels, 40, 8) == GREEN && pixel(pixels, 56, 8) == BLACK && pixel(pixels, 40, 24) == BLACK;
	assert pixel(pixels, 8, 40) == BLACK;
	assert validationErrorsAfterClose(device) == 0;
}

test "a queue write into a MAP_READ buffer lands before a mapAsync that follows it without a submit" {
	const device = openDevice();
	const destination = readbackBuffer(device, 16);
	const bytes: Vec<uint8> = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
	device.queue.writeBuffer(destination, 0, bytes);
	const read = readBack(destination);
	for (let i = 0; i < 16; i++) { assert read[i] == (i + 1) as uint8; }
	assert validationErrorsAfterClose(device) == 0;
}

test "a buffer range copies to a MAP_READ buffer and a mapped range reads it back" {
	const device = openDevice();
	const source = device.createBuffer({
		label: "source",
		size: 16,
		usage: (GPUBufferUsage.COPY_SRC as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	const bytes: Vec<uint8> = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
	device.queue.writeBuffer(source, 0, bytes);
	const destination = readbackBuffer(device, 32);
	const encoder = device.createCommandEncoder();
	encoder.copyBufferToBuffer(source, 4, destination, 8, 8);
	device.queue.submit(encoder.finish());
	const read = readBack(destination);
	assert read.length == 32;
	for (let i = 0; i < 8; i++) { assert read[8 + i] == (5 + i) as uint8; }
	assert read[7] == 0 && read[16] == 0;
	assert validationErrorsAfterClose(device) == 0;
}

test "a MAP_WRITE buffer filled through a mapped range copies to a MAP_READ buffer" {
	const device = openDevice();
	const upload = device.createBuffer({
		label: "upload",
		size: 16,
		usage: (GPUBufferUsage.MAP_WRITE as int32) | (GPUBufferUsage.COPY_SRC as int32),
	});
	upload.mapAsync(GPUMapMode.WRITE as int32, 0, 0);
	const bytes: Vec<uint8> = [9, 8, 7, 6, 5, 4, 3, 2];
	upload.writeMappedRange(8, bytes);
	upload.unmap();
	const destination = readbackBuffer(device, 16);
	const encoder = device.createCommandEncoder();
	encoder.copyBufferToBuffer(upload, 8, destination, 0, 8);
	device.queue.submit(encoder.finish());
	destination.mapAsync(GPUMapMode.READ as int32, 0, 8);
	const read = destination.getMappedRange(0, 8);
	destination.unmap();
	assert read.length == 8;
	for (let i = 0; i < 8; i++) { assert read[i] == (9 - i) as uint8; }
	assert validationErrorsAfterClose(device) == 0;
}

const MARKED = 16;

function marked(count: int32): Vec<uint8> {
	let bytes: Vec<uint8> = [];
	for (let i: int32 = 0; i < count; i++) { bytes.push(171); }
	return bytes;
}

function copyable(device: GPUDevice): GPUTexture {
	return device.createTexture({
		label: "copyable",
		size: { width: SIZE, height: SIZE, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.COPY_SRC as int32) | (GPUTextureUsage.COPY_DST as int32),
		sampleCount: 1,
		mipLevelCount: 1,
	});
}

function copyableBuffer(device: GPUDevice): GPUBuffer {
	return device.createBuffer({
		label: "copyable",
		size: ROW * SIZE,
		usage: (GPUBufferUsage.COPY_SRC as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
}

function readBuffer(device: GPUDevice, buffer: GPUBuffer): Vec<uint8> {
	const destination = readbackBuffer(device, ROW * SIZE);
	const encoder = device.createCommandEncoder();
	encoder.copyBufferToBuffer(buffer, 0, destination, 0, ROW * SIZE);
	device.queue.submit(encoder.finish());
	return readBack(destination);
}

function allZero(bytes: Vec<uint8>): boolean {
	for (const byte of bytes) {
		if (byte != 0) { return false; }
	}
	return true;
}

test "buffers and textures made where destroyed ones lived read zero" {
	const device = openDevice();
	const keptBuffer = copyableBuffer(device);
	const keptTexture = copyable(device);
	let buffers: Vec<GPUBuffer> = [];
	let textures: Vec<GPUTexture> = [];
	const marks = marked(ROW * SIZE);
	for (let i: int32 = 0; i < MARKED; i++) {
		const buffer = copyableBuffer(device);
		device.queue.writeBuffer(buffer, 0, marks);
		buffers.push(buffer);
		const texture = copyable(device);
		device.queue.writeTexture({ texture: texture }, marks, { offset: 0, bytesPerRow: ROW, rowsPerImage: SIZE }, { width: SIZE, height: SIZE, depthOrArrayLayers: 1 });
		textures.push(texture);
	}
	assert !allZero(readBuffer(device, buffers[0])) && !allZero(readTexture(device, textures[0]));
	for (const buffer of buffers) { buffer.destroy(); }
	for (const texture of textures) { texture.destroy(); }
	assert allZero(readBuffer(device, keptBuffer)) && allZero(readTexture(device, keptTexture));
	for (let i: int32 = 0; i < MARKED; i++) {
		assert allZero(readBuffer(device, copyableBuffer(device)));
		assert allZero(readTexture(device, copyable(device)));
	}
	assert validationErrorsAfterClose(device) == 0;
}

test "a 1000-byte buffer and a 13x7 texture written at a 56-byte pitch round trip byte for byte" {
	const device = openDevice();
	let bufferBytes: Vec<uint8> = new Array(1000);
	for (let i = 0; i < 1000; i++) { bufferBytes[i] = ((i * 7 + 3) % 251) as uint8; }
	const stored = device.createBuffer({
		label: "stored",
		size: 1000,
		usage: (GPUBufferUsage.COPY_DST as int32) | (GPUBufferUsage.COPY_SRC as int32) | (GPUBufferUsage.VERTEX as int32),
	});
	device.queue.writeBuffer(stored, 0, bufferBytes);
	const pitch = 14 * 4;
	let source: Vec<uint8> = new Array(pitch * 7);
	for (let y = 0; y < 7; y++) {
		for (let x = 0; x < pitch; x++) { source[y * pitch + x] = ((y * 31 + x * 5 + 1) % 253) as uint8; }
	}
	const texture = device.createTexture({
		label: "odd",
		size: { width: 13, height: 7, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.COPY_SRC as int32) | (GPUTextureUsage.COPY_DST as int32) | (GPUTextureUsage.TEXTURE_BINDING as int32),
		sampleCount: 1,
	});
	device.queue.writeTexture({ texture: texture }, source, { offset: 0, bytesPerRow: pitch, rowsPerImage: 7 }, { width: 13, height: 7, depthOrArrayLayers: 1 });
	const bufferBack = readbackBuffer(device, 1000);
	const texelsBack = readbackBuffer(device, 256 * 7);
	const encoder = device.createCommandEncoder();
	encoder.copyBufferToBuffer(stored, 0, bufferBack, 0, 1000);
	encoder.copyTextureToBuffer(
		{ texture: texture },
		{ buffer: texelsBack, offset: 0, bytesPerRow: 256, rowsPerImage: 7 },
		{ width: 13, height: 7, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	const readBuffer = readBack(bufferBack);
	for (let i = 0; i < 1000; i++) { assert readBuffer[i] == bufferBytes[i]; }
	const readTexels = readBack(texelsBack);
	for (let y = 0; y < 7; y++) {
		for (let x = 0; x < 13 * 4; x++) { assert readTexels[y * 256 + x] == source[y * pitch + x]; }
	}
	assert validationErrorsAfterClose(device) == 0;
}

test "a writeTexture sub-rect reads back through copyTextureToBuffer with a 256-byte row" {
	const device = openDevice();
	const texture = device.createTexture({
		label: "atlas",
		size: { width: 8, height: 4, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.COPY_DST as int32) | (GPUTextureUsage.COPY_SRC as int32),
		sampleCount: 1,
	});
	let data: Vec<uint8> = new Array(8 * 4 * 4);
	for (let i = 0; i < 32; i++) {
		data[i * 4] = i as uint8;
		data[i * 4 + 1] = (i * 2) as uint8;
		data[i * 4 + 2] = (i * 3) as uint8;
		data[i * 4 + 3] = 255;
	}
	device.queue.writeTexture({ texture: texture }, data, { offset: 0, bytesPerRow: 32, rowsPerImage: 4 }, { width: 8, height: 4, depthOrArrayLayers: 1 });
	const destination = readbackBuffer(device, 1024);
	const encoder = device.createCommandEncoder();
	encoder.copyTextureToBuffer(
		{ texture: texture, origin: { x: 2, y: 1, z: 0 } },
		{ buffer: destination, offset: 0, bytesPerRow: 256, rowsPerImage: 2 },
		{ width: 4, height: 2, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	const read = readBack(destination);
	for (let y = 0; y < 2; y++) {
		for (let x = 0; x < 4; x++) {
			const i = (y + 1) * 8 + x + 2;
			const want = ((i as uint32) << 24) | (((i * 2) as uint32) << 16) | (((i * 3) as uint32) << 8) | 255;
			assert texelAt(read, 256, x, y) == want;
		}
	}
	assert validationErrorsAfterClose(device) == 0;
}

function clearTarget(device: GPUDevice, format: GPUTextureFormat): GPUTexture {
	return device.createTexture({
		label: format,
		size: { width: SIZE, height: SIZE, depthOrArrayLayers: 1 },
		format: format,
		usage: (GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.COPY_SRC as int32),
		sampleCount: 1,
	});
}

test "unorm, uint and depth targets clear, a later pass loads them, and each copies back byte for byte" {
	const device = openDevice();
	const unorm = clearTarget(device, "rgba8unorm");
	const integer = clearTarget(device, "rgba8uint");
	const depth = clearTarget(device, "depth32float");
	const unormView = unorm.createView({ label: null });
	const encoder = device.createCommandEncoder();
	let first: GPURenderPassDescriptor = { label: "clear" };
	first.colorAttachments[0] = { view: unormView, resolveTarget: { id: 0 }, clearValue: { r: 0.2, g: 0.6, b: 1.0, a: 1.0 }, loadOp: "clear", storeOp: "store" };
	first.depthStencilAttachment.view = depth.createView({ label: null });
	first.depthStencilAttachment.depthLoadOp = "clear";
	first.depthStencilAttachment.depthStoreOp = "store";
	first.depthStencilAttachment.depthClearValue = 0.5;
	encoder.beginRenderPass(first).end();
	let second: GPURenderPassDescriptor = { label: "load" };
	second.colorAttachments[0] = { view: unormView, resolveTarget: { id: 0 }, clearValue: { r: 0.0, g: 0.0, b: 0.0, a: 0.0 }, loadOp: "load", storeOp: "store" };
	second.colorAttachments[1] = { view: integer.createView({ label: null }), resolveTarget: { id: 0 }, clearValue: { r: 7, g: 8, b: 9, a: 10 }, loadOp: "clear", storeOp: "store" };
	encoder.beginRenderPass(second).end();
	encoder.beginRenderPass(second).end();
	const readbacks: Vec<GPUBuffer> = [readbackBuffer(device, ROW * SIZE), readbackBuffer(device, ROW * SIZE), readbackBuffer(device, ROW * SIZE)];
	const targets: Vec<GPUTexture> = [unorm, integer, depth];
	for (let i = 0; i < 3; i++) {
		encoder.copyTextureToBuffer(
			{ texture: targets[i] },
			{ buffer: readbacks[i], offset: 0, bytesPerRow: ROW, rowsPerImage: SIZE },
			{ width: SIZE, height: SIZE, depthOrArrayLayers: 1 },
		);
	}
	device.queue.submit(encoder.finish());
	const loaded = readBack(readbacks[0]);
	const integers = readBack(readbacks[1]);
	const half = readBack(readbacks[2]);
	for (let y = 0; y < SIZE; y++) {
		for (let x = 0; x < SIZE; x++) {
			assert texelAt(loaded, ROW, x, y) == 0x3399FFFF;
			assert texelAt(integers, ROW, x, y) == 0x0708090A;
			assert texelAt(half, ROW, x, y) == 0x0000003F;
		}
	}
	assert validationErrorsAfterClose(device) == 0;
}

test "copyTextureToTexture copies mip 1 into a region of mip 0 of another texture" {
	const device = openDevice();
	const mips = device.createTexture({
		label: "mips",
		size: { width: 8, height: 8, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.COPY_DST as int32) | (GPUTextureUsage.COPY_SRC as int32),
		sampleCount: 1,
		mipLevelCount: 2,
	});
	const canvas = device.createTexture({
		label: "canvas",
		size: { width: 8, height: 8, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.COPY_DST as int32) | (GPUTextureUsage.COPY_SRC as int32),
		sampleCount: 1,
	});
	device.queue.writeTexture({ texture: canvas }, texels(255, 0, 0, 64), { offset: 0, bytesPerRow: 32, rowsPerImage: 8 }, { width: 8, height: 8, depthOrArrayLayers: 1 });
	device.queue.writeTexture({ texture: mips, mipLevel: 1 }, texels(0, 255, 0, 16), { offset: 0, bytesPerRow: 16, rowsPerImage: 4 }, { width: 4, height: 4, depthOrArrayLayers: 1 });
	const destination = readbackBuffer(device, 256 * 8);
	const encoder = device.createCommandEncoder();
	encoder.copyTextureToTexture(
		{ texture: mips, mipLevel: 1 },
		{ texture: canvas, origin: { x: 2, y: 2, z: 0 } },
		{ width: 4, height: 4, depthOrArrayLayers: 1 },
	);
	encoder.copyTextureToBuffer(
		{ texture: canvas },
		{ buffer: destination, offset: 0, bytesPerRow: 256, rowsPerImage: 8 },
		{ width: 8, height: 8, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	const read = readBack(destination);
	assert texelAt(read, 256, 1, 1) == RED;
	assert texelAt(read, 256, 2, 2) == GREEN && texelAt(read, 256, 5, 5) == GREEN;
	assert texelAt(read, 256, 6, 6) == RED && texelAt(read, 256, 2, 6) == RED;
	assert validationErrorsAfterClose(device) == 0;
}

test "one writeBuffer of 68 MB, past the upload page, lands whole beside the small write after it" {
	const device = openDevice();
	const count: int32 = 17 * 1024 * 1024;
	const target = device.createBuffer({
		label: "large",
		size: (count as int64) * 4 + 256,
		usage: (GPUBufferUsage.COPY_SRC as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	let data: Vec<uint32> = new Array(count);
	for (let i = 0; i < count; i++) { data[i] = i as uint32; }
	device.queue.writeBuffer(target, 0, data);
	const after: Vec<uint32> = [0xC0FFEE01];
	device.queue.writeBuffer(target, (count as int64) * 4, after);
	const destination = readbackBuffer(device, 256);
	const encoder = device.createCommandEncoder();
	encoder.copyBufferToBuffer(target, 0, destination, 0, 128);
	encoder.copyBufferToBuffer(target, (count as int64) * 4 - 124, destination, 128, 128);
	device.queue.submit(encoder.finish());
	const read = readBack(destination);
	assert wordAt(read, 31) == 31;
	assert wordAt(read, 32) == (count - 31) as uint32;
	assert wordAt(read, 62) == (count - 1) as uint32;
	assert wordAt(read, 63) == 0xC0FFEE01;
	assert validationErrorsAfterClose(device) == 0;
}

test "a buffer region at an offset with a 256-byte row copies into a texture sub-rect" {
	const device = openDevice();
	const source = device.createBuffer({
		label: "texels",
		size: 512,
		usage: (GPUBufferUsage.COPY_SRC as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	let data: Vec<uint8> = new Array(288);
	for (let i = 0; i < 288; i++) { data[i] = 0; }
	for (let row = 0; row < 2; row++) {
		for (let column = 0; column < 4; column++) {
			const at = 16 + row * 256 + column * 4;
			data[at] = (column + 1) as uint8;
			data[at + 1] = (row + 1) as uint8;
			data[at + 2] = 7;
			data[at + 3] = 255;
		}
	}
	device.queue.writeBuffer(source, 0, data);
	const texture = device.createTexture({
		label: "target",
		size: { width: 8, height: 4, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.COPY_DST as int32) | (GPUTextureUsage.COPY_SRC as int32),
		sampleCount: 1,
	});
	const destination = readbackBuffer(device, 1024);
	const encoder = device.createCommandEncoder();
	encoder.copyBufferToTexture(
		{ buffer: source, offset: 16, bytesPerRow: 256, rowsPerImage: 2 },
		{ texture: texture, origin: { x: 3, y: 1, z: 0 } },
		{ width: 4, height: 2, depthOrArrayLayers: 1 },
	);
	encoder.copyTextureToBuffer(
		{ texture: texture },
		{ buffer: destination, offset: 0, bytesPerRow: 256, rowsPerImage: 4 },
		{ width: 8, height: 4, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	const read = readBack(destination);
	assert texelAt(read, 256, 3, 1) == 0x010107FF;
	assert texelAt(read, 256, 6, 2) == 0x040207FF;
	assert texelAt(read, 256, 2, 1) == 0;
	assert texelAt(read, 256, 3, 3) == 0;
	assert validationErrorsAfterClose(device) == 0;
}

function texturedPipeline(device: GPUDevice): GPURenderPipeline {
	let shader: GPUShaderModuleDescriptor = {
		label: "textured",
		vertexEntryPoint: "vs",
		fragmentEntryPoint: "fs",
		vertexBytecode: spirvTextured(),
		fragmentBytecode: spirvTextured(),
	};
	shader.bindings.push({ group: GPU_RESOURCE_GROUP, binding: 0, kind: "texture", visibility: GPUShaderStage.FRAGMENT as int32, sampleType: "float" });
	shader.bindings.push({ group: GPU_RESOURCE_GROUP, binding: 1, kind: "sampler", visibility: GPUShaderStage.FRAGMENT as int32, samplerType: "filtering" });
	const module = device.createShaderModule(shader);
	let descriptor: GPURenderPipelineDescriptor = { label: "textured" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 8;
	descriptor.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
	return device.createRenderPipeline(descriptor);
}

function checkerTexture(device: GPUDevice): GPUTexture {
	return device.createTexture({
		label: "checker",
		size: { width: 2, height: 2, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.TEXTURE_BINDING as int32) | (GPUTextureUsage.COPY_DST as int32),
		sampleCount: 1,
	});
}

function writeChecker(device: GPUDevice, texture: GPUTexture, texels: Vec<uint8>): void {
	device.queue.writeTexture({ texture: texture }, texels, { offset: 0, bytesPerRow: 8, rowsPerImage: 2 }, { width: 2, height: 2, depthOrArrayLayers: 1 });
}

function samplingGroup(device: GPUDevice, pipeline: GPURenderPipeline, texture: GPUTexture): GPUBindGroup {
	let entries: GPUBindGroupDescriptor = { label: "sampled", layout: pipeline.getBindGroupLayout(GPU_RESOURCE_GROUP) };
	entries.entries[0] = { binding: 0, textureView: texture.createView({ label: null }) };
	entries.entries[1] = { binding: 1, sampler: device.createSampler({ label: "nearest", magFilter: "nearest", minFilter: "nearest" }) };
	return device.createBindGroup(entries);
}

function quadVertices(device: GPUDevice): GPUBuffer {
	const vertices = vertexBuffer(device, 48);
	const quad: Vec<float32> = [-1.0, -1.0, 1.0, -1.0, 1.0, 1.0, -1.0, -1.0, 1.0, 1.0, -1.0, 1.0];
	device.queue.writeBuffer(vertices, 0, quad);
	return vertices;
}

function drawSampled(encoder: GPUCommandEncoder, pipeline: GPURenderPipeline, group: GPUBindGroup, vertices: GPUBuffer, target: GPUTexture): void {
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, vertices, 0);
	const noOffsets: Vec<uint32> = [];
	pass.setBindGroup(GPU_RESOURCE_GROUP, group, noOffsets);
	pass.draw(6, 1, 0, 0);
	pass.end();
}

function copyOut(encoder: GPUCommandEncoder, target: GPUTexture, destination: GPUBuffer): void {
	encoder.copyTextureToBuffer(
		{ texture: target },
		{ buffer: destination, offset: 0, bytesPerRow: ROW, rowsPerImage: SIZE },
		{ width: SIZE, height: SIZE, depthOrArrayLayers: 1 },
	);
}

const CHECKER: Vec<uint8> = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255];
const CHECKER_COLOURS: uint32[4] = [RED, GREEN, BLUE, WHITE];

function rotatedChecker(by: int32): Vec<uint8> {
	let texels: Vec<uint8> = [];
	for (let texel = 0; texel < 4; texel++) {
		const from = ((texel + by) % 4) * 4;
		for (let b = 0; b < 4; b++) { texels.push(CHECKER[from + b]); }
	}
	return texels;
}

test "a texture-sampler pair samples the last write of a 2x2 texture, row 0 at uv v = 0" {
	const device = openDevice();
	const pipeline = texturedPipeline(device);
	const texture = checkerTexture(device);
	const grey: Vec<uint8> = [9, 9, 9, 255, 9, 9, 9, 255, 9, 9, 9, 255, 9, 9, 9, 255];
	writeChecker(device, texture, grey);
	writeChecker(device, texture, CHECKER);
	const group = samplingGroup(device, pipeline, texture);
	const vertices = quadVertices(device);
	const target = colourTarget(device, 1);
	const encoder = device.createCommandEncoder();
	drawSampled(encoder, pipeline, group, vertices, target);
	device.queue.submit(encoder.finish());
	const pixels = readTexture(device, target);
	assert pixel(pixels, 16, 48) == RED;
	assert pixel(pixels, 48, 48) == GREEN;
	assert pixel(pixels, 16, 16) == BLUE;
	assert pixel(pixels, 48, 16) == WHITE;
	assert validationErrorsAfterClose(device) == 0;
}

export struct StepCorner {
	position: Vec2f;
}

export struct StepPixel {
	@builtin(position) clip: Vec4f;
}

export struct StepDepth {
	@binding(0) depth: TextureDepth2d;
	@binding(0) depthSampler: SamplerComparison;
}

export struct StepLayers {
	@binding(0) depth: TextureDepth2dArray;
	@binding(0) depthSampler: SamplerComparison;
}

export function halfDepthVs(input: StepCorner): StepPixel {
	return { clip: vec4f(input.position.x, input.position.y, 0.5, 1.0) };
}

export function whiteFs(input: StepPixel): Vec4f {
	return vec4f(1.0, 1.0, 1.0, 1.0);
}

export function compareFs(input: StepPixel, b: StepDepth): Vec4f {
	return vec4f(
		textureSampleCompare(b.depth, b.depthSampler, vec2f(0.25, 0.5), 0.75),
		textureSampleCompare(b.depth, b.depthSampler, vec2f(0.75, 0.5), 0.75),
		textureSampleCompare(b.depth, b.depthSampler, vec2f(0.75, 0.5), 0.5),
		textureSampleCompare(b.depth, b.depthSampler, vec2f(0.5, 0.5), 0.75),
	);
}

export function compareLayerFs(input: StepPixel, b: StepLayers): Vec4f {
	return vec4f(
		textureSampleCompareLevel(b.depth, b.depthSampler, vec2f(0.25, 0.5), 0, 0.75),
		textureSampleCompareLevel(b.depth, b.depthSampler, vec2f(0.75, 0.5), 0, 0.75),
		textureSampleCompareLevel(b.depth, b.depthSampler, vec2f(0.75, 0.5), 0, 0.5),
		textureSampleCompareLevel(b.depth, b.depthSampler, vec2f(0.5, 0.5), 0, 0.75),
	);
}

function printedDescriptor(name: string, vertexText: string, fragmentText: string): GPUShaderModuleDescriptor {
	const m = programModule(vertexText, fragmentText, []);
	if (!m.ok) { throw new Error(name + ": " + m.error); }
	const source = programSource(m.value, ShaderTarget.Spirv);
	if (!source.ok) { throw new Error(name + ": " + source.error); }
	return shaderModuleDescriptor(name, source.value);
}

function bindingNamed(descriptor: GPUShaderModuleDescriptor, kind: string): int32 {
	for (const binding of descriptor.bindings) {
		if (binding.kind == kind) { return binding.binding; }
	}
	throw new Error(`${descriptor.label ?? ""} reflects no ${kind} binding`);
}

// Depth 1.0 left of the step and 0.5 right of it: a plain read of the texels would give 1, 0.5, 0.5
// and 0.75, a less comparison 1, 0, 0 and 0.5; less-equal gives 1, 0, 1 and half of each.
function comparedCentre(device: GPUDevice, fragmentText: string, dimension: GPUTextureViewDimension): uint32 {
	const texture = steppedDepthTexture(device, device.createShaderModule(printedDescriptor("white", glslIr(halfDepthVs), glslIr(whiteFs))));
	const depth = texture.createView({ label: null, dimension: dimension });
	const compare = printedDescriptor("compare", glslIr(halfDepthVs), fragmentText);
	const module = device.createShaderModule(compare);
	let descriptor: GPURenderPipelineDescriptor = { label: "compare" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 8;
	descriptor.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
	const pipeline = device.createRenderPipeline(descriptor);
	const sampler = device.createSampler({ label: "less-equal", magFilter: "linear", minFilter: "linear", compare: "less-equal" });
	let groupDescriptor: GPUBindGroupDescriptor = { label: "depth", layout: pipeline.getBindGroupLayout(GPU_RESOURCE_GROUP) };
	groupDescriptor.entries[0] = { binding: bindingNamed(compare, "texture"), textureView: depth };
	groupDescriptor.entries[1] = { binding: bindingNamed(compare, "sampler"), sampler: sampler };
	const group = device.createBindGroup(groupDescriptor);
	const target = colourTarget(device, 1);
	const encoder = device.createCommandEncoder();
	drawSampled(encoder, pipeline, group, quadVertices(device), target);
	device.queue.submit(encoder.finish());
	return pixel(readTexture(device, target), 32, 32);
}

test "a less-equal comparison sampler reads a 2d depth texture lit, shadowed, lit at equality and half of each across a depth step" {
	const device = openDevice();
	const centre = comparedCentre(device, glslIr(compareFs), "2d");
	const half = (centre & 0xFF) as int32;
	assert (centre & 0xFFFFFF00) == 0xFF00FF00;
	assert half >= 124 && half <= 132;
	assert validationErrorsAfterClose(device) == 0;
}

test "textureSampleCompareLevel reads layer 0 of a 2d-array depth view as the 2d comparison does" {
	const device = openDevice();
	const centre = comparedCentre(device, glslIr(compareLayerFs), "2d-array");
	const half = (centre & 0xFF) as int32;
	assert (centre & 0xFFFFFF00) == 0xFF00FF00;
	assert half >= 124 && half <= 132;
	assert validationErrorsAfterClose(device) == 0;
}

export struct TintedPixel {
	@builtin(position) clip: Vec4f;
	tint: Vec4f;
}

export struct TintTexture {
	@binding(0) source: Texture2d;
}

export function vertexReadVs(input: StepCorner, b: TintTexture): TintedPixel {
	return {
		clip: vec4f(input.position.x, input.position.y, 0.0, 1.0),
		tint: textureLoad(b.source, vec2i(16, 48), 0),
	};
}

export function tintFs(input: TintedPixel): Vec4f {
	return input.tint;
}

test "a target one pass draws is sampled by the next pass's fragments, then by a third pass's vertices" {
	const device = openDevice();
	const textured = texturedPipeline(device);
	const checker = checkerTexture(device);
	writeChecker(device, checker, CHECKER);
	const drawn = device.createTexture({
		label: "drawn",
		size: { width: SIZE, height: SIZE, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.TEXTURE_BINDING as int32),
		sampleCount: 1,
	});
	const source = printedDescriptor("vertexRead", glslIr(vertexReadVs), glslLinkedIr(tintFs, vertexReadVs));
	const slot = source.bindings[0].binding;
	assert source.bindings[0].visibility == (GPUShaderStage.VERTEX as int32);
	const module = device.createShaderModule(source);
	let descriptor: GPURenderPipelineDescriptor = { label: "vertexRead" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 8;
	descriptor.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
	const pipeline = device.createRenderPipeline(descriptor);
	let entries: GPUBindGroupDescriptor = { label: "vertexRead", layout: pipeline.getBindGroupLayout(GPU_RESOURCE_GROUP) };
	entries.entries[0] = { binding: slot, textureView: drawn.createView({ label: null }) };
	const vertexGroup = device.createBindGroup(entries);
	const checkerGroup = samplingGroup(device, textured, checker);
	const drawnGroup = samplingGroup(device, textured, drawn);
	const vertices = quadVertices(device);
	const byFragment = colourTarget(device, 1);
	const byVertex = colourTarget(device, 1);
	for (let frame = 0; frame < 2; frame++) {
		const encoder = device.createCommandEncoder();
		drawSampled(encoder, textured, checkerGroup, vertices, drawn);
		drawSampled(encoder, textured, drawnGroup, vertices, byFragment);
		drawSampled(encoder, pipeline, vertexGroup, vertices, byVertex);
		device.queue.submit(encoder.finish());
	}
	const fragmentPixels = readTexture(device, byFragment);
	assert pixel(fragmentPixels, 16, 16) == RED && pixel(fragmentPixels, 48, 16) == GREEN;
	assert pixel(readTexture(device, byVertex), 32, 32) == RED;
	assert validationErrorsAfterClose(device) == 0;
}

test "each mip is drawn from the one before it in the same image, and the last keeps the uploaded colours" {
	const device = openDevice();
	const pipeline = texturedPipeline(device);
	const mips = 3;
	const image = device.createTexture({
		label: "mips",
		size: { width: 8, height: 8, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.TEXTURE_BINDING as int32) |
			(GPUTextureUsage.COPY_DST as int32) | (GPUTextureUsage.COPY_SRC as int32),
		sampleCount: 1,
		mipLevelCount: mips,
	});
	let texels: Vec<uint8> = [];
	for (let at = 0; at < 64; at++) {
		const quadrant = (at % 8 >= 4 ? 1 : 0) + (at >= 32 ? 2 : 0);
		for (let b = 0; b < 4; b++) { texels.push(CHECKER[quadrant * 4 + b]); }
	}
	device.queue.writeTexture({ texture: image }, texels, { offset: 0, bytesPerRow: 32, rowsPerImage: 8 }, { width: 8, height: 8, depthOrArrayLayers: 1 });
	const vertices = quadVertices(device);
	const noOffsets: Vec<uint32> = [];
	const encoder = device.createCommandEncoder();
	for (let mip = 1; mip < mips; mip++) {
		let entries: GPUBindGroupDescriptor = { label: "mip", layout: pipeline.getBindGroupLayout(GPU_RESOURCE_GROUP) };
		entries.entries[0] = { binding: 0, textureView: image.createView({ label: null, baseMipLevel: mip - 1, mipLevelCount: 1 }) };
		entries.entries[1] = { binding: 1, sampler: device.createSampler({ label: "nearest", magFilter: "nearest", minFilter: "nearest" }) };
		const pass = encoder.beginRenderPass(clearingPass(image.createView({ label: null, baseMipLevel: mip, mipLevelCount: 1 }), { id: 0 }));
		pass.setPipeline(pipeline);
		pass.setVertexBuffer(0, vertices, 0);
		pass.setBindGroup(GPU_RESOURCE_GROUP, device.createBindGroup(entries), noOffsets);
		pass.draw(6, 1, 0, 0);
		pass.end();
	}
	const target = colourTarget(device, 1);
	drawSampled(encoder, pipeline, samplingGroup(device, pipeline, image), vertices, target);
	const last = readbackBuffer(device, ROW * 2);
	encoder.copyTextureToBuffer(
		{ texture: image, mipLevel: mips - 1 },
		{ buffer: last, offset: 0, bytesPerRow: ROW, rowsPerImage: 2 },
		{ width: 2, height: 2, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	const drawn = readBack(last);
	const sampled = readTexture(device, target);
	assert pixel(drawn, 0, 0) == RED && pixel(drawn, 1, 0) == GREEN;
	assert pixel(drawn, 0, 1) == BLUE && pixel(drawn, 1, 1) == WHITE;
	assert pixel(sampled, 16, 48) == RED && pixel(sampled, 48, 16) == WHITE;
	assert validationErrorsAfterClose(device) == 0;
}

test "a frame split at its screen pass submits the offscreen pass first, and the pass after the split samples what it drew" {
	const device = openDevice();
	const pipeline = texturedPipeline(device);
	const checker = checkerTexture(device);
	const offscreen = device.createTexture({
		label: "offscreen",
		size: { width: SIZE, height: SIZE, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.TEXTURE_BINDING as int32),
		sampleCount: 1,
	});
	const target = colourTarget(device, 1);
	const checkerGroup = samplingGroup(device, pipeline, checker);
	const offscreenGroup = samplingGroup(device, pipeline, offscreen);
	const destination = readbackBuffer(device, ROW * SIZE);
	for (let frame = 0; frame < 3; frame++) {
		beginWindowFrame();
		const first = submittedSerial();
		writeChecker(device, checker, rotatedChecker(frame));
		const before = quadVertices(device);
		const encoder = device.createCommandEncoder();
		drawSampled(encoder, pipeline, checkerGroup, before, offscreen);
		screenPassBegins();
		assert submittedSerial() == first + 1;
		const after = quadVertices(device);
		drawSampled(encoder, pipeline, offscreenGroup, after, target);
		copyOut(encoder, target, destination);
		device.queue.submit(encoder.finish());
		assert submittedSerial() == first + 1;
		endWindowFrame(0, 0);
		assert submittedSerial() == first + 2;
		const pixels = readBack(destination);
		assert pixel(pixels, 16, 16) == CHECKER_COLOURS[frame % 4];
		assert pixel(pixels, 48, 16) == CHECKER_COLOURS[(1 + frame) % 4];
		assert pixel(pixels, 16, 48) == CHECKER_COLOURS[(2 + frame) % 4];
		assert pixel(pixels, 48, 48) == CHECKER_COLOURS[(3 + frame) % 4];
		before.destroy();
		after.destroy();
	}
	assert validationErrorsAfterClose(device) == 0;
}

test "a frame with no screen pass submits its pass as the pass ends and the rest at the frame's end, and a read inside a frame submits what the frame holds" {
	const device = openDevice();
	const pipeline = texturedPipeline(device);
	const checker = checkerTexture(device);
	writeChecker(device, checker, CHECKER);
	const group = samplingGroup(device, pipeline, checker);
	const vertices = quadVertices(device);
	const target = colourTarget(device, 1);
	const destination = readbackBuffer(device, ROW * SIZE);
	for (let frame = 0; frame < 2; frame++) {
		beginWindowFrame();
		const first = submittedSerial();
		const encoder = device.createCommandEncoder();
		drawSampled(encoder, pipeline, group, vertices, target);
		copyOut(encoder, target, destination);
		device.queue.submit(encoder.finish());
		assert submittedSerial() == first + 1;
		let reads: uint64 = 0;
		if (frame == 1) {
			const pixels = readBack(destination);
			assert submittedSerial() == first + 2;
			assert pixel(pixels, 16, 48) == RED && pixel(pixels, 48, 16) == WHITE;
			reads = 1;
		}
		endWindowFrame(0, 0);
		assert submittedSerial() == first + 2 + reads;
		const pixels = readBack(destination);
		assert pixel(pixels, 16, 48) == RED;
		assert pixel(pixels, 48, 48) == GREEN;
		assert pixel(pixels, 16, 16) == BLUE;
		assert pixel(pixels, 48, 16) == WHITE;
	}
	assert validationErrorsAfterClose(device) == 0;
}

test "a compute pass triples-plus-one 256 elements twice, the second dispatch indirect and reading the first's output" {
	const device = openDevice();
	let shader: GPUShaderModuleDescriptor = { label: "triple", computeEntryPoint: "main", computeBytecode: spirvCompute() };
	shader.workgroupSize = [64, 1, 1];
	shader.bindings.push({ group: GPU_RESOURCE_GROUP, binding: 0, kind: "storage-buffer", visibility: GPUShaderStage.COMPUTE as int32, bufferType: "read-only-storage" });
	shader.bindings.push({ group: GPU_RESOURCE_GROUP, binding: 1, kind: "storage-buffer", visibility: GPUShaderStage.COMPUTE as int32, bufferType: "storage" });
	const pipeline = device.createComputePipeline({ label: "triple", compute: { module: device.createShaderModule(shader), entryPoint: "main" } });
	const usage = (GPUBufferUsage.STORAGE as int32) | (GPUBufferUsage.COPY_SRC as int32) | (GPUBufferUsage.COPY_DST as int32);
	const input = device.createBuffer({ label: "input", size: 1024, usage: usage });
	const middle = device.createBuffer({ label: "middle", size: 1024, usage: usage });
	const output = device.createBuffer({ label: "output", size: 1024, usage: usage });
	let values: Vec<uint32> = [];
	for (let i = 0; i < 256; i++) { values.push(i as uint32); }
	device.queue.writeBuffer(input, 0, values);
	const arguments = device.createBuffer({
		label: "arguments",
		size: 12,
		usage: (GPUBufferUsage.INDIRECT as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	const counts: Vec<uint32> = [4, 1, 1];
	device.queue.writeBuffer(arguments, 0, counts);
	let firstEntries: GPUBindGroupDescriptor = { label: "first", layout: pipeline.getBindGroupLayout(GPU_RESOURCE_GROUP) };
	firstEntries.entries[0] = { binding: 0, buffer: input };
	firstEntries.entries[1] = { binding: 1, buffer: middle };
	let secondEntries: GPUBindGroupDescriptor = { label: "second", layout: pipeline.getBindGroupLayout(GPU_RESOURCE_GROUP) };
	secondEntries.entries[0] = { binding: 0, buffer: middle };
	secondEntries.entries[1] = { binding: 1, buffer: output };
	const readback = readbackBuffer(device, 1024);
	const noOffsets: Vec<uint32> = [];
	const encoder = device.createCommandEncoder();
	encoder.beginRenderPass(clearingPass(colourTarget(device, 1).createView({ label: null }), { id: 0 })).end();
	const pass = encoder.beginComputePass({ label: null });
	pass.setPipeline(pipeline);
	pass.setBindGroup(GPU_RESOURCE_GROUP, device.createBindGroup(firstEntries), noOffsets);
	pass.dispatchWorkgroups(4, 1, 1);
	pass.setBindGroup(GPU_RESOURCE_GROUP, device.createBindGroup(secondEntries), noOffsets);
	pass.dispatchWorkgroupsIndirect(arguments, 0);
	pass.end();
	encoder.copyBufferToBuffer(output, 0, readback, 0, 1024);
	device.queue.submit(encoder.finish());
	const read = readBack(readback);
	for (let i = 0; i < 256; i++) { assert wordAt(read, i) == ((i as uint32) * 3 + 1) * 3 + 1; }
	assert validationErrorsAfterClose(device) == 0;
}

test "a compute pass behind a render pass records into a command buffer of its own, one behind a compute pass does not" {
	const device = openDevice();
	const encoder = device.createCommandEncoder();
	encoder.beginRenderPass(clearingPass(colourTarget(device, 1).createView({ label: null }), { id: 0 })).end();
	const closed = closedCommandBuffers();
	encoder.beginComputePass({ label: null }).end();
	assert closedCommandBuffers() == closed + 1;
	encoder.beginComputePass({ label: null }).end();
	assert closedCommandBuffers() == closed + 1;
	device.queue.submit(encoder.finish());
	assert validationErrorsAfterClose(device) == 0;
}

test "the limits are the adapter's within Void's ceilings and the features say what its formats can do" {
	const device = openDevice();
	const limits = device.limits();
	assert limits.maxTextureDimension2D >= 4096 && limits.maxTextureDimension3D >= 256 && limits.maxTextureArrayLayers >= 256;
	assert limits.maxBindGroups == 2 && limits.maxColorAttachments >= 4 && limits.maxVertexAttributes >= 16;
	assert limits.maxUniformBufferBindingSize >= 16384 && limits.maxStorageBufferBindingSize >= 134217728;
	assert limits.maxStorageBuffersInVertexStage > 0 && limits.maxStorageBuffersInVertexStage <= limits.maxStorageBuffersPerShaderStage;
	assert limits.maxComputeWorkgroupSizeX >= 256 && limits.maxComputeInvocationsPerWorkgroup >= 256;
	assert limits.maxComputeWorkgroupsPerDimension >= 65535;
	assert limits.minUniformBufferOffsetAlignment <= 256 && limits.minStorageBufferOffsetAlignment <= 256;
	const features = device.features();
	assert features.has("timestamp-query") && features.has("texture-compression-bc");
	assert validationErrorsAfterClose(device) == 0;
}

test "labels and debug groups balance across an encoder, a render pass and a compute pass" {
	const device = openDevice();
	const target = colourTarget(device, 1);
	const encoder = device.createCommandEncoder();
	encoder.pushDebugGroup("frame");
	encoder.insertDebugMarker("before");
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 }));
	pass.pushDebugGroup("inside");
	pass.insertDebugMarker("marker");
	pass.popDebugGroup();
	pass.end();
	const compute = encoder.beginComputePass({ label: "compute" });
	compute.pushDebugGroup("compute group");
	compute.popDebugGroup();
	compute.end();
	encoder.popDebugGroup();
	device.queue.submit(encoder.finish());
	assert pixel(readTexture(device, target), 5, 5) == BLUE;
	assert validationErrorsAfterClose(device) == 0;
}

test "timestamps around a render pass and an empty compute pass resolve to non-decreasing nanoseconds" {
	const device = openDevice();
	assert device.features().has("timestamp-query");
	const set = device.createQuerySet({ label: "timing", type: "timestamp", count: 4 });
	const pipeline = flatPipeline(device, 1);
	const target = colourTarget(device, 1);
	let descriptor = clearingPass(target.createView({ label: null }), { id: 0 });
	descriptor.timestampWrites = { querySet: set, beginningOfPassWriteIndex: 0, endOfPassWriteIndex: 1 };
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(descriptor);
	drawTriangleIn(device, pipeline, pass);
	pass.end();
	const compute = encoder.beginComputePass({
		label: "timed compute",
		timestampWrites: { querySet: set, beginningOfPassWriteIndex: 2, endOfPassWriteIndex: GPU_NO_QUERY_INDEX },
	});
	compute.end();
	const resolved = resolveBuffer(device, 24);
	encoder.resolveQuerySet(set, 0, 3, resolved, 0);
	device.queue.submit(encoder.finish());
	const times = readCounters(device, resolved, 3);
	assert times[0] > 0;
	assert times[1] >= times[0];
	assert times[2] >= times[1];
	set.destroy();
	assert validationErrorsAfterClose(device) == 0;
}

test "a frame's ticks begin where the frame before ended, when that came later, across a counter that wraps" {
	assert frameTicks(100, 150, 0, 64) == 50;
	assert frameTicks(100, 150, 90, 64) == 50;
	assert frameTicks(100, 150, 120, 64) == 30;
	assert frameTicks(250, 10, 255, 8) == 11;
	assert frameTicks(250, 10, 240, 8) == 16;
}

function clearedFrame(device: GPUDevice, target: GPUTexture): void {
	beginWindowFrame();
	screenPassBegins();
	const encoder = device.createCommandEncoder();
	encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 })).end();
	device.queue.submit(encoder.finish());
	endWindowFrame(0, 0);
}

test "a window frame's GPU time is read when its slot comes round, and taken once" {
	const device = openDevice();
	const target = clearTarget(device, "rgba8unorm");
	for (let i = 0; i < FRAMES_IN_FLIGHT; i++) {
		clearedFrame(device, target);
		assert takeWindowFrameMs() == 0.0;
	}
	clearedFrame(device, target);
	assert takeWindowFrameMs() > 0.0;
	assert takeWindowFrameMs() == 0.0;
	for (let i = 0; i < FRAMES_IN_FLIGHT * 2; i++) {
		beginWindowFrame();
		endWindowFrame(0, 0);
	}
	const _rest = takeWindowFrameMs();
	beginWindowFrame();
	endWindowFrame(0, 0);
	assert takeWindowFrameMs() == 0.0;
	assert validationErrorsAfterClose(device) == 0;
}

test "pipelines made on this driver are kept once 120 frames made no other, and a file of another driver is not read" {
	const path = "out/vulkanPipelines.cache";
	const _out = mkdir("out");
	const _emptied = writeFileBytes(path, []);
	const device = openDevice();
	let first = openKeptPipelines(path);
	assert first.ok && first.value.keptBytes == 0;
	let kept = first.value;
	assert !quietEnough(kept);
	const _flat = flatPipeline(device, 1);
	pipelineMade(kept);
	for (let i = 1; i < QUIET_FRAMES; i++) { assert !quietEnough(kept); }
	assert quietEnough(kept);
	const data = takePipelines(kept);
	assert data.length > 32 && (data.length as int32) == kept.keptBytes;
	assert !quietEnough(kept) && takePipelines(kept).length == 0;
	const driver = vulkanAdapterDriverVersion();
	writeKept(path, data, driver);
	assert !exists(path + ".part");
	const again = openKeptPipelines(path);
	assert again.ok && again.value.keptBytes == (data.length as int32);
	writeKept(path, data, driver + 1);
	const updated = openKeptPipelines(path);
	assert updated.ok && updated.value.keptBytes == 0;
	data[16] = data[16] ^ 0xff;
	writeKept(path, data, driver);
	const foreign = openKeptPipelines(path);
	assert foreign.ok && foreign.value.keptBytes == 0;
	writeKept(path, data.slice(0, 20), driver);
	const cut = openKeptPipelines(path);
	assert cut.ok && cut.value.keptBytes == 0;
	assert validationErrorsAfterClose(device) == 0;
}

test "a driver that writes fewer bytes than it announced has those kept" {
	let kept: KeptPipelines = { ...noKeptPipelines(), path: "out/short.cache", grew: true };
	const announced: uint8[] = [1, 2, 3, 4, 5, 6];
	assert keepRead(kept, announced, 4).length == 4 && kept.keptBytes == 6;
	assert keepRead(kept, announced, 0).length == 0;
}

test "asked pipelines are all compiled while the drawing thread never turns its loop" {
	const device = openDevice();
	const shader = flatShader(device);
	const _one = device.askRenderPipeline(flatDescriptor(shader, 1));
	const last = device.askRenderPipeline(flatDescriptor(shader, 4));
	const started = performance.now();
	while (device.renderPipelineWaits(last) && performance.now() - started < 10000) {}
	assert !device.renderPipelineWaits(last);
	assert validationErrorsAfterClose(device) == 0;
}

test "pipelines asked and polled one by one are compiled by one job at a time" {
	const device = openDevice();
	const shader = flatShader(device);
	let last: int32 = 0;
	let most: int32 = 0;
	for (let i = 0; i < 8; i++) {
		last = device.askRenderPipeline(flatDescriptor(shader, i % 2 == 0 ? 1 : 4));
		const _waits: boolean = device.renderPipelineWaits(last);
		most = Math.max(most, compileJobs()) as int32;
	}
	const started = performance.now();
	while (device.renderPipelineWaits(last) && performance.now() - started < 10000) {}
	assert !device.renderPipelineWaits(last) && most == 1;
	assert validationErrorsAfterClose(device) == 0;
}

test "nine render passes in one submit all draw" {
	const device = openDevice();
	const encoder = device.createCommandEncoder();
	const targets: GPUTexture[] = [];
	for (let i = 0; i < 9; i++) {
		const target = clearTarget(device, "rgba8unorm");
		targets.push(target);
		encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 })).end();
	}
	device.queue.submit(encoder.finish());
	for (const target of targets) { assert pixel(readTexture(device, target), 0, 0) == BLUE; }
	assert validationErrorsAfterClose(device) == 0;
}

test "an asked pipeline is compiled into the device's cache on another thread, and making it then adds nothing" {
	const device = openDevice();
	const descriptor = flatDescriptor(flatShader(device), 1);
	const empty = vulkanPipelineCacheSize();
	const ticket = device.askRenderPipeline(descriptor);
	assert ticket > 0;
	for (let i = 0; i < 5000 && device.renderPipelineWaits(ticket); i++) { await sleepAsync(1); }
	assert !device.renderPipelineWaits(ticket);
	const compiled = vulkanPipelineCacheSize();
	assert compiled > empty;
	const _made = device.createRenderPipeline(descriptor);
	assert vulkanPipelineCacheSize() == compiled;
	assert validationErrorsAfterClose(device) == 0;
}

test "pipelines still compiling are given up when a shader module goes, and none is compiled after the device" {
	const device = openDevice();
	const doomed = flatShader(device);
	const kept = flatShader(device);
	let tickets: int32[] = [];
	for (let i = 0; i < 4; i++) { tickets.push(device.askRenderPipeline(flatDescriptor(i % 2 == 0 ? doomed : kept, 1))); }
	device.startAskedPipelines();
	doomed.destroy();
	for (const ticket of tickets) { assert !device.renderPipelineWaits(ticket); }
	const _made = device.createRenderPipeline(flatDescriptor(kept, 1));
	const _late = device.askRenderPipeline(flatDescriptor(kept, 4));
	device.startAskedPipelines();
	assert validationErrorsAfterClose(device) == 0;
	for (let i = 0; i < 20; i++) { await sleepAsync(1); }
}
