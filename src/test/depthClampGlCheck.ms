import {
	GPUBuffer,
	GPUDevice,
	GPURenderPipeline,
	GPUShaderModule,
	GPUTexture,
} from "../webgpu/types.ms";
import "../webgpu/device.ms";
import { BLUE, GREEN, colourTarget, pixel, vertexBuffer } from "./webgpuFixtures.ms";
import { drawGreen, greenDescriptor, greenShader, openGlDevice } from "./glTestDevice";


function farPipeline(device: GPUDevice, module: GPUShaderModule, clamp: boolean): GPURenderPipeline {
	let descriptor = greenDescriptor(module, "far");
	descriptor.primitive.unclippedDepth = clamp;
	return device.createRenderPipeline(descriptor);
}

// The left half of the target at clip z = -2, in front of the near plane, the right half at
// z = 2, past the far plane.
function quads(device: GPUDevice): GPUBuffer {
	const vertices = vertexBuffer(device, 144);
	const data: Vec<float32> = [
		-1, -1, -2, 0, -1, -2, 0, 1, -2, -1, -1, -2, 0, 1, -2, -1, 1, -2,
		0, -1, 2, 1, -1, 2, 1, 1, 2, 0, -1, 2, 1, 1, 2, 0, 1, 2,
	];
	device.queue.writeBuffer(vertices, 0, data);
	return vertices;
}

function drawFar(device: GPUDevice, pipeline: GPURenderPipeline, vertices: GPUBuffer, target: GPUTexture): Vec<uint8> {
	return drawGreen("depthClampGlCheck", device, pipeline, vertices, 12, target);
}

test "a GL core context advertises depth-clip-control" {
	const device = openGlDevice("depthClampGlCheck");
	assert device.features().has("depth-clip-control");
	device.destroy();
}

test "a primitive in front of the near plane or past the far plane draws with unclippedDepth and is clipped without it" {
	const device = openGlDevice("depthClampGlCheck");
	const module = greenShader(device, "far");
	const vertices = quads(device);
	const clamped = drawFar(device, farPipeline(device, module, true), vertices, colourTarget(device, 1));
	assert pixel(clamped, 16, 32) == GREEN;
	assert pixel(clamped, 48, 32) == GREEN;
	const clipped = drawFar(device, farPipeline(device, module, false), vertices, colourTarget(device, 1));
	assert pixel(clipped, 16, 32) == BLUE;
	assert pixel(clipped, 48, 32) == BLUE;
	device.destroy();
}

test "a clamped pipeline followed by an unclamped one leaves no clamp behind" {
	const device = openGlDevice("depthClampGlCheck");
	const module = greenShader(device, "far");
	const vertices = quads(device);
	const clamped = farPipeline(device, module, true);
	const plain = farPipeline(device, module, false);
	assert pixel(drawFar(device, clamped, vertices, colourTarget(device, 1)), 16, 32) == GREEN;
	assert pixel(drawFar(device, plain, vertices, colourTarget(device, 1)), 16, 32) == BLUE;
	assert pixel(drawFar(device, clamped, vertices, colourTarget(device, 1)), 48, 32) == GREEN;
	device.destroy();
}
