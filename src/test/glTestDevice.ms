// The hidden window's GL core context for the checks that need one, under the name of the check
// that asks.

import {
	GPUBuffer, GPUDevice, GPURenderPipeline, GPURenderPipelineDescriptor, GPUShaderModule,
	GPUShaderModuleDescriptor, GPUTexture,
} from "../webgpu/types.ms";
import { requestDevice } from "../webgpu/device.ms";
import { nativeTexture } from "../webgpu/gl/backend.ms";
import { SIZE, clearingPass } from "./webgpuFixtures.ms";
import { glWindowError, glWindowOpen, glWindowReadback } from "./glWindow.h";

@passL("-lopengl32");
@passL("-lgdi32");
@passL("-luser32");

const VERTEX_GLSL = "#version 430\nlayout(location = 0) in vec3 position;\nvoid main() { gl_Position = vec4(position, 1.0); }\n";
const FRAGMENT_GLSL = "#version 430\nlayout(location = 0) out vec4 frag_color;\nvoid main() { frag_color = vec4(0.0, 1.0, 0.0, 1.0); }\n";

function stopOnGl(check: string, message: string): void {
	console.log(`${check}: ${message}`);
	unreachable;
}

export function openGlDevice(check: string): GPUDevice {
	if (glWindowOpen() != 1) {
		const error: string = glWindowError() as string;
		stopOnGl(check, error);
	}
	return requestDevice({
		device: null,
		context: null,
		colorFormat: "rgba8unorm",
		depthFormat: "depth32float",
		sampleCount: 1,
	});
}

export function readGlPixels(check: string, texture: GPUTexture): Vec<uint8> {
	let pixels: Vec<uint8> = new Array(SIZE * SIZE * 4);
	if (glWindowReadback(nativeTexture(texture), pixels[0], SIZE, SIZE) != 1) {
		stopOnGl(check, "the glReadPixels readback failed");
	}
	return pixels;
}

export function greenShader(device: GPUDevice, label: string): GPUShaderModule {
	let descriptor: GPUShaderModuleDescriptor = {
		label: label,
		vertexCode: VERTEX_GLSL,
		vertexEntryPoint: "",
		fragmentCode: FRAGMENT_GLSL,
		fragmentEntryPoint: "",
	};
	descriptor.attributes[0] = { location: 0, nativeName: "position", semanticIndex: 0 };
	return device.createShaderModule(descriptor);
}

export function greenDescriptor(
	module: GPUShaderModule, label: string,
): GPURenderPipelineDescriptor {
	let descriptor: GPURenderPipelineDescriptor = { label: label };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 12;
	descriptor.vertex.buffers[0].attributes[0] = {
		format: "float32x3", offset: 0, shaderLocation: 0,
	};
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
	return descriptor;
}

export function drawGreen(
	check: string, device: GPUDevice, pipeline: GPURenderPipeline, vertices: GPUBuffer,
	count: int32, target: GPUTexture,
): Vec<uint8> {
	const view = target.createView({ label: null });
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(view, { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, vertices, 0);
	pass.draw(count, 1, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	return readGlPixels(check, target);
}
