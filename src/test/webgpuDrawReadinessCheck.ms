import {
	GPUBindGroupDescriptor,
	GPUDevice,
	GPURenderPassEncoder,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUShaderModuleDescriptor,
	GPUShaderStage,
	GPUBindGroup,
	GPUBuffer,
	GPUBufferUsage,
	GPUTexture,
	GPUTextureUsage,
	GPU_RESOURCE_GROUP,
} from "../webgpu/types.ms";
import "../webgpu/device.ms";
import { ASPECT_ALL, ASPECT_GROUPS, ASPECT_INDEX, ASPECT_VERTEX, boundFacts, textureWriteRefusal } from "../webgpu/validate.ms";
import { openTestDevice } from "./testDevice";
import { clearingPass, colourTarget, colourUniforms, readbackBuffer, vertexBuffer } from "./webgpuFixtures";

when (voidDummy) {
	function flatPipeline(device: GPUDevice): GPURenderPipeline {
		let sd: GPUShaderModuleDescriptor = { label: "flat", vertexCode: "v", vertexEntryPoint: "vmain", fragmentCode: "f", fragmentEntryPoint: "fmain" };
		sd.bindings.push({ group: 0, binding: 0, kind: "uniform", visibility: GPUShaderStage.FRAGMENT as int32, size: 16, nativeSlot: 0 });
		sd.attributes[0] = { location: 0, nativeName: null, semanticIndex: 0 };
		const module = device.createShaderModule(sd);
		let pd: GPURenderPipelineDescriptor = { label: "flat" };
		pd.vertex.module = module;
		pd.vertex.buffers[0].arrayStride = 8;
		pd.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
		pd.fragment.module = module;
		pd.fragment.targets[0].format = "rgba8unorm";
		return device.createRenderPipeline(pd);
	}

	function groupOf(device: GPUDevice, pipeline: GPURenderPipeline, uniforms: GPUBuffer): GPUBindGroup {
		let gd: GPUBindGroupDescriptor = { label: "colour", layout: pipeline.getBindGroupLayout(0) };
		gd.entries[0] = { binding: 0, buffer: uniforms, offset: 0, size: 16 };
		return device.createBindGroup(gd);
	}

	function openPass(device: GPUDevice): GPURenderPassEncoder {
		const view = colourTarget(device, 1).createView({ label: null });
		return device.createCommandEncoder().beginRenderPass(clearingPass(view, { id: 0 }));
	}

	test "a dynamic-offset-only setBindGroup keeps the draw readiness" {
		const device = openTestDevice();
		const pipeline = flatPipeline(device);
		const uniforms = colourUniforms(device);
		const group = groupOf(device, pipeline, uniforms);
		const pass = openPass(device);
		const first: Vec<uint32> = [0];
		const second: Vec<uint32> = [256];
		pass.setPipeline(pipeline);
		pass.setVertexBuffer(0, vertexBuffer(device, 24), 0);
		pass.setBindGroup(0, group, first);
		pass.draw(3, 1, 0, 0);
		assert boundFacts.stale == ASPECT_INDEX;
		pass.setBindGroup(0, group, second);
		assert boundFacts.stale == ASPECT_INDEX;
		assert boundFacts.dynamicOffsets[0] == 256;
		pass.draw(3, 1, 0, 0);
	}

	test "a different group at the same index drops the draw readiness" {
		const device = openTestDevice();
		const pipeline = flatPipeline(device);
		const uniforms = colourUniforms(device);
		const group = groupOf(device, pipeline, uniforms);
		const other = groupOf(device, pipeline, uniforms);
		const pass = openPass(device);
		const offsets: Vec<uint32> = [0];
		pass.setPipeline(pipeline);
		pass.setVertexBuffer(0, vertexBuffer(device, 24), 0);
		pass.setBindGroup(0, group, offsets);
		pass.draw(3, 1, 0, 0);
		pass.setBindGroup(0, other, offsets);
		assert (boundFacts.stale & ASPECT_GROUPS) != 0;
		pass.draw(3, 1, 0, 0);
		assert boundFacts.stale == ASPECT_INDEX;
	}

	test "a vertex or index set leaves the bind groups judged" {
		const device = openTestDevice();
		const pipeline = flatPipeline(device);
		const group = groupOf(device, pipeline, colourUniforms(device));
		const indexUsage = (GPUBufferUsage.INDEX as int32) | (GPUBufferUsage.COPY_DST as int32);
		const indices = device.createBuffer({ label: "indices", size: 16, usage: indexUsage });
		const vertices = vertexBuffer(device, 48);
		const pass = openPass(device);
		const offsets: Vec<uint32> = [0];
		pass.setPipeline(pipeline);
		assert boundFacts.stale == ASPECT_ALL;
		pass.setVertexBuffer(0, vertices, 0);
		pass.setBindGroup(0, group, offsets);
		pass.setIndexBuffer(indices, "uint16", 0);
		pass.drawIndexed(3, 1, 0, 0, 0);
		assert boundFacts.stale == 0;
		pass.setVertexBuffer(0, vertices, 8);
		assert boundFacts.stale == ASPECT_VERTEX;
		pass.draw(3, 1, 0, 0);
		assert boundFacts.stale == 0;
		pass.setIndexBuffer(indices, "uint32", 0);
		assert boundFacts.stale == ASPECT_INDEX;
		pass.draw(3, 1, 0, 0);
		assert boundFacts.stale == ASPECT_INDEX;
		pass.drawIndexed(3, 1, 0, 0, 0);
		assert boundFacts.stale == 0;
	}

	test "a setPipeline of the bound pipeline resets nothing and another pipeline resets all" {
		const device = openTestDevice();
		const pipeline = flatPipeline(device);
		const group = groupOf(device, pipeline, colourUniforms(device));
		const pass = openPass(device);
		const offsets: Vec<uint32> = [0];
		pass.setPipeline(pipeline);
		pass.setVertexBuffer(0, vertexBuffer(device, 24), 0);
		pass.setBindGroup(0, group, offsets);
		pass.draw(3, 1, 0, 0);
		assert (boundFacts.stale & (ASPECT_GROUPS | ASPECT_VERTEX)) == 0;
		pass.setPipeline(pipeline);
		assert (boundFacts.stale & (ASPECT_GROUPS | ASPECT_VERTEX)) == 0;
		const other = flatPipeline(device);
		pass.setPipeline(other);
		assert boundFacts.stale == ASPECT_ALL;
	}

	test "a draw that exactly fills the bound vertex and index ranges passes" {
		const device = openTestDevice();
		const pipeline = flatPipeline(device);
		const group = groupOf(device, pipeline, colourUniforms(device));
		const indexUsage = (GPUBufferUsage.INDEX as int32) | (GPUBufferUsage.COPY_DST as int32);
		const pass = openPass(device);
		const offsets: Vec<uint32> = [0];
		pass.setPipeline(pipeline);
		pass.setVertexBuffer(0, vertexBuffer(device, 24), 0);
		pass.setBindGroup(0, group, offsets);
		pass.setIndexBuffer(device.createBuffer({ label: "indices", size: 16, usage: indexUsage }), "uint16", 0);
		pass.draw(3, 1, 0, 0);
		pass.draw(0, 1, 3, 0);
		pass.drawIndexed(8, 1, 0, 0, 0);
		pass.drawIndexed(0, 1, 8, 0, 0);
	}

	test "a transient buffer takes fresh ranges after a draw read it, and a lasting one takes a write the next frame" {
		const device = openTestDevice();
		const pipeline = flatPipeline(device);
		const group = groupOf(device, pipeline, colourUniforms(device));
		const usage = (GPUBufferUsage.VERTEX as int32) | (GPUBufferUsage.COPY_DST as int32);
		const ring = device.createBuffer({ label: "ring", size: 48, usage: usage, transient: true });
		const lasting = vertexBuffer(device, 24);
		const triangle: Vec<float32> = [0.0, 0.0, 1.0, 0.0, 0.0, 1.0];
		const offsets: Vec<uint32> = [0];
		const view = colourTarget(device, 1).createView({ label: null });
		device.queue.writeBuffer(ring, 0, triangle);
		device.queue.writeBuffer(lasting, 0, triangle);
		let encoder = device.createCommandEncoder();
		const pass = encoder.beginRenderPass(clearingPass(view, { id: 0 }));
		pass.setPipeline(pipeline);
		pass.setBindGroup(0, group, offsets);
		pass.setVertexBuffer(0, ring, 0);
		pass.draw(3, 1, 0, 0);
		device.queue.writeBuffer(ring, 24, triangle);
		pass.setVertexBuffer(0, ring, 24);
		pass.draw(3, 1, 0, 0);
		pass.setVertexBuffer(0, lasting, 0);
		pass.draw(3, 1, 0, 0);
		pass.end();
		device.queue.submit(encoder.finish());
		device.queue.writeBuffer(lasting, 8, [2.0, 2.0] as Vec<float32>);
		device.queue.writeBuffer(ring, 0, triangle);
		encoder = device.createCommandEncoder();
		const next = encoder.beginRenderPass(clearingPass(view, { id: 0 }));
		next.setPipeline(pipeline);
		next.setBindGroup(0, group, offsets);
		next.setVertexBuffer(0, lasting, 0);
		next.draw(3, 1, 0, 0);
		next.setVertexBuffer(0, ring, 0);
		next.draw(3, 1, 0, 0);
		next.end();
		device.queue.submit(encoder.finish());
	}

	function sampledPipeline(device: GPUDevice): GPURenderPipeline {
		let sd: GPUShaderModuleDescriptor = { label: "sampled", vertexCode: "v", vertexEntryPoint: "vmain", fragmentCode: "f", fragmentEntryPoint: "fmain" };
		sd.bindings.push({ group: GPU_RESOURCE_GROUP, binding: 0, kind: "texture", visibility: GPUShaderStage.FRAGMENT as int32, sampleType: "float", nativeSlot: 0 });
		sd.bindings.push({ group: GPU_RESOURCE_GROUP, binding: 1, kind: "sampler", visibility: GPUShaderStage.FRAGMENT as int32, samplerType: "filtering", nativeSlot: 0 });
		sd.attributes[0] = { location: 0, nativeName: null, semanticIndex: 0 };
		const module = device.createShaderModule(sd);
		let pd: GPURenderPipelineDescriptor = { label: "sampled" };
		pd.vertex.module = module;
		pd.vertex.buffers[0].arrayStride = 8;
		pd.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
		pd.fragment.module = module;
		pd.fragment.targets[0].format = "rgba8unorm";
		return device.createRenderPipeline(pd);
	}

	function writableTexture(device: GPUDevice): GPUTexture {
		const usage = (GPUTextureUsage.TEXTURE_BINDING as int32) | (GPUTextureUsage.COPY_DST as int32)
			| (GPUTextureUsage.COPY_SRC as int32) | (GPUTextureUsage.RENDER_ATTACHMENT as int32);
		return device.createTexture({ label: "written", size: { width: 2, height: 2, depthOrArrayLayers: 1 }, format: "rgba8unorm", usage: usage, sampleCount: 1 });
	}

	function writeTexels(device: GPUDevice, texture: GPUTexture): void {
		const texels: Vec<uint8> = [1, 2, 3, 4, 1, 2, 3, 4, 1, 2, 3, 4, 1, 2, 3, 4];
		device.queue.writeTexture({ texture: texture }, texels, { offset: 0, bytesPerRow: 8, rowsPerImage: 2 }, { width: 2, height: 2, depthOrArrayLayers: 1 });
	}

	function readRefusal(texture: GPUTexture): string {
		return `writeTexture on GPUTexture ${texture.id} after a command this frame read it: write it before its first use in the frame, or write a texture no command read this frame`;
	}

	test "a texture a command read this frame refuses a writeTexture until the frame's submit, sampled, loaded or copied out" {
		const device = openTestDevice();
		const pipeline = sampledPipeline(device);
		const sampled = writableTexture(device);
		const loaded = writableTexture(device);
		const copied = writableTexture(device);
		const untouched = writableTexture(device);
		writeTexels(device, sampled);
		let gd: GPUBindGroupDescriptor = { label: "sampled", layout: pipeline.getBindGroupLayout(GPU_RESOURCE_GROUP) };
		gd.entries[0] = { binding: 0, textureView: sampled.createView({ label: null }) };
		gd.entries[1] = { binding: 1, sampler: device.createSampler({ label: "nearest", magFilter: "nearest", minFilter: "nearest" }) };
		const group = device.createBindGroup(gd);
		const encoder = device.createCommandEncoder();
		const pass = encoder.beginRenderPass(clearingPass(colourTarget(device, 1).createView({ label: null }), { id: 0 }));
		pass.setPipeline(pipeline);
		pass.setVertexBuffer(0, vertexBuffer(device, 24), 0);
		const noOffsets: Vec<uint32> = [];
		pass.setBindGroup(GPU_RESOURCE_GROUP, group, noOffsets);
		assert textureWriteRefusal(sampled.id, "writeTexture") == "";
		pass.draw(3, 1, 0, 0);
		pass.end();
		assert textureWriteRefusal(sampled.id, "writeTexture") == readRefusal(sampled);
		let load = clearingPass(loaded.createView({ label: null }), { id: 0 });
		load.colorAttachments[0].loadOp = "load";
		encoder.beginRenderPass(load).end();
		assert textureWriteRefusal(loaded.id, "writeTexture") == readRefusal(loaded);
		encoder.copyTextureToBuffer(
			{ texture: copied },
			{ buffer: readbackBuffer(device, 512), offset: 0, bytesPerRow: 256, rowsPerImage: 2 },
			{ width: 2, height: 2, depthOrArrayLayers: 1 },
		);
		assert textureWriteRefusal(copied.id, "writeTexture") == readRefusal(copied);
		assert textureWriteRefusal(untouched.id, "writeTexture") == "";
		writeTexels(device, untouched);
		device.queue.submit(encoder.finish());
		assert textureWriteRefusal(sampled.id, "writeTexture") == "";
		writeTexels(device, sampled);
		writeTexels(device, loaded);
		writeTexels(device, copied);
	}
}
