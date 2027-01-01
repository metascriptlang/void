import { glslIr, glslLinkedIr } from "../shader/emit";
import { cpuShaderModule } from "../shader/program/cpuModule";
import {
	Sampler,
	SamplerComparison,
	Texture2d,
	Texture2dArray,
	TextureCube,
	TextureDepth2d,
	Vec2f,
	Vec4f,
	binding,
	builtin,
	dpdx,
	dpdy,
	location,
	max,
	min,
	normalize,
	textureLoad,
	textureSample,
	textureSampleBias,
	textureSampleCompareLevel,
	textureSampleLevel,
	vec2f,
	vec2i,
	vec3f,
	vec4f,
} from "../shader/std";
import {
	GPUBindGroupDescriptor,
	GPUCommandEncoder,
	GPUDevice,
	GPURenderPipelineDescriptor,
	GPUSamplerDescriptor,
	GPUShaderModuleDescriptor,
	GPUTexture,
	GPUTextureFormat,
	GPUTextureUsage,
	GPUTextureView,
	GPUTextureViewDimension,
} from "../webgpu/types.ms";
import "../webgpu/device.ms";
import { openTestDevice } from "./testDevice";
import { SIZE, clearingPass, readBack, readbackBuffer, vertexBuffer } from "./webgpuFixtures";

struct ScreenInput {
	place: Vec2f;
}

struct ScreenPlace {
	uv: Vec2f;
	@builtin(position) clip: Vec4f;
}

function screenVs(input: ScreenInput): ScreenPlace {
	return { uv: input.place, clip: vec4f(input.place, 0.0, 1.0) };
}

struct Flat {
	@binding(0) image: Texture2d;
	@binding(0) smp: Sampler;
}

struct Layered {
	@binding(0) image: Texture2dArray;
}

struct Cube {
	@binding(0) image: TextureCube;
	@binding(0) smp: Sampler;
}

struct Shadow {
	@binding(0) image: TextureDepth2d;
	@binding(0) smp: SamplerComparison;
}

struct TwoColours {
	@location(0) first: Vec4f;
	@location(1) second: Vec4f;
}

// Four texels of an 8x8 texture to a pixel, so level 2 is read.
function minifiedFs(input: ScreenPlace, b: Flat): Vec4f {
	return textureSample(b.image, b.smp, input.clip.xy * 0.5);
}

function biasedFs(input: ScreenPlace, b: Flat): Vec4f {
	return textureSampleBias(b.image, b.smp, input.clip.xy * 0.5, -1.0);
}

function betweenFs(input: ScreenPlace, b: Flat): Vec4f {
	return textureSampleLevel(b.image, b.smp, vec2f(0.5), 0.5);
}

function layerFs(input: ScreenPlace, b: Layered): Vec4f {
	return textureLoad(b.image, vec2i(1, 0), 2, 1);
}

// Eight directions across the screen: the six faces' middles, then the edge of +x and +y.
function cubeFs(input: ScreenPlace, b: Cube): Vec4f {
	const at = input.clip.x / 8.0;
	let d = vec3f(1.0, 1.0, 0.0);
	if (at < 1.0) {
		d = vec3f(1.0, 0.1, 0.1);
	} else if (at < 2.0) {
		d = vec3f(-1.0, 0.1, 0.1);
	} else if (at < 3.0) {
		d = vec3f(0.1, 1.0, 0.1);
	} else if (at < 4.0) {
		d = vec3f(0.1, -1.0, 0.1);
	} else if (at < 5.0) {
		d = vec3f(0.1, 0.1, 1.0);
	} else if (at < 6.0) {
		d = vec3f(0.1, 0.1, -1.0);
	}
	return textureSampleLevel(b.image, b.smp, normalize(d), 0.0);
}

function compareFs(input: ScreenPlace, b: Shadow): Vec4f {
	const lit = textureSampleCompareLevel(b.image, b.smp, vec2f(0.5), input.clip.x / 64.0);
	return vec4f(lit, 0.0, 0.0, 1.0);
}

function brightFs(input: ScreenPlace): TwoColours {
	return { first: vec4f(3.0, -0.5, 0.25, 0.5), second: vec4f(0.0, 1.0, 0.5, 1.0) };
}

// The square of the pixel's place has a slope that no varying states.
function slopeFs(input: ScreenPlace): Vec4f {
	const x = input.clip.x * input.clip.x;
	const y = input.clip.y * 3.0;
	return vec4f(dpdx(x) / 255.0, dpdy(y) / 255.0, dpdy(x), 1.0);
}

// No number, as the clusters' depth slices meet it where a light ends before the first slice.
function noNumberFs(input: ScreenPlace): Vec4f {
	const nothing = input.clip.x - input.clip.x;
	const none = nothing / nothing;
	return vec4f(min(max(0.0, none), 0.5), max(none, nothing + 1.0), min(nothing + 1.0, none), 1.0);
}

when (voidCpu) {
	const PITCH = 512;
	const COLOURED: int32 =
		(GPUTextureUsage.RENDER_ATTACHMENT as int32) |
		(GPUTextureUsage.TEXTURE_BINDING as int32) |
		(GPUTextureUsage.COPY_SRC as int32);
	const FULL: float32[] = [-1.0, -1.0, 3.0, -1.0, -1.0, 3.0];

	function texture(
		device: GPUDevice,
		side: int32,
		format: GPUTextureFormat,
		levels: int32,
		layers: int32,
	): GPUTexture {
		return device.createTexture({
			label: "texels",
			size: { width: side, height: side, depthOrArrayLayers: layers },
			format,
			mipLevelCount: levels,
			sampleCount: 1,
			usage: COLOURED,
		});
	}

	function viewOf(
		from: GPUTexture,
		dimension: GPUTextureViewDimension,
		level: int32,
		levels: int32,
		layer: int32,
		layers: int32,
	): GPUTextureView {
		return from.createView({
			label: null,
			dimension,
			baseMipLevel: level,
			mipLevelCount: levels,
			baseArrayLayer: layer,
			arrayLayerCount: layers,
		});
	}

	function clear(device: GPUDevice, view: GPUTextureView, r: float64, g: float64, b: float64): void {
		let pass = clearingPass(view, { id: 0 });
		pass.colorAttachments[0].clearValue = { r, g, b, a: 1.0 };
		const encoder = device.createCommandEncoder();
		encoder.beginRenderPass(pass).end();
		device.queue.submit(encoder.finish());
	}

	function described(
		device: GPUDevice,
		module: GPUShaderModuleDescriptor,
		format: GPUTextureFormat,
	): GPURenderPipelineDescriptor {
		let d: GPURenderPipelineDescriptor = { label: "screen" };
		d.vertex.module = device.createShaderModule(module);
		d.vertex.buffers[0].arrayStride = 8;
		d.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
		d.fragment.module = d.vertex.module;
		d.fragment.targets[0].format = format;
		d.multisample.count = 1;
		return d;
	}

	// The first row of a screen drawn with what the shader reads at binding 0.
	function drawn(
		device: GPUDevice,
		module: GPUShaderModuleDescriptor,
		view: GPUTextureView,
		sampler: GPUSamplerDescriptor | null,
	): Vec<uint8> {
		const target = texture(device, SIZE, "rgba8unorm", 1, 1);
		const pipeline = device.createRenderPipeline(described(device, module, "rgba8unorm"));
		const vertices = vertexBuffer(device, 24);
		device.queue.writeBuffer(vertices, 0, FULL);
		const encoder = device.createCommandEncoder();
		const pass = encoder.beginRenderPass(
			clearingPass(target.createView({ label: null }), { id: 0 }),
		);
		pass.setPipeline(pipeline);
		pass.setVertexBuffer(0, vertices, 0);
		if (view.id != 0) {
			let group: GPUBindGroupDescriptor = {
				label: "read",
				layout: pipeline.getBindGroupLayout(1),
			};
			group.entries[0] = { binding: 0, textureView: view };
			if (sampler != null) {
				group.entries[1] = { binding: 32, sampler: device.createSampler(sampler) };
			}
			const none: Vec<uint32> = [];
			pass.setBindGroup(1, device.createBindGroup(group), none);
		}
		pass.draw(3, 1, 0, 0);
		pass.end();
		return submitted(device, encoder, target);
	}

	function submitted(
		device: GPUDevice,
		encoder: GPUCommandEncoder,
		from: GPUTexture,
	): Vec<uint8> {
		const bytes = readbackBuffer(device, (PITCH * SIZE) as int64);
		encoder.copyTextureToBuffer(
			{ texture: from, mipLevel: 0 },
			{ buffer: bytes, offset: 0, bytesPerRow: PITCH, rowsPerImage: SIZE },
			{ width: SIZE, height: SIZE, depthOrArrayLayers: 1 },
		);
		device.queue.submit(encoder.finish());
		return readBack(bytes);
	}

	function is(bytes: Vec<uint8>, x: int32, texel: int32[]): boolean {
		for (let c = 0; c < texel.length; c++) {
			if (Math.abs((bytes[x * 4 + c] as int32) - texel[c]) > 1) {
				console.log(`pixel ${x} is ${bytes[x * 4]} ${bytes[x * 4 + 1]} ${bytes[x * 4 + 2]}`);
				return false;
			}
		}
		return true;
	}

	const LINEAR: GPUSamplerDescriptor = {
		label: "linear",
		magFilter: "linear",
		minFilter: "linear",
		mipmapFilter: "linear",
		addressModeU: "repeat",
		addressModeV: "repeat",
		lodMinClamp: 0.0,
		lodMaxClamp: 32.0,
	};

	function levels(device: GPUDevice): GPUTextureView {
		const image = texture(device, 8, "rgba8unorm", 4, 1);
		clear(device, viewOf(image, "2d", 0, 1, 0, 1), 1.0, 0.0, 0.0);
		clear(device, viewOf(image, "2d", 1, 1, 0, 1), 0.0, 1.0, 0.0);
		clear(device, viewOf(image, "2d", 2, 1, 0, 1), 0.0, 0.0, 1.0);
		clear(device, viewOf(image, "2d", 3, 1, 0, 1), 1.0, 1.0, 1.0);
		return viewOf(image, "2d", 0, 4, 0, 1);
	}

	test "a texture is read at the level its slopes ask for, moved by a bias, or between two" {
		const device = openTestDevice();
		const view = levels(device);
		const minified: GPUShaderModuleDescriptor = cpuShaderModule("m", glslIr(screenVs), glslLinkedIr(minifiedFs, screenVs), []);
		assert is(drawn(device, minified, view, LINEAR), 20, [0, 0, 255]);
		const biased: GPUShaderModuleDescriptor = cpuShaderModule("b", glslIr(screenVs), glslLinkedIr(biasedFs, screenVs), []);
		assert is(drawn(device, biased, view, LINEAR), 21, [0, 255, 0]);
		assert is(drawn(device, minified, view, { ...LINEAR, lodMaxClamp: 0.0 }), 20, [255, 0, 0]);
		const between: GPUShaderModuleDescriptor = cpuShaderModule("t", glslIr(screenVs), glslLinkedIr(betweenFs, screenVs), []);
		assert is(drawn(device, between, view, LINEAR), 20, [128, 128, 0]);
		assert is(drawn(device, between, view, { ...LINEAR, mipmapFilter: "nearest" }), 20, [0, 255, 0]);
	}

	test "a layer's own level is loaded" {
		const device = openTestDevice();
		const image = texture(device, 4, "rgba8unorm", 2, 3);
		clear(device, viewOf(image, "2d", 1, 1, 2, 1), 0.0, 1.0, 1.0);
		clear(device, viewOf(image, "2d", 1, 1, 1, 1), 1.0, 0.0, 0.0);
		const module: GPUShaderModuleDescriptor = cpuShaderModule("l", glslIr(screenVs), glslLinkedIr(layerFs, screenVs), []);
		assert is(drawn(device, module, viewOf(image, "2d-array", 0, 2, 0, 3), null), 3, [0, 255, 255]);
	}

	test "a direction reads the cube's face it points into, and both faces at their edge" {
		const device = openTestDevice();
		const image = texture(device, 4, "rgba8unorm", 1, 6);
		const faces: float64[][] = [
			[1.0, 0.0, 0.0], [0.0, 1.0, 1.0], [0.0, 1.0, 0.0],
			[1.0, 0.0, 1.0], [0.0, 0.0, 1.0], [1.0, 1.0, 0.0],
		];
		for (let f = 0; f < 6; f++) {
			clear(device, viewOf(image, "2d", 0, 1, f as int32, 1), faces[f][0], faces[f][1], faces[f][2]);
		}
		const module: GPUShaderModuleDescriptor = cpuShaderModule("c", glslIr(screenVs), glslLinkedIr(cubeFs, screenVs), []);
		const row = drawn(device, module, viewOf(image, "cube", 0, 1, 0, 6), LINEAR);
		for (let f = 0; f < 6; f++) {
			const texel = faces[f].map((v): int32 => (v * 255.0) as int32);
			assert is(row, (f * 8 + 4) as int32, texel);
		}
		assert is(row, 60, [128, 128, 0]);
	}

	test "a comparison passes the depths nearer than the one held" {
		const device = openTestDevice();
		const depth = texture(device, 4, "depth32float", 1, 1);
		const view = depth.createView({ label: null });
		const encoder = device.createCommandEncoder();
		encoder.beginRenderPass({
			label: "depth",
			depthStencilAttachment: {
				view, depthClearValue: 0.5, depthLoadOp: "clear", depthStoreOp: "store",
			},
		}).end();
		device.queue.submit(encoder.finish());
		const module: GPUShaderModuleDescriptor = cpuShaderModule("s", glslIr(screenVs), glslLinkedIr(compareFs, screenVs), []);
		const row = drawn(device, module, view, { ...LINEAR, compare: "less" });
		assert is(row, 20, [255]);
		assert is(row, 40, [0]);
	}

	test "the slope of a computed value is the difference to the quad's next pixel" {
		const device = openTestDevice();
		const module: GPUShaderModuleDescriptor = cpuShaderModule("d", glslIr(screenVs), glslLinkedIr(slopeFs, screenVs), []);
		const row = drawn(device, module, { id: 0 }, null);
		// 11.5 squared less 10.5 squared, for both pixels of the pair.
		assert is(row, 10, [22, 3, 0]);
		assert is(row, 11, [22, 3, 0]);
	}

	test "the greater and the smaller of a number and no number are the number" {
		const device = openTestDevice();
		const module: GPUShaderModuleDescriptor = cpuShaderModule(
			"n", glslIr(screenVs), glslLinkedIr(noNumberFs, screenVs), [],
		);
		assert is(drawn(device, module, { id: 0 }, null), 10, [0, 255, 255]);
	}

	test "two targets take two colours, and a float target keeps what lies past 1 and adds to it" {
		const device = openTestDevice();
		const bright = texture(device, SIZE, "rgba16float", 1, 1);
		const plain = texture(device, SIZE, "rgba8unorm", 1, 1);
		const module: GPUShaderModuleDescriptor = cpuShaderModule("two", glslIr(screenVs), glslLinkedIr(brightFs, screenVs), []);
		let d = described(device, module, "rgba16float");
		d.fragment.targets[0].blendEnabled = true;
		d.fragment.targets[0].blend = {
			color: { srcFactor: "one", dstFactor: "one", operation: "add" },
			alpha: { srcFactor: "one", dstFactor: "one", operation: "add" },
		};
		d.fragment.targets[1].format = "rgba8unorm";
		let targets = clearingPass(bright.createView({ label: null }), { id: 0 });
		targets.colorAttachments[0].clearValue = { r: 1.5, g: 0.0, b: 0.0, a: 0.0 };
		targets.colorAttachments[1] = targets.colorAttachments[0];
		targets.colorAttachments[1].view = plain.createView({ label: null });
		const vertices = vertexBuffer(device, 24);
		device.queue.writeBuffer(vertices, 0, FULL);
		const encoder = device.createCommandEncoder();
		const pass = encoder.beginRenderPass(targets);
		pass.setPipeline(device.createRenderPipeline(d));
		pass.setVertexBuffer(0, vertices, 0);
		pass.draw(3, 1, 0, 0);
		pass.end();
		assert is(submitted(device, encoder, plain), 9, [0, 255, 128, 255]);
		const halves = submitted(device, device.createCommandEncoder(), bright);
		// 4.5, -0.5, 0.25 and 0.5 as halves.
		const wanted: uint8[] = [0x80, 0x44, 0x00, 0xB8, 0x00, 0x34, 0x00, 0x38];
		for (let i = 0; i < 8; i++) {
			assert halves[80 + i] == wanted[i];
		}
	}
}
