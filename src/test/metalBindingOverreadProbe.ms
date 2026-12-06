// Probe, not a test: a compute shader reads 16 elements of a 16-byte storage binding at the head of a
// 256-byte buffer whose bytes past the binding hold a sentinel. WebGPU keeps each read inside the
// binding; printing ESCAPED means the Metal backend does not.

import { GPUBindGroupDescriptor, GPUBufferUsage, GPUMapMode } from "../webgpu/types.ms";
import { requestDevice } from "../webgpu/device.ms";
import { glslComputeIr } from "../shader/emit";
import { metalSystemDevice } from "./metalDevice.h";
import { shadyComputeDescriptor } from "./metalShadyCompute";
import { overreadKernel } from "./metalOverreadKernel";

@compile("./metalDevice.m");

const device = requestDevice({ device: metalSystemDevice(), context: null, colorFormat: "rgba8unorm", depthFormat: "depth32float", sampleCount: 1 });
const pipeline = device.createComputePipeline({
	label: "overread",
	compute: { module: device.createShaderModule(shadyComputeDescriptor("overread", glslComputeIr(overreadKernel, [16, 1, 1]))), entryPoint: "main0" },
});
const storage = (GPUBufferUsage.STORAGE as int32) | (GPUBufferUsage.COPY_DST as int32) | (GPUBufferUsage.COPY_SRC as int32);
const backing = device.createBuffer({ label: "backing", size: 256, usage: storage });
let words: Vec<int32> = [];
for (let i = 0; i < 64; i++) { words.push(i < 4 ? (i + 1) as int32 : 0x5EED as int32); }
device.queue.writeBuffer(backing, 0, words);
const out = device.createBuffer({ label: "out", size: 64, usage: storage });
const read = device.createBuffer({ label: "read", size: 64, usage: (GPUBufferUsage.MAP_READ as int32) | (GPUBufferUsage.COPY_DST as int32) });
let entries: GPUBindGroupDescriptor = { label: "resources", layout: pipeline.getBindGroupLayout(1) };
entries.entries[0] = { binding: 0, buffer: backing, offset: 0, size: 16 };
entries.entries[1] = { binding: 1, buffer: out };
const resources = device.createBindGroup(entries);
const encoder = device.createCommandEncoder();
const pass = encoder.beginComputePass({ label: null });
pass.setPipeline(pipeline);
pass.setBindGroup(1, resources, [] as Vec<uint32>);
pass.dispatchWorkgroups(1, 1, 1);
pass.end();
encoder.copyBufferToBuffer(out, 0, read, 0, 64);
device.queue.submit(encoder.finish());
read.mapAsync(GPUMapMode.READ as int32, 0, 64);
const bytes = read.getMappedRange(0, 64);
let line = "";
let escaped = 0;
for (let i = 0; i < 16; i++) {
	const v: int32 = (bytes[i * 4] as int32) | ((bytes[i * 4 + 1] as int32) << 8) | ((bytes[i * 4 + 2] as int32) << 16) | ((bytes[i * 4 + 3] as int32) << 24);
	line = line + `${v} `;
	if (v == 0x5EED) { escaped++; }
}
console.log(`overread: ${line}`);
console.log(escaped > 0 ? `ESCAPED: ${escaped} of 12 out-of-binding reads returned the neighbour's sentinel` : "BOUNDED: no out-of-binding read returned the sentinel");
