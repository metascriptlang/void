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
	console.log(`depthClampGlCheck: ${message}`);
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

function farShader(device: GPUDevice): GPUShaderModule {
	let descriptor: GPUShaderModuleDescriptor = {
		label: "far",
		vertexCode: VERTEX_GLSL,
		vertexEntryPoint: "",
		fragmentCode: FRAGMENT_GLSL,
		fragmentEntryPoint: "",
	};
	descriptor.attributes[0] = { location: 0, nativeName: "position", semanticIndex: 0 };
	return device.createShaderModule(descriptor);
}

function farPipeline(device: GPUDevice, module: GPUShaderModule, clamp: boolean): GPURenderPipeline {
	let descriptor: GPURenderPipelineDescriptor = { label: "far" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 12;
	descriptor.vertex.buffers[0].attributes[0] = { format: "float32x3", offset: 0, shaderLocation: 0 };
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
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
	const view = target.createView({ label: null });
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(view, { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, vertices, 0);
	pass.draw(12, 1, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	let pixels: Vec<uint8> = new Array(SIZE * SIZE * 4);
	if (glWindowReadback(nativeTexture(target), pixels[0], SIZE, SIZE) != 1) { stopOnGl("the glReadPixels readback failed"); }
	return pixels;
}

test "a GL core context advertises depth-clip-control" {
	const device = openDevice();
	assert device.features().has("depth-clip-control");
	device.destroy();
}

test "a primitive in front of the near plane or past the far plane draws with unclippedDepth and is clipped without it" {
	const device = openDevice();
	const module = farShader(device);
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
	const device = openDevice();
	const module = farShader(device);
	const vertices = quads(device);
	const clamped = farPipeline(device, module, true);
	const plain = farPipeline(device, module, false);
	assert pixel(drawFar(device, clamped, vertices, colourTarget(device, 1)), 16, 32) == GREEN;
	assert pixel(drawFar(device, plain, vertices, colourTarget(device, 1)), 16, 32) == BLUE;
	assert pixel(drawFar(device, clamped, vertices, colourTarget(device, 1)), 48, 32) == GREEN;
	device.destroy();
}
