import { glslIr, glslLinkedIr } from "../shader/emit";
import { cpuShaderModule } from "../shader/program/cpuModule";
import { Vec4f, builtin, select, vec4f } from "../shader/std";
import {
	GPUDevice,
	GPURenderPipelineDescriptor,
	GPUShaderModuleDescriptor,
	GPUTexture,
	GPUTextureFormat,
	GPUTextureUsage,
} from "../webgpu/types.ms";
import "../webgpu/device.ms";
import { openTestDevice } from "./testDevice";
import {
	SIZE,
	clearingPass,
	colourTarget,
	readBack,
	readbackBuffer,
	vertexBuffer,
} from "./webgpuFixtures";

struct SolidAttributes {
	place: Vec4f;
	tone: Vec4f;
}

struct SolidVaryings {
	vTone: Vec4f;
	@builtin(position) clip: Vec4f;
}

struct SolidInput {
	vTone: Vec4f;
	@builtin(position) pixel: Vec4f;
	@builtin(frontFacing) front: boolean;
}

function solidVs(input: SolidAttributes): SolidVaryings {
	return { vTone: input.tone, clip: input.place };
}

function solidFs(input: SolidInput): Vec4f {
	return vec4f(input.vTone.xyz, 1.0);
}

function placeFs(input: SolidInput): Vec4f {
	return vec4f(input.pixel.x / 64.0, input.pixel.z, select(0.0, 1.0, input.front), 1.0);
}

when (voidCpu) {
	const RED: float32[] = [1.0, 0.0, 0.0, 1.0];
	const GREEN: float32[] = [0.0, 1.0, 0.0, 1.0];
	const PITCH = 256;

	function solid(): GPUShaderModuleDescriptor {
		return cpuShaderModule("solid", glslIr(solidVs), glslLinkedIr(solidFs, solidVs), []);
	}

	function placed(): GPUShaderModuleDescriptor {
		return cpuShaderModule("placed", glslIr(solidVs), glslLinkedIr(placeFs, solidVs), []);
	}

	function described(device: GPUDevice, module: GPUShaderModuleDescriptor, depth: GPUTextureFormat): GPURenderPipelineDescriptor {
		let d: GPURenderPipelineDescriptor = { label: "solid" };
		d.vertex.module = device.createShaderModule(module);
		d.vertex.buffers[0].arrayStride = 32;
		d.vertex.buffers[0].attributes[0] = { format: "float32x4", offset: 0, shaderLocation: 0 };
		d.vertex.buffers[0].attributes[1] = { format: "float32x4", offset: 16, shaderLocation: 1 };
		d.fragment.module = d.vertex.module;
		d.fragment.targets[0].format = "rgba8unorm";
		d.multisample.count = 1;
		d.depthStencil.format = depth;
		d.depthStencil.depthCompare = "less";
		d.depthStencil.depthWriteEnabled = true;
		return d;
	}

	// The pixels of triangles given as clip place and tone, over black, against one depth texture.
	function drawn(device: GPUDevice, d: GPURenderPipelineDescriptor, triangles: float32[], cleared: float32 = 1.0): Vec<uint8> {
		const target: GPUTexture = colourTarget(device, 1);
		const depth = device.createTexture({
			label: "depth",
			size: { width: SIZE, height: SIZE, depthOrArrayLayers: 1 },
			format: d.depthStencil.format ?? "depth32float",
			usage: GPUTextureUsage.RENDER_ATTACHMENT as int32,
			sampleCount: 1,
		});
		const vertices = vertexBuffer(device, (triangles.length * 4) as int64);
		device.queue.writeBuffer(vertices, 0, triangles);
		let described = clearingPass(target.createView({ label: null }), { id: 0 });
		described.colorAttachments[0].clearValue = { r: 0.0, g: 0.0, b: 0.0, a: 1.0 };
		described.depthStencilAttachment = {
			view: depth.createView({ label: null }),
			depthClearValue: cleared,
			depthLoadOp: "clear",
			depthStoreOp: "discard",
		};
		if (d.depthStencil.format == "depth24plus-stencil8") {
			described.depthStencilAttachment.stencilLoadOp = "clear";
			described.depthStencilAttachment.stencilStoreOp = "discard";
		}
		const encoder = device.createCommandEncoder();
		const pass = encoder.beginRenderPass(described);
		pass.setPipeline(device.createRenderPipeline(d));
		pass.setVertexBuffer(0, vertices, 0);
		pass.draw(triangles.length / 8, 1, 0, 0);
		pass.end();
		const bytes = readbackBuffer(device, (PITCH * SIZE) as int64);
		encoder.copyTextureToBuffer(
			{ texture: target, mipLevel: 0 },
			{ buffer: bytes, offset: 0, bytesPerRow: PITCH, rowsPerImage: SIZE },
			{ width: SIZE, height: SIZE, depthOrArrayLayers: 1 },
		);
		device.queue.submit(encoder.finish());
		return readBack(bytes);
	}

	function add(to: float32[], place: float32[], tone: float32[]): float32[] {
		return to.concat(place).concat(tone);
	}

	// A triangle over the whole view whose depth goes from `left` at its left edge to `right`.
	function cover(left: float32, right: float32, tone: float32[]): float32[] {
		const far: float32 = left + (right - left) * 2.0;
		return add(add(add([], [-1.0, -1.0, left, 1.0], tone), [3.0, -1.0, far, 1.0], tone),
			[-1.0, 3.0, left, 1.0], tone);
	}

	function at(bytes: Vec<uint8>, x: int32, y: int32, channel: int32): int32 {
		return bytes[y * PITCH + x * 4 + channel] as int32;
	}

	test "the nearer of two triangles shows, whichever is drawn first" {
		const device = openTestDevice();
		for (const format of ["depth32float", "depth16unorm", "depth24plus-stencil8"] as GPUTextureFormat[]) {
			const d = described(device, solid(), format);
			const near = cover(0.2, 0.2, RED);
			const far = cover(0.8, 0.8, GREEN);
			for (const both of [near.concat(far), far.concat(near)]) {
				const bytes = drawn(device, d, both);
				assert at(bytes, 40, 20, 0) == 255 && at(bytes, 40, 20, 1) == 0;
			}
		}
	}

	test "a cleared depth is the one a triangle at that depth is held to" {
		const device = openTestDevice();
		for (const format of ["depth32float", "depth16unorm", "depth24plus-stencil8"] as GPUTextureFormat[]) {
			let d = described(device, solid(), format);
			d.depthStencil.depthCompare = "equal";
			assert at(drawn(device, d, cover(0.3, 0.3, RED), 0.3), 40, 20, 0) == 255;
			assert at(drawn(device, d, cover(0.3, 0.3, RED), 0.4), 40, 20, 0) == 0;
		}
	}

	test "two triangles that cross meet at the pixel where their depths do" {
		const device = openTestDevice();
		const bytes = drawn(device, described(device, solid(), "depth32float"),
			cover(0.5, 0.5, RED).concat(cover(0.0, 0.98, GREEN)));
		assert at(bytes, 30, 32, 1) == 255;
		assert at(bytes, 34, 32, 0) == 255;
	}

	// A floor under the eye that starts behind it: w runs from -1 to 3 and the tone with it.
	test "a floor that starts behind the eye is cut at the near plane and keeps its perspective" {
		const device = openTestDevice();
		const corner = (x: float32, w: float32): float32[] => [x, -1.0, w - 0.5, w];
		const tone = (t: float32): float32[] => [t, 0.0, 0.0, 1.0];
		let floor: float32[] = [];
		floor = add(add(add(floor, corner(-8.0, -1.0), tone(0.0)), corner(8.0, -1.0), tone(0.0)), corner(8.0, 3.0), tone(1.0));
		floor = add(add(add(floor, corner(-8.0, -1.0), tone(0.0)), corner(8.0, 3.0), tone(1.0)), corner(-8.0, 3.0), tone(1.0));
		const bytes = drawn(device, described(device, solid(), "depth32float"), floor);
		for (let y = 44; y < SIZE; y++) {
			const w: float32 = -1.0 / (1.0 - ((y as float32) + 0.5) / 32.0);
			const expected = Math.round((w + 1.0) / 4.0 * 255.0) as int32;
			for (const x of [1, 31, 62]) { assert Math.abs(at(bytes, x, y, 0) - expected) <= 1; }
		}
		assert at(bytes, 32, 40, 0) == 0;
	}

	test "a triangle turned away is left out, and the fragment knows its side and place" {
		const device = openTestDevice();
		let d = described(device, placed(), "depth32float");
		const front = cover(0.25, 0.25, RED);
		const back = front.slice(0, 8).concat(front.slice(16, 24)).concat(front.slice(8, 16));
		assert at(drawn(device, d, back), 10, 10, 2) == 0;
		const seen = drawn(device, d, front);
		assert at(seen, 10, 10, 2) == 255;
		assert at(seen, 32, 10, 0) == Math.round(32.5 / 64.0 * 255.0) && at(seen, 32, 10, 1) == 64;
		d.primitive.cullMode = "back";
		assert at(drawn(device, d, back), 10, 10, 0) == 0;
		assert at(drawn(device, d, front), 32, 10, 1) == 64;
		d.primitive.cullMode = "front";
		assert at(drawn(device, d, front), 32, 10, 1) == 0;
	}
}
