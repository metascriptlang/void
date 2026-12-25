// A swapchain the display turns (preTransform, Android) shows the upright picture turned: one scene, its
// viewport, scissor, fragment position and derivatives, drawn into an upright texture and into the canvas
// under each turn, compared pixel by pixel. The window here is untransformed, so the turn is set by hand.
//   VULKAN_TURN_SAMPLES (1): the canvas's sample count.

import { env, exit } from "std/process";
import {
	vulkanAdapterName,
	vulkanAdapterSelect,
	vulkanDeviceCreate,
	vulkanError,
	vulkanInstanceCreate,
	vulkanLoaderOpen,
	vulkanShutdown,
	vulkanValidationErrors,
} from "../../src/webgpu/vulkan/vulkan.h";
import { vulkanHostView, vulkanHostWindowClose, vulkanHostWindowOpen } from "./vulkanSwapchainHost.h";
import { closeSurface, openSurface, surfaceAwait, surfacePresent, surfaceView } from "../../src/webgpu/vulkan/window";
import { turnCanvas } from "../../src/webgpu/vulkan/backend.ms";
import { getCurrentDepthTexture, getCurrentTexture, requestDevice } from "../../src/webgpu/device.ms";
import {
	GPUBuffer,
	GPUBufferUsage,
	GPUDevice,
	GPUMapMode,
	GPURenderPassDescriptor,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUTexture,
	GPUTextureFormat,
	GPUTextureUsage,
	GPUTextureView,
} from "../../src/webgpu/types.ms";
import { programModule, programSource, shaderModuleDescriptor } from "../../src/shader/descriptor";
import { glslIr, glslLinkedIr } from "../../src/shader/emit";
import { ShaderTarget } from "../../src/shader/layout";
import { Vec2f, Vec4f, builtin, dpdx, dpdy, vec4f } from "../../src/shader/std";

@passC("-I../../deps/vulkan-headers/include");
when (linux) {
	@passL("-ldl");
}

const WIDTH = 48;
const HEIGHT = 64;
const PITCH = 256;
const FORMAT: GPUTextureFormat = "bgra8unorm";
const DEPTH: GPUTextureFormat = "depth32float";
const SAMPLES = env.get("VULKAN_TURN_SAMPLES") == "4" ? 4 : 1;

export struct Corner { position: Vec2f; }
export struct Ramp { @builtin(position) clip: Vec4f; at: Vec2f; }
export struct Seen { @builtin(position) position: Vec4f; at: Vec2f; }

export function rampVs(input: Corner): Ramp {
	return { clip: vec4f(input.position.x, input.position.y, 0.5, 1.0), at: input.position };
}

export function seenFs(input: Seen): Vec4f {
	const slope = input.at.x * 3.0 + input.at.y * 7.0;
	return vec4f(input.position.x / 64.0, input.position.y / 64.0, 0.5 + dpdx(slope), 0.5 + dpdy(slope));
}

function rampPipeline(device: GPUDevice): GPURenderPipeline {
	const m = programModule(glslIr(rampVs), glslLinkedIr(seenFs, rampVs), []);
	if (!m.ok) { throw new Error(m.error); }
	const source = programSource(m.value, ShaderTarget.Spirv);
	if (!source.ok) { throw new Error(source.error); }
	const module = device.createShaderModule(shaderModuleDescriptor("ramp", source.value));
	let descriptor: GPURenderPipelineDescriptor = { label: "ramp" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 8;
	descriptor.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = FORMAT;
	descriptor.depthStencil.format = DEPTH;
	descriptor.depthStencil.depthWriteEnabled = true;
	descriptor.depthStencil.depthCompare = "less";
	descriptor.multisample.count = SAMPLES;
	return device.createRenderPipeline(descriptor);
}

function drawScene(device: GPUDevice, pipeline: GPURenderPipeline, corners: GPUBuffer, colour: GPUTextureView, resolve: GPUTextureView, depth: GPUTextureView): void {
	let descriptor: GPURenderPassDescriptor = { label: "ramp" };
	descriptor.colorAttachments[0].view = colour;
	descriptor.colorAttachments[0].resolveTarget = resolve;
	descriptor.colorAttachments[0].loadOp = "clear";
	descriptor.colorAttachments[0].storeOp = "store";
	descriptor.colorAttachments[0].clearValue = { r: 0.0, g: 0.0, b: 1.0, a: 1.0 };
	descriptor.depthStencilAttachment.view = depth;
	descriptor.depthStencilAttachment.depthLoadOp = "clear";
	descriptor.depthStencilAttachment.depthStoreOp = "discard";
	descriptor.depthStencilAttachment.depthClearValue = 1.0;
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(descriptor);
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, corners, 0);
	pass.setViewport(5.0, 3.0, 40.0, 30.0, 0.0, 1.0);
	pass.setScissorRect(7, 4, 30, 25);
	pass.draw(3, 1, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
}

function attachment(device: GPUDevice, width: int32, height: int32, format: GPUTextureFormat, samples: int32): GPUTexture {
	const read = samples == 1 && format == FORMAT ? GPUTextureUsage.COPY_SRC as int32 : 0;
	return device.createTexture({
		label: format,
		size: { width: width, height: height, depthOrArrayLayers: 1 },
		format: format,
		usage: (GPUTextureUsage.RENDER_ATTACHMENT as int32) | read,
		sampleCount: samples,
	});
}

function pixels(device: GPUDevice, texture: GPUTexture, width: int32, height: int32): Vec<uint8> {
	const copy = device.createBuffer({
		label: "pixels",
		size: (PITCH * height) as int64,
		usage: (GPUBufferUsage.MAP_READ as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	const encoder = device.createCommandEncoder();
	encoder.copyTextureToBuffer(
		{ texture: texture },
		{ buffer: copy, offset: 0, bytesPerRow: PITCH, rowsPerImage: height },
		{ width: width, height: height, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	copy.mapAsync(GPUMapMode.READ as int32, 0, 0);
	const bytes = copy.getMappedRange(0, 0);
	copy.unmap();
	copy.destroy();
	return bytes;
}

function screen(surface: uint64, width: int32, height: int32): GPUTexture {
	return getCurrentTexture({
		width: width,
		height: height,
		sampleCount: SAMPLES,
		renderView: vulkanHostView(surfaceView(surface)),
		resolveView: null,
		depthStencilView: null,
	});
}

// Where the upright picture's texel of swapchain texel (x, y) lies, Android's HAL_TRANSFORM_ROT_90 being clockwise.
function uprightAt(degrees: int32, x: int32, y: int32, width: int32, height: int32): int32 {
	if (degrees == 90) { return (height - 1 - x) * PITCH + y * 4; }
	if (degrees == 180) { return (height - 1 - y) * PITCH + (width - 1 - x) * 4; }
	if (degrees == 270) { return x * PITCH + (width - 1 - y) * 4; }
	return y * PITCH + x * 4;
}

function turnedPictureMatches(device: GPUDevice, surface: uint64, pipeline: GPURenderPipeline, corners: GPUBuffer, degrees: int32): boolean {
	const quarter = degrees == 90 || degrees == 270;
	const width = quarter ? HEIGHT : WIDTH;
	const height = quarter ? WIDTH : HEIGHT;
	const none: GPUTextureView = { id: 0 };
	const upright = attachment(device, width, height, FORMAT, 1);
	const colour = attachment(device, width, height, FORMAT, SAMPLES);
	const depth = attachment(device, width, height, DEPTH, SAMPLES);
	const view = upright.createView({ label: null });
	drawScene(device, pipeline, corners, SAMPLES == 1 ? view : colour.createView({ label: null }), SAMPLES == 1 ? none : view, depth.createView({ label: null }));
	const wanted = pixels(device, upright, width, height);

	const held = surfaceAwait(surface, WIDTH, HEIGHT) == 1 && surfaceView(surface) != 0;
	if (!held) {
		console.log(`FAIL vulkan turn ${degrees}: no swapchain image`);
		return false;
	}
	turnCanvas(degrees);
	const canvas = screen(surface, width, height).createView({ label: null });
	drawScene(device, pipeline, corners, canvas, none, getCurrentDepthTexture().createView({ label: null }));
	turnCanvas(0);
	const shown = pixels(device, screen(surface, WIDTH, HEIGHT), WIDTH, HEIGHT);
	surfacePresent(surface);

	let bad = 0;
	let drawn = 0;
	for (let y = 0; y < HEIGHT; y++) {
		for (let x = 0; x < WIDTH; x++) {
			const at = uprightAt(degrees, x, y, width, height);
			let same = true;
			for (let c = 0; c < 4; c++) {
				same = same && Math.abs((shown[y * PITCH + x * 4 + c] as int32) - (wanted[at + c] as int32)) <= 1;
			}
			if (wanted[at] != 255 || wanted[at + 1] != 0) { drawn++; }
			if (same) { continue; }
			if (bad == 0) {
				const s = y * PITCH + x * 4;
				console.log(`first difference at swapchain ${x},${y}: ${shown[s]},${shown[s + 1]},${shown[s + 2]},${shown[s + 3]} ` +
					`against upright ${wanted[at]},${wanted[at + 1]},${wanted[at + 2]},${wanted[at + 3]}`);
			}
			bad++;
		}
	}
	console.log(`${bad == 0 && drawn > 100 ? "ok" : "FAIL"} turn ${degrees} at ${SAMPLES}x: ${bad} of ${WIDTH * HEIGHT} texels differ, ${drawn} drawn`);
	return bad == 0 && drawn > 100;
}

function opened(name: string, code: int32): void {
	if (code == 0) { return; }
	console.log(`FAIL vulkan turn: ${name} returned ${code}: ${vulkanError() as string}`);
	exit(1);
}

opened("vulkanLoaderOpen", vulkanLoaderOpen());
opened("vulkanInstanceCreate", vulkanInstanceCreate());
let surface: uint64 = 0;
opened("vulkanHostWindowOpen", vulkanHostWindowOpen(0, WIDTH, HEIGHT, surface));
opened("vulkanAdapterSelect", vulkanAdapterSelect(2, surface));
opened("vulkanDeviceCreate", vulkanDeviceCreate());
console.log(`adapter ${vulkanAdapterName() as string}`);
openSurface(surface);
const device = requestDevice({ device: null, context: null, colorFormat: FORMAT, depthFormat: DEPTH, sampleCount: SAMPLES });
const pipeline = rampPipeline(device);
const corners = device.createBuffer({ label: "corners", size: 24, usage: (GPUBufferUsage.VERTEX as int32) | (GPUBufferUsage.COPY_DST as int32) });
const triangle: Vec<float32> = [-1.0, -1.0, 1.0, -1.0, -1.0, 1.0];
device.queue.writeBuffer(corners, 0, triangle);
let passed = true;
for (const degrees of [0, 90, 180, 270]) {
	if (!turnedPictureMatches(device, surface, pipeline, corners, degrees)) { passed = false; }
}
closeSurface(surface);
device.destroy();
vulkanShutdown();
vulkanHostWindowClose();
const errors = vulkanValidationErrors();
console.log(`${passed && errors == 0 ? "PASS" : "FAIL"} vulkan turn: ${errors} validation errors`);
exit(passed && errors == 0 ? 0 : 1);
