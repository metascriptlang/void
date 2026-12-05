import {
	GPUBuffer,
	GPUDevice,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
	GPUTexture,
} from "../webgpu/types.ms";
import { requestDevice } from "../webgpu/device.ms";
import { nativeTexture } from "../webgpu/gl/backend.ms";
import { BLUE, GREEN, SIZE, clearingPass, colourTarget, pixel, vertexBuffer } from "./webgpuFixtures.ms";
import { glWindowError, glWindowOpen, glWindowReadback } from "./glWindow.h";

@passL("-lopengl32");
@passL("-lgdi32");
@passL("-luser32");

const VERTEX_GLSL = "#version 430\nlayout(location = 0) in vec3 position;\nvoid main() { gl_Position = vec4(position, 1.0); }\n";
const FRAGMENT_GLSL = "#version 430\nlayout(location = 0) out vec4 frag_color;\nvoid main() { frag_color = vec4(0.0, 1.0, 0.0, 1.0); }\n";

function stopOnGl(message: string): void {
	console.log(`wireframeGlCheck: ${message}`);
	unreachable;
}

function openDevice(): GPUDevice {
	if (glWindowOpen() != 1) {
		const error: string = glWindowError() as string;
		stopOnGl(error);
	}
	return requestDevice({
		device: null,
		context: null,
		colorFormat: "rgba8unorm",
		depthFormat: "depth32float",
		sampleCount: 1,
	});
}

function triangleShader(device: GPUDevice): GPUShaderModule {
	let descriptor: GPUShaderModuleDescriptor = {
		label: "triangle",
		vertexCode: VERTEX_GLSL,
		vertexEntryPoint: "",
		fragmentCode: FRAGMENT_GLSL,
		fragmentEntryPoint: "",
	};
	descriptor.attributes[0] = { location: 0, nativeName: "position", semanticIndex: 0 };
	return device.createShaderModule(descriptor);
}

function trianglePipeline(device: GPUDevice, module: GPUShaderModule, line: boolean): GPURenderPipeline {
	let descriptor: GPURenderPipelineDescriptor = { label: "triangle" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 12;
	descriptor.vertex.buffers[0].attributes[0] = { format: "float32x3", offset: 0, shaderLocation: 0 };
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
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
	const view = target.createView({ label: null });
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(view, { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, vertices, 0);
	pass.draw(3, 1, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	let pixels: Vec<uint8> = new Array(SIZE * SIZE * 4);
	if (glWindowReadback(nativeTexture(target), pixels[0], SIZE, SIZE) != 1) { stopOnGl("the glReadPixels readback failed"); }
	return pixels;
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
	const device = openDevice();
	assert device.features().has("polygon-mode-line");
	device.destroy();
}

test "a line-mode triangle leaves its centre at the clear colour and a filled one covers it" {
	const device = openDevice();
	const module = triangleShader(device);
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
	const device = openDevice();
	const module = triangleShader(device);
	const vertices = triangle(device);
	const line = trianglePipeline(device, module, true);
	const fill = trianglePipeline(device, module, false);
	assert pixel(drawTriangle(device, line, vertices, colourTarget(device, 1)), 32, 32) == BLUE;
	assert pixel(drawTriangle(device, fill, vertices, colourTarget(device, 1)), 32, 32) == GREEN;
	assert pixel(drawTriangle(device, line, vertices, colourTarget(device, 1)), 32, 32) == BLUE;
	device.destroy();
}
