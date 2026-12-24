// flags: -d:voidDummy
// expect stripIndexMismatch: an indexed strip draw needs primitive.stripIndexFormat equal to the setIndexBuffer format
// expect indirectWithoutUsage: dispatchWorkgroupsIndirect: GPUBuffer 65537 was created without INDIRECT
// expect uniformOverrun: dynamic offset 512 at index 0 overruns its uniform buffer
// expect groupFromOtherPipeline: was made for GPURenderPipeline 65538, not the bound pipeline 65537
// expect depthInTarget: void2d: node 2 has a depth inside a node drawn through a target, which has no scene behind it
// expect shaderDestroyed: the shader module of GPURenderPipeline 65537 was destroyed
// expect indexRangeOverrun: drawIndexed index range (first 0, count 9, uint16) needs 18 bytes of the index buffer, which has 16 bound
// expect afterGroupSwap: was made for GPURenderPipeline 65538, not the bound pipeline 65537
// expect afterPipelineSwap: was made for GPURenderPipeline 65537, not the bound pipeline 65538
// expect afterVertexSlotAdded: the pipeline reads vertex buffer 1, which is not set
// expect afterIndexFormat: an indexed strip draw needs primitive.stripIndexFormat equal to the setIndexBuffer format
// expect nextPassVertexReset: the pipeline reads vertex buffer 0, which is not set
// expect vertexRangeOverrun: draw vertex range (first 0, count 4) needs 32 bytes of the vertex buffer at slot 0, which has 24 bound
// expect vertexOffsetShrinks: draw vertex range (first 0, count 3) needs 24 bytes of the vertex buffer at slot 0, which has 8 bound
// expect vertexBufferDestroyed: GPUBuffer
// expect writeAfterRead: after a command this frame read it: write it before its first use in the frame, or create it transient
// expect transientUnwritten: is read in a frame that has not written it
// expect offThread: ; the device is called only from thread
// expect uintIntoFloatInput: vertex.buffers[0].attributes[0] feeds uint32 (uint) to shader location 0, which the vertex stage reads as float
// expect writeBufferRewriteUniform: rewrites bytes this frame already wrote, up to 16
// expect afterDestroy: GPUDevice.createCommandEncoder with no device
import { argv } from "std/process";

@include("./otherThread.h");
@compile("./otherThread.c");
extern function onOtherThread(run: () => void): void;
import {
	GPUBindGroupDescriptor,
	GPUBufferUsage,
	GPUComputePipelineDescriptor,
	GPURenderPipelineDescriptor,
	GPUShaderModuleDescriptor,
	GPUShaderStage,
	GPUTextureView,
} from "../../../src/webgpu/types.ms";
import "../../../src/webgpu/device.ms";
import { doorSetup } from "../../../src/gpu/doorGpu";
import { setup2d } from "../../../src/void2d/draw";
import { Scene2D, addChild, setDepth, setFilter } from "../../../src/void2d/node";
import { add, paint } from "../../../src/void2d/scene";
import { blurFilter, rgba } from "../../../src/void2d/types";
import { openTestDevice } from "../../../src/test/testDevice";
import {
	clearingPass,
	colourTarget,
	colourUniforms,
	vertexBuffer,
} from "../../../src/test/webgpuFixtures.ms";

function run(name: string): void {
	if (name == "depthInTarget") {
		doorSetup(null, null, 2, 0, 1);
		setup2d();
		const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
		const card = s.add(s.rect(20.0, 20.0, rgba(1.0, 1.0, 1.0, 1.0)).setFilter(blurFilter(2.0)));
		card.addChild(s.rect(10.0, 10.0, rgba(1.0, 0.0, 0.0, 1.0)).setDepth(0.5));
		s.paint(100.0, 100.0, 1.0);
		console.log("a node with a depth was drawn into a filter's target");
		return;
	}
	const device = openTestDevice();
	if (name == "offThread") {
		onOtherThread(() => { device.createCommandEncoder(); });
		console.log("createCommandEncoder from another thread returned");
		return;
	}
	if (name == "afterDestroy") {
		device.destroy();
		device.createCommandEncoder();
		console.log("createCommandEncoder on a destroyed device returned");
		return;
	}
	if (name == "writeBufferRewriteUniform") {
		const usage = (GPUBufferUsage.UNIFORM as int32) | (GPUBufferUsage.COPY_DST as int32);
		const buffer = device.createBuffer({ label: "rewritten", size: 512, usage: usage });
		const first: Vec<float32> = [1.0, 0.0, 0.0, 1.0];
		const second: Vec<float32> = [0.0, 1.0];
		device.queue.writeBuffer(buffer, 0, first);
		device.queue.writeBuffer(buffer, 8, second);
		console.log("a second write over bytes the frame already wrote returned");
		return;
	}
	const encoder = device.createCommandEncoder();
	if (name == "indirectWithoutUsage") {
		let kd: GPUShaderModuleDescriptor = {
			label: "kernel",
			computeCode: "k",
			computeEntryPoint: "main",
		};
		kd.workgroupSize = [1, 1, 1];
		let cd: GPUComputePipelineDescriptor = { label: "kernel" };
		cd.compute.module = device.createShaderModule(kd);
		const pipeline = device.createComputePipeline(cd);
		const usage = (GPUBufferUsage.STORAGE as int32) | (GPUBufferUsage.COPY_DST as int32);
		const args = device.createBuffer({ label: "args", size: 16, usage: usage });
		const pass = encoder.beginComputePass({ label: "dispatch" });
		pass.setPipeline(pipeline);
		pass.dispatchWorkgroupsIndirect(args, 0);
		console.log("an indirect dispatch from a buffer without INDIRECT returned");
		return;
	}
	const draws = ["uintIntoFloatInput", "stripIndexMismatch", "shaderDestroyed", "uniformOverrun", "groupFromOtherPipeline", "indexRangeOverrun", "vertexRangeOverrun", "afterGroupSwap", "afterPipelineSwap", "afterVertexSlotAdded", "afterIndexFormat", "nextPassVertexReset", "vertexOffsetShrinks", "vertexBufferDestroyed", "writeAfterRead", "transientUnwritten"];
	if (!draws.includes(name)) {
		console.log(`no case named '${name}'`);
		process.exit(2);
	}
	let sd: GPUShaderModuleDescriptor = {
		label: "flat",
		vertexCode: "v",
		vertexEntryPoint: "vmain",
		fragmentCode: "f",
		fragmentEntryPoint: "fmain",
	};
	sd.bindings.push({
		group: 0,
		binding: 0,
		kind: "uniform",
		visibility: GPUShaderStage.FRAGMENT as int32,
		size: 16,
		nativeSlot: 0,
	});
	sd.attributes[0] = { location: 0, nativeName: null, semanticIndex: 0, baseType: "float" };
	const module = device.createShaderModule(sd);
	let pd: GPURenderPipelineDescriptor = { label: "strip" };
	pd.vertex.module = module;
	pd.vertex.buffers[0].arrayStride = 8;
	pd.vertex.buffers[0].attributes[0] = { format: name == "uintIntoFloatInput" ? "uint32" : "float32x2", offset: 0, shaderLocation: 0 };
	pd.fragment.module = module;
	pd.fragment.targets[0].format = "rgba8unorm";
	pd.primitive.topology = "triangle-strip";
	pd.primitive.stripIndexFormat = "uint16";
	const pipeline = device.createRenderPipeline(pd);
	let gd: GPUBindGroupDescriptor = { label: "colour", layout: (name == "groupFromOtherPipeline" ? device.createRenderPipeline(pd) : pipeline).getBindGroupLayout(0) };
	gd.entries[0] = { binding: 0, buffer: colourUniforms(device), offset: 0, size: 16 };
	const group = device.createBindGroup(gd);
	const swapped = name == "afterGroupSwap" || name == "afterPipelineSwap" || name == "afterVertexSlotAdded";
	if (name == "afterVertexSlotAdded") { pd.vertex.buffers[1].arrayStride = 8; }
	const second = swapped ? device.createRenderPipeline(pd) : pipeline;
	gd.layout = second.getBindGroupLayout(0);
	const secondGroup = swapped ? device.createBindGroup(gd) : group;
	const indexUsage = (GPUBufferUsage.INDEX as int32) | (GPUBufferUsage.COPY_DST as int32);
	const indices = device.createBuffer({ label: "indices", size: 16, usage: indexUsage });
	const noResolve: GPUTextureView = { id: 0 };
	const offsets: Vec<uint32> = [name == "uniformOverrun" ? 512 : 0];
	if (name == "shaderDestroyed") { module.destroy(); }
	const view = colourTarget(device, 1).createView({ label: null });
	const pass = encoder.beginRenderPass(clearingPass(view, noResolve));
	pass.setPipeline(pipeline);
	const vertices = name == "transientUnwritten"
		? device.createBuffer({ label: "vertices", size: 24, usage: (GPUBufferUsage.VERTEX as int32) | (GPUBufferUsage.COPY_DST as int32), transient: true })
		: vertexBuffer(device, 24);
	pass.setVertexBuffer(0, vertices, 0);
	pass.setBindGroup(0, group, offsets);
	pass.setIndexBuffer(indices, name == "stripIndexMismatch" ? "uint32" : "uint16", 0);
	if (name == "vertexRangeOverrun" || name == "vertexOffsetShrinks" || name == "vertexBufferDestroyed" || name == "writeAfterRead" || name == "transientUnwritten") {
		pass.draw(name == "vertexRangeOverrun" ? 4 : 3, 1, 0, 0);
	} else {
		pass.drawIndexed(name == "indexRangeOverrun" ? 9 : 3, 1, 0, 0, 0);
	}
	if (name == "vertexOffsetShrinks") {
		pass.setVertexBuffer(0, vertices, 16);
		pass.draw(3, 1, 0, 0);
	}
	if (name == "writeAfterRead") { device.queue.writeBuffer(vertices, 0, [0.0, 0.0] as Vec<float32>); }
	if (name == "vertexBufferDestroyed") {
		vertices.destroy();
		pass.draw(3, 1, 0, 0);
	}
	if (name == "afterGroupSwap") { pass.setBindGroup(0, secondGroup, offsets); }
	if (name == "afterPipelineSwap" || name == "afterVertexSlotAdded") { pass.setPipeline(second); }
	if (name == "afterIndexFormat") { pass.setIndexBuffer(indices, "uint32", 0); }
	if (name.startsWith("after")) { pass.drawIndexed(3, 1, 0, 0, 0); }
	if (name == "nextPassVertexReset") {
		pass.end();
		const next = encoder.beginRenderPass(clearingPass(view, noResolve));
		next.setPipeline(pipeline);
		next.setBindGroup(0, group, offsets);
		next.setIndexBuffer(indices, "uint16", 0);
		next.drawIndexed(3, 1, 0, 0, 0);
	}
	console.log(`${name}: the draw returned`);
}

run((argv.length as int32) > 1 ? argv[1] : "");
