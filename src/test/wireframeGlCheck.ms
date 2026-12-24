import {
	GPUBuffer,
	GPUDevice,
	GPURenderPipeline,
	GPUShaderModule,
	GPUTexture,
} from "../webgpu/types.ms";
import "../webgpu/device.ms";
import { BLUE, GREEN, SIZE, colourTarget, pixel, vertexBuffer } from "./webgpuFixtures.ms";
import { drawGreen, greenDescriptor, greenShader, openGlDevice } from "./glTestDevice";


function trianglePipeline(device: GPUDevice, module: GPUShaderModule, line: boolean): GPURenderPipeline {
	let descriptor = greenDescriptor(module, "triangle");
	descriptor.primitive.polygonMode = line ? "line" : "fill";
	return device.createRenderPipeline(descriptor);
}

function triangle(device: GPUDevice): GPUBuffer {
	const vertices = vertexBuffer(device, 36);
	const data: Vec<float32> = [-0.75, -0.75, 0, 0.75, -0.75, 0, 0, 0.75, 0];
	device.queue.writeBuffer(vertices, 0, data);
	return vertices;
}

function drawTriangle(device: GPUDevice, pipeline: GPURenderPipeline, vertices: GPUBuffer, target: GPUTexture): Vec<uint8> {
	return drawGreen("wireframeGlCheck", device, pipeline, vertices, 3, target);
}

function greenCount(pixels: Vec<uint8>): int32 {
	let count = 0;
	for (let y = 0; y < SIZE; y++) {
		for (let x = 0; x < SIZE; x++) {
			if (pixel(pixels, x, y) == GREEN) { count++; }
		}
	}
	return count;
}

test "a GL core context advertises polygon-mode-line" {
	const device = openGlDevice("wireframeGlCheck");
	assert device.features().has("polygon-mode-line");
	device.destroy();
}

test "a line-mode triangle leaves its centre at the clear colour and a filled one covers it" {
	const device = openGlDevice("wireframeGlCheck");
	const module = greenShader(device, "triangle");
	const vertices = triangle(device);
	const outlined = drawTriangle(device, trianglePipeline(device, module, true), vertices, colourTarget(device, 1));
	assert pixel(outlined, 32, 32) == BLUE;
	assert greenCount(outlined) > 0;
	const filled = drawTriangle(device, trianglePipeline(device, module, false), vertices, colourTarget(device, 1));
	assert pixel(filled, 32, 32) == GREEN;
	assert greenCount(filled) > greenCount(outlined);
	device.destroy();
}

test "a line pipeline followed by a fill one and a line one leaves no polygon mode behind" {
	const device = openGlDevice("wireframeGlCheck");
	const module = greenShader(device, "triangle");
	const vertices = triangle(device);
	const line = trianglePipeline(device, module, true);
	const fill = trianglePipeline(device, module, false);
	assert pixel(drawTriangle(device, line, vertices, colourTarget(device, 1)), 32, 32) == BLUE;
	assert pixel(drawTriangle(device, fill, vertices, colourTarget(device, 1)), 32, 32) == GREEN;
	assert pixel(drawTriangle(device, line, vertices, colourTarget(device, 1)), 32, 32) == BLUE;
	device.destroy();
}
