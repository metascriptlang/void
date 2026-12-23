import { D3D12_DEBUG_LAYER, debugLayerMessages } from "./d3d12DebugLayer";
import {
	GPUBindGroup,
	GPUBindGroupDescriptor,
	GPUBindGroupEntry,
	GPUBuffer,
	GPUBufferUsage,
	GPUCompareFunction,
	GPUComputePipeline,
	GPUDevice,
	GPU_NO_QUERY_INDEX,
	GPUMapMode,
	GPUPrimitiveTopology,
	GPURenderPassDescriptor,
	GPURenderPipeline,
	GPURenderPipelineDescriptor,
	GPUSampler,
	GPUShaderBinding,
	GPUShaderModule,
	GPUShaderModuleDescriptor,
	GPUShaderStage,
	GPUStencilOperation,
	GPUTexture,
	GPUTextureFormat,
	GPUTextureSampleType,
	GPUTextureUsage,
	GPUTextureView,
} from "../webgpu/types.ms";
import { getCurrentDepthTexture, getCurrentTexture, requestDevice } from "../webgpu/device.ms";
import {
	adapterDescription,
	bufferHeapCount,
	closeSurface,
	descriptorStats,
	executedAllocator,
	frameAllocator,
	fitSurface,
	idleSerial,
	nativeTexture,
	openSurface,
	presentSurface,
	retiredCount,
	samplerDescriptor,
	textureHeapCount,
	viewDescriptor,
} from "../webgpu/d3d12/backend.ms";
import {
	doorBeginColorPass,
	doorEndPass,
	doorMakeTargetImage,
	doorMakeTextureView,
	doorReadTexture,
	doorSetupWith,
	doorShutdown,
} from "../gpu/doorGpu.ms";
import { splitTextureCopy } from "../webgpu/d3d12/resources.ms";
import { FRAMES_IN_FLIGHT } from "../webgpu/d3d12/frame.ms";
import { PRESENT_MODE_IMMEDIATE, PRESENT_MODE_VSYNC, flipFormat, planPresent, presentCall } from "../webgpu/d3d12/surface.ms";
import { RING_FULL, allocate, newRing, reclaim, serializeRootSignature, shaderLayout, tableEntries } from "../webgpu/d3d12/descriptor.ms";
import { dx12CompileLog, dx12MemoryRead, dx12ObjectName, dx12Release, dx12ShaderCompile } from "../webgpu/d3d12/d3d12.h";
import { DX12_OK } from "../webgpu/d3d12/frame.ms";
import {
	BLUE,
	GREEN,
	RED,
	SIZE,
	clearingPass,
	colourTarget,
	colourUniforms,
	drawIndirectRows,
	drawMaskedTriangle,
	drawOverLoadedStencil,
	drawTriangleIn,
	readBack,
	readCounters,
	readbackBuffer,
	resolveBuffer,
	texelAt,
	texels,
	uniformGroup,
	uniformGroupAt,
	vertexBuffer,
} from "./webgpuFixtures.ms";

function openDevice(): GPUDevice {
	return requestDevice({
		device: null,
		context: null,
		colorFormat: "rgba8unorm",
		depthFormat: "depth32float",
		sampleCount: 1,
		warp: true,
		debug: D3D12_DEBUG_LAYER,
	});
}

function copyBuffer(device: GPUDevice, size: int64): GPUBuffer {
	return device.createBuffer({
		label: "copy",
		size: size,
		usage: (GPUBufferUsage.COPY_SRC as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
}

function copyAndSubmit(device: GPUDevice, source: GPUBuffer, sourceOffset: int64, destination: GPUBuffer, destinationOffset: int64, size: int64): void {
	const encoder = device.createCommandEncoder();
	encoder.copyBufferToBuffer(source, sourceOffset, destination, destinationOffset, size);
	device.queue.submit(encoder.finish());
}

function counting(count: int32, step: int32): Vec<uint8> {
	let bytes: Vec<uint8> = [];
	for (let i: int32 = 0; i < count; i++) { bytes.push(((i * step + 1) & 0xff) as uint8); }
	return bytes;
}

function submitEmpty(device: GPUDevice): void {
	const encoder = device.createCommandEncoder();
	device.queue.submit(encoder.finish());
}

test "a D3D12 device on WARP says d3d12 with a top-left origin and depth in zero to one" {
	const device = openDevice();
	const info = device.getAdapterInfo();
	const backend: string = info.backend;
	assert backend == "d3d12" && info.originTopLeft && info.depthZeroToOne;
	assert adapterDescription() == "Microsoft Basic Render Driver" && info.isFallbackAdapter;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "one empty submit more than the frame slots completes its serial on allocator 0, with no debug-layer message" {
	const device = openDevice();
	for (let i: int32 = 0; i <= FRAMES_IN_FLIGHT; i++) { submitEmpty(device); }
	assert executedAllocator() == frameAllocator(0);
	for (let s: int32 = 1; s < FRAMES_IN_FLIGHT; s++) { assert frameAllocator(s) != frameAllocator(s - 1); }
	assert idleSerial() == (FRAMES_IN_FLIGHT + 1) as uint64;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "writeBuffer copied into a MAP_READ buffer maps back the same bytes" {
	const device = openDevice();
	const source = copyBuffer(device, 16);
	const destination = readbackBuffer(device, 16);
	const bytes: Vec<uint8> = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
	device.queue.writeBuffer(source, 0, bytes);
	copyAndSubmit(device, source, 0, destination, 0, 16);
	const read = readBack(destination);
	assert read.length == 16;
	for (let i = 0; i < 16; i++) { assert read[i] == (i + 1) as uint8; }
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a transient vertex buffer written each frame copies out that frame's bytes as its per-frame copies wrap" {
	const device = openDevice();
	const vertices = device.createBuffer({
		label: "transient vertices",
		size: 16,
		usage: (GPUBufferUsage.VERTEX as int32) | (GPUBufferUsage.COPY_SRC as int32) | (GPUBufferUsage.COPY_DST as int32),
		transient: true,
	});
	const destination = readbackBuffer(device, 16);
	for (let frame: int32 = 0; frame < 5; frame++) {
		const bytes = counting(16, frame + 3);
		device.queue.writeBuffer(vertices, 0, bytes);
		copyAndSubmit(device, vertices, 0, destination, 0, 16);
		const read = readBack(destination);
		for (let i = 0; i < 16; i++) { assert read[i] == bytes[i]; }
	}
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a later frame's first writeBuffer of a range keeps the bytes around it" {
	const device = openDevice();
	const source = copyBuffer(device, 16);
	const destination = readbackBuffer(device, 16);
	const bytes: Vec<uint8> = [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16];
	device.queue.writeBuffer(source, 0, bytes);
	device.queue.submit(device.createCommandEncoder().finish());
	device.queue.writeBuffer(source, 4, [200, 200, 200, 200] as Vec<uint8>);
	copyAndSubmit(device, source, 0, destination, 0, 16);
	const read = readBack(destination);
	for (let i = 0; i < 16; i++) { assert read[i] == (i >= 4 && i < 8 ? 200 : i + 1) as uint8; }
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "one buffer written, copied and read back over two submits leaves the debug layer silent" {
	const device = openDevice();
	const source = copyBuffer(device, 16);
	const destination = readbackBuffer(device, 16);
	for (let round: int32 = 0; round < 2; round++) {
		const bytes = counting(16, round + 2);
		device.queue.writeBuffer(source, 0, bytes);
		copyAndSubmit(device, source, 0, destination, 0, 16);
		const read = readBack(destination);
		for (let i = 0; i < 16; i++) { assert read[i] == bytes[i]; }
	}
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a buffer destroyed mid-frame is released only once its frame's serial completes" {
	const device = openDevice();
	const doomed = copyBuffer(device, 16);
	const bytes: Vec<uint8> = [1, 2, 3, 4];
	device.queue.writeBuffer(doomed, 0, bytes);
	assert retiredCount() == 0;
	doomed.destroy();
	assert retiredCount() == 1;
	submitEmpty(device);
	assert idleSerial() == 1 && retiredCount() == 0;
	assert debugLayerMessages() == 0;
	device.destroy();
}

const PLACED_BYTES: int64 = 64 * 1024;
const PLACED_PER_HEAP: int32 = 64;

function fillOneHeap(device: GPUDevice): Vec<GPUBuffer> {
	let filling: Vec<GPUBuffer> = [];
	for (let i: int32 = 0; i < PLACED_PER_HEAP; i++) { filling.push(copyBuffer(device, PLACED_BYTES)); }
	return filling;
}

function completeAndReclaim(device: GPUDevice): void {
	submitEmpty(device);
	idleSerial();
	submitEmpty(device);
}

test "buffers up to a heap's 4 MB share one heap and a larger one gets a resource of its own" {
	const device = openDevice();
	assert bufferHeapCount() == 0;
	for (let i: int32 = 0; i < 8; i++) { copyBuffer(device, PLACED_BYTES); }
	copyBuffer(device, 2 * 1024 * 1024);
	assert bufferHeapCount() == 1;
	copyBuffer(device, 5 * 1024 * 1024);
	assert bufferHeapCount() == 1;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a destroyed buffer's range is handed out again only after its frame's serial completes, and the emptied heap is kept" {
	const device = openDevice();
	const filling = fillOneHeap(device);
	assert bufferHeapCount() == 1;
	for (const buffer of filling) { buffer.destroy(); }
	copyBuffer(device, PLACED_BYTES);
	assert bufferHeapCount() == 2;
	completeAndReclaim(device);
	for (let i: int32 = 0; i < 2 * PLACED_PER_HEAP - 1; i++) { copyBuffer(device, PLACED_BYTES); }
	assert bufferHeapCount() == 2;
	copyBuffer(device, PLACED_BYTES);
	assert bufferHeapCount() == 3;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a buffer placed where a destroyed one lived reads zero, not the destroyed one's bytes" {
	const device = openDevice();
	const filling = fillOneHeap(device);
	const marks: Vec<uint8> = [171, 171, 171, 171, 171, 171, 171, 171, 171, 171, 171, 171, 171, 171, 171, 171];
	for (const buffer of filling) { device.queue.writeBuffer(buffer, 0, marks); }
	for (const buffer of filling) { buffer.destroy(); }
	completeAndReclaim(device);
	const reused = copyBuffer(device, PLACED_BYTES);
	assert bufferHeapCount() == 1;
	const destination = readbackBuffer(device, 16);
	copyAndSubmit(device, reused, 0, destination, 0, 16);
	const read = readBack(destination);
	for (let i = 0; i < 16; i++) { assert read[i] == 0; }
	assert debugLayerMessages() == 0;
	device.destroy();
}

function marked(count: int32): Vec<uint8> {
	let bytes: Vec<uint8> = [];
	for (let i: int32 = 0; i < count; i++) { bytes.push(171); }
	return bytes;
}

function zeroRows(read: Vec<uint8>, rowBytes: int32, rows: int32): boolean {
	for (let y = 0; y < rows; y++) {
		for (let x = 0; x < rowBytes; x++) {
			if (read[y * 256 + x] != 0) { return false; }
		}
	}
	return true;
}

test "textures that are not render targets share one 4 MB heap, and a render target and a larger texture are committed" {
	const device = openDevice();
	assert textureHeapCount() == 0;
	copyTexture(device, 1, 1, 1, 1, "rgba8unorm");
	copyTexture(device, 1024, 1024, 1, 1, "r8unorm");
	copyTexture(device, 256, 256, 2, 9, "rgba8unorm");
	assert textureHeapCount() == 1;
	copyTexture(device, 2048, 2048, 1, 1, "rgba8unorm");
	device.createTexture({
		label: "target",
		size: { width: 64, height: 64, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: GPUTextureUsage.RENDER_ATTACHMENT as int32,
		sampleCount: 1,
		mipLevelCount: 1,
	});
	assert textureHeapCount() == 1;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a texture placed where destroyed ones lived reads zero in every mip, layer and slice" {
	const device = openDevice();
	let filling: Vec<GPUTexture> = [];
	for (let i: int32 = 0; i < PLACED_PER_HEAP; i++) {
		const texture = copyTexture(device, 64, 64, 2, 2, "rgba8unorm");
		device.queue.writeTexture({ texture: texture }, marked(256 * 64 * 2), { offset: 0, bytesPerRow: 256, rowsPerImage: 64 }, { width: 64, height: 64, depthOrArrayLayers: 2 });
		device.queue.writeTexture({ texture: texture, mipLevel: 1 }, marked(128 * 32 * 2), { offset: 0, bytesPerRow: 128, rowsPerImage: 32 }, { width: 32, height: 32, depthOrArrayLayers: 2 });
		filling.push(texture);
	}
	assert textureHeapCount() == 1;
	for (const texture of filling) { texture.destroy(); }
	completeAndReclaim(device);
	const reused = copyTexture(device, 64, 64, 2, 2, "rgba8unorm");
	const volume = device.createTexture({
		label: "volume",
		size: { width: 16, height: 16, depthOrArrayLayers: 4 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.COPY_SRC as int32) | (GPUTextureUsage.COPY_DST as int32),
		sampleCount: 1,
		dimension: "3d",
		mipLevelCount: 2,
	});
	assert textureHeapCount() == 1;
	for (let layer: int32 = 0; layer < 2; layer++) {
		assert zeroRows(readTexture(device, reused, 0, layer, 64, 64), 256, 64);
		assert zeroRows(readTexture(device, reused, 1, layer, 32, 32), 128, 32);
	}
	assert zeroRows(readTexture(device, volume, 0, 3, 16, 16), 64, 16);
	assert zeroRows(readTexture(device, volume, 1, 1, 8, 8), 32, 8);
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a MAP_WRITE buffer filled through writeMappedRange copies to a MAP_READ buffer" {
	const device = openDevice();
	const upload = device.createBuffer({
		label: "upload",
		size: 16,
		usage: (GPUBufferUsage.MAP_WRITE as int32) | (GPUBufferUsage.COPY_SRC as int32),
	});
	upload.mapAsync(GPUMapMode.WRITE as int32, 0, 0);
	const bytes: Vec<uint8> = [9, 8, 7, 6, 5, 4, 3, 2];
	upload.writeMappedRange(8, bytes);
	upload.unmap();
	const destination = readbackBuffer(device, 16);
	copyAndSubmit(device, upload, 8, destination, 4, 8);
	const read = readBack(destination);
	for (let i = 0; i < 8; i++) { assert read[4 + i] == (9 - i) as uint8; }
	assert read[3] == 0 && read[12] == 0;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "two writes of 300 and 40 bytes at offsets 20 and 400 copy back through one upload page" {
	const device = openDevice();
	const source = copyBuffer(device, 1024);
	const destination = readbackBuffer(device, 1024);
	const first = counting(300, 7);
	const second = counting(40, 3);
	device.queue.writeBuffer(source, 20, first);
	device.queue.writeBuffer(source, 400, second);
	copyAndSubmit(device, source, 0, destination, 0, 1024);
	const read = readBack(destination);
	for (let i = 0; i < 300; i++) { assert read[20 + i] == first[i]; }
	for (let i = 0; i < 40; i++) { assert read[400 + i] == second[i]; }
	assert read[19] == 0 && read[320] == 0 && read[440] == 0;
	assert debugLayerMessages() == 0;
	device.destroy();
}

function copyTexture(device: GPUDevice, width: int32, height: int32, layers: int32, mipLevels: int32, format: GPUTextureFormat): GPUTexture {
	return device.createTexture({
		label: "copy",
		size: { width: width, height: height, depthOrArrayLayers: layers },
		format: format,
		usage: (GPUTextureUsage.COPY_SRC as int32) | (GPUTextureUsage.COPY_DST as int32),
		sampleCount: 1,
		mipLevelCount: mipLevels,
	});
}

function readTexture(device: GPUDevice, texture: GPUTexture, mipLevel: int32, layer: int32, width: int32, height: int32): Vec<uint8> {
	const destination = readbackBuffer(device, 256 * (height as int64));
	const encoder = device.createCommandEncoder();
	encoder.copyTextureToBuffer(
		{ texture: texture, mipLevel: mipLevel, origin: { x: 0, y: 0, z: layer } },
		{ buffer: destination, offset: 0, bytesPerRow: 256, rowsPerImage: height },
		{ width: width, height: height, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	return readBack(destination);
}

function rowsMatch(read: Vec<uint8>, expected: Vec<uint8>, from: int32, pitch: int32, rowBytes: int32, rows: int32): boolean {
	for (let y = 0; y < rows; y++) {
		for (let x = 0; x < rowBytes; x++) {
			if (read[y * 256 + x] != expected[from + y * pitch + x]) { return false; }
		}
	}
	return true;
}

test "a copy 4 bytes past a 512 boundary keeps one region, and one straddling a 256-byte row splits at 512" {
	const near = splitTextureCopy(4, 4, 256, 0, 4, 2);
	assert near.length == 1 && near[0].alignedOffset == 0 && near[0].bufferX == 1 && near[0].bufferY == 0;
	assert near[0].bufferWidth == 5 && near[0].bufferHeight == 2;
	const straddling = splitTextureCopy(504, 4, 256, 4, 4, 2);
	assert straddling.length == 2;
	assert straddling[0].alignedOffset == 0 && straddling[0].bufferX == 62 && straddling[0].bufferY == 1;
	assert straddling[0].width == 2 && straddling[0].bufferWidth == 64 && straddling[0].bufferHeight == 3;
	assert straddling[1].alignedOffset == 512 && straddling[1].bufferX == 0 && straddling[1].bufferY == 0;
	assert straddling[1].textureX == 6 && straddling[1].width == 2 && straddling[1].bufferWidth == 2;
}

test "rgba8unorm texels written to mip 1 and to array layer 1 copy back at 256 bytes per row" {
	const device = openDevice();
	const texture = copyTexture(device, 8, 8, 2, 2, "rgba8unorm");
	const mipTexels = counting(4 * 4 * 4, 3);
	const layerTexels = counting(8 * 8 * 4, 5);
	device.queue.writeTexture(
		{ texture: texture, mipLevel: 1 },
		mipTexels,
		{ offset: 0, bytesPerRow: 16, rowsPerImage: 4 },
		{ width: 4, height: 4, depthOrArrayLayers: 1 },
	);
	device.queue.writeTexture(
		{ texture: texture, origin: { x: 0, y: 0, z: 1 } },
		layerTexels,
		{ offset: 0, bytesPerRow: 32, rowsPerImage: 8 },
		{ width: 8, height: 8, depthOrArrayLayers: 1 },
	);
	assert rowsMatch(readTexture(device, texture, 1, 0, 4, 4), mipTexels, 0, 16, 16, 4);
	assert rowsMatch(readTexture(device, texture, 0, 1, 8, 8), layerTexels, 0, 32, 32, 8);
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a 3x2 writeTexture at 2,1 from a data offset fills that rectangle and leaves the zeroed rest" {
	const device = openDevice();
	const texture = copyTexture(device, 8, 4, 1, 1, "rgba8unorm");
	const data = counting(8 + 12 * 2, 7);
	device.queue.writeTexture(
		{ texture: texture, origin: { x: 2, y: 1, z: 0 } },
		data,
		{ offset: 8, bytesPerRow: 12, rowsPerImage: 2 },
		{ width: 3, height: 2, depthOrArrayLayers: 1 },
	);
	const read = readTexture(device, texture, 0, 0, 8, 4);
	for (let y = 0; y < 4; y++) {
		for (let x = 0; x < 32; x++) {
			const inside = y >= 1 && y < 3 && x >= 8 && x < 20;
			assert read[y * 256 + x] == (inside ? data[8 + (y - 1) * 12 + x - 8] : 0);
		}
	}
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "copyBufferToTexture from offsets 4 and 504 lands both regions, the second split at a 512 boundary" {
	const device = openDevice();
	const source = copyBuffer(device, 1024);
	const bytes = counting(1024, 1);
	device.queue.writeBuffer(source, 0, bytes);
	const texture = copyTexture(device, 8, 4, 1, 1, "rgba8unorm");
	const encoder = device.createCommandEncoder();
	encoder.copyBufferToTexture(
		{ buffer: source, offset: 4, bytesPerRow: 256, rowsPerImage: 2 },
		{ texture: texture },
		{ width: 4, height: 2, depthOrArrayLayers: 1 },
	);
	encoder.copyBufferToTexture(
		{ buffer: source, offset: 504, bytesPerRow: 256, rowsPerImage: 2 },
		{ texture: texture, origin: { x: 4, y: 2, z: 0 } },
		{ width: 4, height: 2, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	const read = readTexture(device, texture, 0, 0, 8, 4);
	for (let y = 0; y < 2; y++) {
		for (let x = 0; x < 16; x++) {
			assert read[y * 256 + x] == bytes[4 + y * 256 + x];
			assert read[(y + 2) * 256 + 16 + x] == bytes[504 + y * 256 + x];
			assert read[y * 256 + 16 + x] == 0 && read[(y + 2) * 256 + x] == 0;
		}
	}
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "copyTextureToTexture copies mip 1 of one texture into array layer 1 of another at 2,2" {
	const device = openDevice();
	const mips = copyTexture(device, 8, 8, 1, 2, "rgba8unorm");
	const layers = copyTexture(device, 8, 8, 2, 1, "rgba8unorm");
	device.queue.writeTexture(
		{ texture: mips, mipLevel: 1 },
		texels(0, 255, 0, 16),
		{ offset: 0, bytesPerRow: 16, rowsPerImage: 4 },
		{ width: 4, height: 4, depthOrArrayLayers: 1 },
	);
	device.queue.writeTexture(
		{ texture: layers, origin: { x: 0, y: 0, z: 1 } },
		texels(255, 0, 0, 64),
		{ offset: 0, bytesPerRow: 32, rowsPerImage: 8 },
		{ width: 8, height: 8, depthOrArrayLayers: 1 },
	);
	const encoder = device.createCommandEncoder();
	encoder.copyTextureToTexture(
		{ texture: mips, mipLevel: 1 },
		{ texture: layers, origin: { x: 2, y: 2, z: 1 } },
		{ width: 4, height: 4, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	const read = readTexture(device, layers, 0, 1, 8, 8);
	assert texelAt(read, 256, 1, 1) == RED && texelAt(read, 256, 6, 6) == RED;
	assert texelAt(read, 256, 2, 2) == GREEN && texelAt(read, 256, 5, 5) == GREEN;
	assert texelAt(readTexture(device, layers, 0, 0, 8, 8), 256, 3, 3) == 0;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "rgba16float texels of 8 bytes round-trip through writeTexture and copyTextureToBuffer" {
	const device = openDevice();
	const texture = copyTexture(device, 4, 4, 1, 1, "rgba16float");
	let halves: Vec<uint16> = [];
	for (let i: int32 = 0; i < 64; i++) { halves.push((0x3c00 + i * 16) as uint16); }
	device.queue.writeTexture(
		{ texture: texture },
		halves,
		{ offset: 0, bytesPerRow: 32, rowsPerImage: 4 },
		{ width: 4, height: 4, depthOrArrayLayers: 1 },
	);
	const read = readTexture(device, texture, 0, 0, 4, 4);
	for (let y = 0; y < 4; y++) {
		for (let i = 0; i < 16; i++) {
			const half = halves[y * 16 + i];
			assert read[y * 256 + i * 2] == (half & 0xff) as uint8 && read[y * 256 + i * 2 + 1] == (half >> 8) as uint8;
		}
	}
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "one texture read, written and read again over three submits leaves the debug layer silent" {
	const device = openDevice();
	const texture = copyTexture(device, 4, 4, 1, 1, "rgba8unorm");
	const zeroed = readTexture(device, texture, 0, 0, 4, 4);
	for (let y = 0; y < 4; y++) {
		for (let x = 0; x < 16; x++) { assert zeroed[y * 256 + x] == 0; }
	}
	for (let round: int32 = 0; round < 2; round++) {
		const bytes = counting(64, round + 2);
		device.queue.writeTexture(
			{ texture: texture },
			bytes,
			{ offset: 0, bytesPerRow: 16, rowsPerImage: 4 },
			{ width: 4, height: 4, depthOrArrayLayers: 1 },
		);
		assert rowsMatch(readTexture(device, texture, 0, 0, 4, 4), bytes, 0, 16, 16, 4);
	}
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "copyTextureToTexture copies mip 1 into a region of mip 0" {
	const device = openDevice();
	const texture = copyTexture(device, 8, 8, 1, 2, "rgba8unorm");
	device.queue.writeTexture(
		{ texture: texture },
		texels(255, 0, 0, 64),
		{ offset: 0, bytesPerRow: 32, rowsPerImage: 8 },
		{ width: 8, height: 8, depthOrArrayLayers: 1 },
	);
	device.queue.writeTexture(
		{ texture: texture, mipLevel: 1 },
		texels(0, 255, 0, 16),
		{ offset: 0, bytesPerRow: 16, rowsPerImage: 4 },
		{ width: 4, height: 4, depthOrArrayLayers: 1 },
	);
	const destination = readbackBuffer(device, 256 * 8);
	const encoder = device.createCommandEncoder();
	encoder.copyTextureToTexture(
		{ texture: texture, mipLevel: 1 },
		{ texture: texture, mipLevel: 0, origin: { x: 2, y: 2, z: 0 } },
		{ width: 4, height: 4, depthOrArrayLayers: 1 },
	);
	encoder.copyTextureToBuffer(
		{ texture: texture },
		{ buffer: destination, offset: 0, bytesPerRow: 256, rowsPerImage: 8 },
		{ width: 8, height: 8, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	const read = readBack(destination);
	assert texelAt(read, 256, 1, 1) == RED;
	assert texelAt(read, 256, 2, 2) == GREEN;
	assert texelAt(read, 256, 5, 5) == GREEN;
	assert texelAt(read, 256, 6, 6) == RED;
	assert texelAt(read, 256, 2, 6) == RED;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "copyTextureToTexture copies array layer 0 into a region of array layer 1 of the same texture" {
	const device = openDevice();
	const texture = copyTexture(device, 8, 8, 2, 1, "rgba8unorm");
	device.queue.writeTexture(
		{ texture: texture },
		texels(0, 255, 0, 64),
		{ offset: 0, bytesPerRow: 32, rowsPerImage: 8 },
		{ width: 8, height: 8, depthOrArrayLayers: 1 },
	);
	device.queue.writeTexture(
		{ texture: texture, origin: { x: 0, y: 0, z: 1 } },
		texels(255, 0, 0, 64),
		{ offset: 0, bytesPerRow: 32, rowsPerImage: 8 },
		{ width: 8, height: 8, depthOrArrayLayers: 1 },
	);
	const encoder = device.createCommandEncoder();
	encoder.copyTextureToTexture(
		{ texture: texture },
		{ texture: texture, origin: { x: 2, y: 2, z: 1 } },
		{ width: 4, height: 4, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	const read = readTexture(device, texture, 0, 1, 8, 8);
	assert texelAt(read, 256, 1, 1) == RED;
	assert texelAt(read, 256, 2, 2) == GREEN;
	assert texelAt(read, 256, 5, 5) == GREEN;
	assert texelAt(read, 256, 6, 6) == RED;
	assert texelAt(read, 256, 2, 6) == RED;
	assert texelAt(readTexture(device, texture, 0, 0, 8, 8), 256, 6, 6) == GREEN;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a second sampler with the same descriptor reuses the first one's CPU descriptor, and a different one does not" {
	const device = openDevice();
	const texture = device.createTexture({
		label: "sampled",
		size: { width: 2, height: 2, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.TEXTURE_BINDING as int32) | (GPUTextureUsage.COPY_DST as int32),
		sampleCount: 1,
	});
	const view = texture.createView({ label: null });
	const nearest = device.createSampler({ label: "nearest", magFilter: "nearest", minFilter: "nearest" });
	const again = device.createSampler({ label: "again", magFilter: "nearest", minFilter: "nearest" });
	const linear = device.createSampler({ label: "linear", magFilter: "linear", minFilter: "linear" });
	assert viewDescriptor(view) != 0 && samplerDescriptor(nearest) != 0;
	assert samplerDescriptor(again) == samplerDescriptor(nearest) && samplerDescriptor(linear) != samplerDescriptor(nearest);
	assert debugLayerMessages() == 0;
	device.destroy();
}

function binding(group: int32, binding: int32, kind: GPUShaderBinding["kind"], visibility: int32, nativeSlot: int32): GPUShaderBinding {
	return { group: group, binding: binding, kind: kind, visibility: visibility, size: 0, nativeSlot: nativeSlot };
}

function twoUniformsAndATexture(): GPUShaderBinding[] {
	const both = (GPUShaderStage.VERTEX as int32) | (GPUShaderStage.FRAGMENT as int32);
	return [
		binding(0, 0, "uniform", both, 0),
		binding(0, 1, "uniform", GPUShaderStage.FRAGMENT as int32, 1),
		binding(1, 0, "texture", both, 0),
		binding(1, 1, "sampler", both, 1),
	];
}

test "a texture and sampler visible to both stages fill the vertex and the pixel tables with the same entries" {
	const layout = shaderLayout(twoUniformsAndATexture(), false);
	assert layout.uniforms.length == 2 && layout.tables.length == 4;
	let descriptor: GPUBindGroupDescriptor = { label: "resources", layout: { id: 0 } };
	descriptor.entries[0] = { binding: 1, sampler: { id: 3 } };
	descriptor.entries[1] = { binding: 0, textureView: { id: 5 } };
	const tables = tableEntries(layout, 1, descriptor);
	assert layout.tables[0].stage == (GPUShaderStage.VERTEX as int32) && !layout.tables[0].samplers && tables[0].entries[0] == 1;
	assert layout.tables[1].stage == (GPUShaderStage.VERTEX as int32) && layout.tables[1].samplers && tables[1].entries[0] == 0;
	assert layout.tables[2].stage == (GPUShaderStage.FRAGMENT as int32) && !layout.tables[2].samplers && tables[2].entries[0] == 1;
	assert layout.tables[3].stage == (GPUShaderStage.FRAGMENT as int32) && layout.tables[3].samplers && tables[3].entries[0] == 0;
}

test "the root signature for two uniform blocks and a texture with its sampler serializes" {
	const serialized = serializeRootSignature(shaderLayout(twoUniformsAndATexture(), false));
	assert serialized.ok && serialized.value.bytes > 0;
	dx12Release(serialized.value.blob);
}

test "a descriptor ring hands out consecutive ranges, refuses what is in flight and reuses what a completed serial frees" {
	let ring = newRing(8);
	assert allocate(ring, 3, 1) == 0 && allocate(ring, 3, 1) == 3;
	assert allocate(ring, 3, 2) == RING_FULL;
	assert allocate(ring, 2, 2) == 6;
	assert allocate(ring, 1, 3) == RING_FULL;
	reclaim(ring, 1);
	assert allocate(ring, 3, 3) == 0 && allocate(ring, 3, 3) == 3;
	assert allocate(ring, 1, 3) == RING_FULL;
	reclaim(ring, 3);
	assert ring.used == 0 && allocate(ring, 2, 4) == 6;
}

test "a range that does not fit before the end of a descriptor ring starts at the front, and the skipped tail stays counted until its serial completes" {
	let ring = newRing(8);
	assert allocate(ring, 5, 1) == 0;
	reclaim(ring, 1);
	assert allocate(ring, 4, 2) == 0 && ring.used == 7;
	assert allocate(ring, 2, 3) == RING_FULL;
	reclaim(ring, 2);
	assert ring.used == 0 && allocate(ring, 4, 3) == 4;
}

const VERTEX_HLSL = "float4 main(float2 position : TEXCOORD0) : SV_Position { return float4(position, 0.0, 1.0); }";
const FRAGMENT_HLSL = "cbuffer params : register(b0) { float4 color; };\nfloat4 main() : SV_Target0 { return color; }";
const GREEN_HLSL = "float4 main() : SV_Target0 { return float4(0.0, 1.0, 0.0, 1.0); }";
const TEXTURED_FRAGMENT_HLSL = "Texture2D tex : register(t0);\nSamplerState smp : register(s0);\nfloat4 main(float4 p : SV_Position) : SV_Target0 { return tex.Sample(smp, p.xy / 64.0); }";
const COLOURED_VERTEX_HLSL = "struct Out { float4 position : SV_Position; float4 color : TEXCOORD0; };\nOut main(float2 position : TEXCOORD0, float4 color : TEXCOORD1) { Out o; o.position = float4(position, 0.0, 1.0); o.color = color; return o; }";
const COLOURED_FRAGMENT_HLSL = "float4 main(float4 p : SV_Position, float4 color : TEXCOORD0) : SV_Target0 { return color; }";

@noinline function stopOnCompile(message: string): never {
	console.log(`webgpuD3d12Check: ${message}`);
	unreachable;
}

function dxbc(code: string, target: string): Vec<uint8> {
	let blob: uint64 = 0;
	let pointer: uint64 = 0;
	let size: uint64 = 0;
	if (dx12ShaderCompile(code, "main", target, blob, pointer, size) != DX12_OK) {
		stopOnCompile(`D3DCompile ${target} failed: ${(dx12CompileLog() as string)}`);
	}
	let bytes: Vec<uint8> = new Array(size as number);
	dx12MemoryRead(pointer, bytes[0], size);
	dx12Release(blob);
	return bytes;
}

function blobModule(label: string, vertex: string, fragment: string): GPUShaderModuleDescriptor {
	let descriptor: GPUShaderModuleDescriptor = {
		label: label,
		vertexCode: "",
		vertexEntryPoint: "",
		fragmentCode: "",
		fragmentEntryPoint: "",
		vertexBytecode: dxbc(vertex, "vs_5_0"),
		fragmentBytecode: dxbc(fragment, "ps_5_0"),
	};
	descriptor.attributes[0] = { location: 0, nativeName: null, semanticIndex: 0 };
	return descriptor;
}

function flatShader(device: GPUDevice): GPUShaderModule {
	let descriptor = blobModule("flat", VERTEX_HLSL, FRAGMENT_HLSL);
	descriptor.bindings.push({ group: 0, binding: 0, kind: "uniform", visibility: GPUShaderStage.FRAGMENT as int32, size: 16, nativeSlot: 0 });
	return device.createShaderModule(descriptor);
}

function flatDescriptor(module: GPUShaderModule, sampleCount: int32): GPURenderPipelineDescriptor {
	let descriptor: GPURenderPipelineDescriptor = { label: "flat" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 8;
	descriptor.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
	descriptor.multisample.count = sampleCount;
	return descriptor;
}

function flatPipeline(device: GPUDevice, module: GPUShaderModule, sampleCount: int32): GPURenderPipeline {
	return device.createRenderPipeline(flatDescriptor(module, sampleCount));
}

function colouredShader(device: GPUDevice): GPUShaderModule {
	let descriptor = blobModule("coloured", COLOURED_VERTEX_HLSL, COLOURED_FRAGMENT_HLSL);
	descriptor.attributes[1] = { location: 1, nativeName: null, semanticIndex: 1 };
	return device.createShaderModule(descriptor);
}

function readTarget(device: GPUDevice, target: GPUTexture): Vec<uint8> {
	return readTexture(device, target, 0, 0, SIZE, SIZE);
}

test "a pass that clears an rgba8 target reads back the clear colour" {
	const device = openDevice();
	const target = colourTarget(device, 1);
	const encoder = device.createCommandEncoder();
	encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 })).end();
	device.queue.submit(encoder.finish());
	const read = readTarget(device, target);
	assert texelAt(read, 256, 0, 0) == BLUE && texelAt(read, 256, 10, 10) == BLUE && texelAt(read, 256, SIZE - 1, SIZE - 1) == BLUE;
	assert debugLayerMessages() == 0;
	device.destroy();
}

function clearTo(device: GPUDevice, target: GPUTexture, red: int32): void {
	let pass = clearingPass(target.createView({ label: null }), { id: 0 });
	pass.colorAttachments[0].clearValue = { r: (red as float64) / 255.0, g: 0.0, b: 1.0, a: 1.0 };
	const encoder = device.createCommandEncoder();
	encoder.beginRenderPass(pass).end();
	device.queue.submit(encoder.finish());
}

function clearedTo(device: GPUDevice, target: GPUTexture, red: int32): boolean {
	return texelAt(readTarget(device, target), 256, SIZE - 1, SIZE - 1) == (((red as uint32) << 24) | 0x0000FFFF);
}

test "seventy render targets alive at once keep their views past the first 64, and a target made in a destroyed one's place clears its own" {
	const device = openDevice();
	let targets: Vec<GPUTexture> = [];
	for (let i: int32 = 0; i < 70; i++) {
		targets.push(colourTarget(device, 1));
		clearTo(device, targets[i], i);
	}
	assert clearedTo(device, targets[0], 0) && clearedTo(device, targets[63], 63) && clearedTo(device, targets[69], 69);
	targets[5].destroy();
	const replaced = colourTarget(device, 1);
	clearTo(device, replaced, 200);
	clearTo(device, targets[6], 201);
	assert clearedTo(device, replaced, 200) && clearedTo(device, targets[6], 201) && clearedTo(device, targets[0], 0);
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a depth32float clear to 0.5 reads back as 0.5 in every texel" {
	const device = openDevice();
	const depth = device.createTexture({
		label: "depth32",
		size: { width: 4, height: 4, depthOrArrayLayers: 1 },
		format: "depth32float",
		usage: (GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.COPY_SRC as int32),
		sampleCount: 1,
	});
	let pass: GPURenderPassDescriptor = { label: "depth" };
	pass.depthStencilAttachment = { view: depth.createView({ label: null }), depthClearValue: 0.5, depthLoadOp: "clear", depthStoreOp: "store" };
	const encoder = device.createCommandEncoder();
	encoder.beginRenderPass(pass).end();
	const floats = readbackBuffer(device, 1024);
	encoder.copyTextureToBuffer({ texture: depth }, { buffer: floats, offset: 0, bytesPerRow: 256, rowsPerImage: 4 }, { width: 4, height: 4, depthOrArrayLayers: 1 });
	device.queue.submit(encoder.finish());
	const bits = readBack(floats);
	assert bits[0] == 0 && bits[1] == 0 && bits[2] == 0 && bits[3] == 0x3F;
	assert bits[3 * 256 + 12] == 0 && bits[3 * 256 + 15] == 0x3F;
	assert debugLayerMessages() == 0;
	device.destroy();
}

function greenTriangle(device: GPUDevice, descriptor: GPUShaderModuleDescriptor): Vec<uint8> {
	return drawnTriangle(device, flatPipeline(device, device.createShaderModule(descriptor), 1));
}

function drawnTriangle(device: GPUDevice, pipeline: GPURenderPipeline): Vec<uint8> {
	const vertices = vertexBuffer(device, 24);
	const triangle: Vec<float32> = [-0.5, -0.5, 0.0, 0.5, 0.5, -0.5];
	device.queue.writeBuffer(vertices, 0, triangle);
	const target = colourTarget(device, 1);
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, vertices, 0);
	pass.draw(3, 1, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	return readTarget(device, target);
}

test "a triangle from DXBC with an empty layout draws its colour at the centre" {
	const device = openDevice();
	const read = greenTriangle(device, blobModule("green", VERTEX_HLSL, GREEN_HLSL));
	assert texelAt(read, 256, 0, 0) == BLUE && texelAt(read, 256, 32, 32) == GREEN;
	assert debugLayerMessages() == 0;
	device.destroy();
}

const RED_HLSL = "float4 main() : SV_Target { return float4(1, 0, 0, 1); }";

test "a pipeline asked for is compiled on another thread and handed to the one made with its ticket" {
	const device = openDevice();
	const green = flatDescriptor(device.createShaderModule(blobModule("green", VERTEX_HLSL, GREEN_HLSL)), 1);
	const red = flatDescriptor(device.createShaderModule(blobModule("red", VERTEX_HLSL, RED_HLSL)), 1);
	const greenTicket: int32 = device.askRenderPipeline(green);
	const redTicket: int32 = device.askRenderPipeline(red);
	device.startAskedPipelines();
	assert greenTicket > 0 && redTicket > greenTicket;
	let turns: int32 = 0;
	while (device.renderPipelineWaits(greenTicket) || device.renderPipelineWaits(redTicket)) {
		turns++;
		assert turns < 2000;
		await sleepAsync(1);
	}
	const kept = drawnTriangle(device, device.createRenderPipeline({ ...green, asked: greenTicket }));
	assert texelAt(kept, 256, 32, 32) == GREEN;
	const taken = drawnTriangle(device, device.createRenderPipeline({ ...green, asked: greenTicket }));
	assert texelAt(taken, 256, 32, 32) == GREEN;
	const other = drawnTriangle(device, device.createRenderPipeline({ ...green, asked: redTicket }));
	assert texelAt(other, 256, 32, 32) != GREEN && texelAt(other, 256, 0, 0) == BLUE;
	const _untaken: int32 = device.askRenderPipeline(red);
	device.startAskedPipelines();
	const _waiting: int32 = device.askRenderPipeline(green);
	assert debugLayerMessages() == 0;
	device.destroy();
	const next = openDevice();
	assert texelAt(greenTriangle(next, blobModule("green", VERTEX_HLSL, GREEN_HLSL)), 256, 32, 32) == GREEN;
	next.destroy();
}

test "a module from HLSL text draws, and a stage without DXBC beside one with it still compiles its text" {
	const device = openDevice();
	let text: GPUShaderModuleDescriptor = {
		label: "text",
		vertexCode: VERTEX_HLSL,
		vertexEntryPoint: "",
		fragmentCode: GREEN_HLSL,
		fragmentEntryPoint: "",
	};
	text.attributes[0] = { location: 0, nativeName: null, semanticIndex: 0 };
	const fromText = greenTriangle(device, text);
	assert texelAt(fromText, 256, 0, 0) == BLUE && texelAt(fromText, 256, 32, 32) == GREEN;
	let mixed: GPUShaderModuleDescriptor = {
		label: "mixed",
		vertexCode: "",
		vertexEntryPoint: "",
		fragmentCode: GREEN_HLSL,
		fragmentEntryPoint: "",
		vertexBytecode: dxbc(VERTEX_HLSL, "vs_5_0"),
	};
	mixed.attributes[0] = { location: 0, nativeName: null, semanticIndex: 0 };
	assert texelAt(greenTriangle(device, mixed), 256, 32, 32) == GREEN;
	assert debugLayerMessages() == 0;
	device.destroy();
}

const DOUBLE_HLSL = "RWStructuredBuffer<uint> data : register(u0);\n[numthreads(4, 1, 1)] void main(uint3 id : SV_DispatchThreadID) { data[id.x] = data[id.x] * 2; }";

test "a compute module from HLSL text compiles its cs_5_0 stage" {
	const device = openDevice();
	let descriptor: GPUShaderModuleDescriptor = { label: "compute", computeCode: DOUBLE_HLSL, computeEntryPoint: "" };
	descriptor.bindings.push({ group: 1, binding: 0, kind: "storage-buffer", visibility: GPUShaderStage.COMPUTE as int32, bufferType: "storage", size: 4, nativeSlot: 0 });
	device.createShaderModule(descriptor);
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "two draws with group 0 at dynamic offsets 0 and 256 take two colours" {
	const device = openDevice();
	const pipeline = flatPipeline(device, flatShader(device), 1);
	const group = uniformGroup(device, pipeline, colourUniforms(device));
	const vertices = vertexBuffer(device, 48);
	const triangles: Vec<float32> = [-0.9, -0.5, -0.5, 0.5, -0.1, -0.5, 0.1, -0.5, 0.5, 0.5, 0.9, -0.5];
	device.queue.writeBuffer(vertices, 0, triangles);
	const target = colourTarget(device, 1);
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, vertices, 0);
	const red: Vec<uint32> = [0];
	const green: Vec<uint32> = [256];
	pass.setBindGroup(0, group, red);
	pass.draw(3, 1, 0, 0);
	pass.setBindGroup(0, group, green);
	pass.draw(3, 1, 3, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	const read = readTarget(device, target);
	assert texelAt(read, 256, 16, 36) == RED && texelAt(read, 256, 48, 36) == GREEN && texelAt(read, 256, 2, 2) == BLUE;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a full-target quad samples a 2x2 texture through group 1 with a nearest sampler" {
	const device = openDevice();
	let descriptor = blobModule("textured", VERTEX_HLSL, TEXTURED_FRAGMENT_HLSL);
	descriptor.bindings.push({ group: 1, binding: 0, kind: "texture", visibility: GPUShaderStage.FRAGMENT as int32, size: 0, nativeSlot: 0 });
	descriptor.bindings.push({ group: 1, binding: 32, kind: "sampler", visibility: GPUShaderStage.FRAGMENT as int32, size: 0, nativeSlot: 0 });
	const pipeline = flatPipeline(device, device.createShaderModule(descriptor), 1);
	const texture = device.createTexture({
		label: "sampled",
		size: { width: 2, height: 2, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.TEXTURE_BINDING as int32) | (GPUTextureUsage.COPY_DST as int32),
		sampleCount: 1,
	});
	const quadrants: Vec<uint8> = [255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 0, 0, 255];
	device.queue.writeTexture({ texture: texture }, quadrants, { offset: 0, bytesPerRow: 8, rowsPerImage: 2 }, { width: 2, height: 2, depthOrArrayLayers: 1 });
	let groupDescriptor: GPUBindGroupDescriptor = { label: "resources", layout: pipeline.getBindGroupLayout(1) };
	groupDescriptor.entries[0] = { binding: 0, textureView: texture.createView({ label: null }) };
	groupDescriptor.entries[1] = { binding: 32, sampler: device.createSampler({ label: "nearest", magFilter: "nearest", minFilter: "nearest" }) };
	const group = device.createBindGroup(groupDescriptor);
	const vertices = vertexBuffer(device, 48);
	const quad: Vec<float32> = [-1.0, -1.0, -1.0, 1.0, 1.0, 1.0, -1.0, -1.0, 1.0, 1.0, 1.0, -1.0];
	device.queue.writeBuffer(vertices, 0, quad);
	const target = colourTarget(device, 1);
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, vertices, 0);
	const noOffsets: Vec<uint32> = [];
	pass.setBindGroup(1, group, noOffsets);
	pass.draw(6, 1, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	const read = readTarget(device, target);
	assert texelAt(read, 256, 16, 16) == RED && texelAt(read, 256, 48, 16) == GREEN;
	assert texelAt(read, 256, 16, 48) == BLUE && texelAt(read, 256, 48, 48) == RED;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "an indexed uint16 quad draws from a vertex buffer at offset 64" {
	const device = openDevice();
	const pipeline = flatPipeline(device, flatShader(device), 1);
	const group = uniformGroup(device, pipeline, colourUniforms(device));
	const vertices = vertexBuffer(device, 128);
	const junk: Vec<float32> = [9.0, 9.0, 9.0, 9.0];
	const quad: Vec<float32> = [-0.5, -0.5, -0.5, 0.5, 0.5, 0.5, 0.5, -0.5];
	device.queue.writeBuffer(vertices, 0, junk);
	device.queue.writeBuffer(vertices, 64, quad);
	const indices = device.createBuffer({
		label: "indices",
		size: 12,
		usage: (GPUBufferUsage.INDEX as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	const order: Vec<uint16> = [0, 1, 2, 0, 2, 3];
	device.queue.writeBuffer(indices, 0, order);
	const target = colourTarget(device, 1);
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, vertices, 64);
	pass.setIndexBuffer(indices, "uint16", 0);
	const offsets: Vec<uint32> = [0];
	pass.setBindGroup(0, group, offsets);
	pass.drawIndexed(6, 1, 0, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	const read = readTarget(device, target);
	assert texelAt(read, 256, 4, 4) == BLUE && texelAt(read, 256, 20, 20) == RED;
	assert texelAt(read, 256, 44, 44) == RED && texelAt(read, 256, 60, 32) == BLUE;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "an indexed draw of two instances leaves the colour of the second instance on top" {
	const device = openDevice();
	const module = colouredShader(device);
	let descriptor: GPURenderPipelineDescriptor = { label: "instanced" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 8;
	descriptor.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
	descriptor.vertex.buffers[1].arrayStride = 4;
	descriptor.vertex.buffers[1].stepMode = "instance";
	descriptor.vertex.buffers[1].attributes[0] = { format: "unorm8x4", offset: 0, shaderLocation: 1 };
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
	const pipeline = device.createRenderPipeline(descriptor);
	const positions = vertexBuffer(device, 24);
	const triangle: Vec<float32> = [-0.5, -0.5, 0.0, 0.5, 0.5, -0.5];
	device.queue.writeBuffer(positions, 0, triangle);
	const colours = vertexBuffer(device, 8);
	const perInstance: Vec<uint8> = [255, 0, 0, 255, 0, 255, 0, 255];
	device.queue.writeBuffer(colours, 0, perInstance);
	const indices = device.createBuffer({
		label: "indices",
		size: 8,
		usage: (GPUBufferUsage.INDEX as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	const order: Vec<uint16> = [0, 1, 2, 0];
	device.queue.writeBuffer(indices, 0, order);
	const target = colourTarget(device, 1);
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, positions, 0);
	pass.setVertexBuffer(1, colours, 0);
	pass.setIndexBuffer(indices, "uint16", 0);
	pass.drawIndexed(3, 2, 0, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	const read = readTarget(device, target);
	assert texelAt(read, 256, 32, 32) == GREEN && texelAt(read, 256, 2, 2) == BLUE;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "two indexed indirect records in one call honour firstIndex, baseVertex and firstInstance" {
	const device = openDevice();
	const target = colourTarget(device, 1);
	drawIndirectRows(device, colouredShader(device), target);
	const read = readTarget(device, target);
	assert texelAt(read, 256, 2, 32) == GREEN && texelAt(read, 256, 61, 32) == RED && texelAt(read, 256, 32, 32) == BLUE;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a 4x multisampled triangle resolves into its single-sample resolve target" {
	const device = openDevice();
	const pipeline = flatPipeline(device, flatShader(device), 4);
	const group = uniformGroup(device, pipeline, colourUniforms(device));
	const vertices = vertexBuffer(device, 24);
	const triangle: Vec<float32> = [-0.5, -0.5, 0.0, 0.5, 0.5, -0.5];
	device.queue.writeBuffer(vertices, 0, triangle);
	const multisampled = colourTarget(device, 4);
	const resolved = colourTarget(device, 1);
	const resolveView: GPUTextureView = resolved.createView({ label: null });
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(multisampled.createView({ label: null }), resolveView));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, vertices, 0);
	const offsets: Vec<uint32> = [0];
	pass.setBindGroup(0, group, offsets);
	pass.draw(3, 1, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	const read = readTarget(device, resolved);
	assert texelAt(read, 256, 0, 0) == BLUE && texelAt(read, 256, 32, 32) == RED;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "vsync presents 2 buffers at interval 1 and immediate at interval 0, tearing only where the factory allows it" {
	const vsync = planPresent(PRESENT_MODE_VSYNC, true);
	assert vsync.bufferCount == 2 && vsync.interval == 1 && vsync.presentFlags == 0 && vsync.swapFlags == 0x40;
	const tearing = planPresent(PRESENT_MODE_IMMEDIATE, true);
	assert tearing.bufferCount == 2 && tearing.interval == 0 && tearing.presentFlags == 0x200 && tearing.swapFlags == 0x840;
	const withoutTearing = planPresent(PRESENT_MODE_IMMEDIATE, false);
	assert withoutTearing.interval == 0 && withoutTearing.presentFlags == 0 && withoutTearing.swapFlags == 0x40;
}

test "a present inside a modal size loop does not wait, and any other keeps the plan's interval and flags" {
	const plan = planPresent(PRESENT_MODE_IMMEDIATE, true);
	const modal = presentCall(plan, true);
	assert modal.interval == 0 && modal.flags == 0x8;
	const normal = presentCall(planPresent(PRESENT_MODE_VSYNC, false), false);
	assert normal.interval == 1 && normal.flags == 0;
}

test "a flip swapchain takes bgra8 and rgba8 unorm, rgb10a2 and rgba16float, and refuses an sRGB format" {
	assert flipFormat(87) && flipFormat(28) && flipFormat(24) && flipFormat(10);
	assert !flipFormat(91) && !flipFormat(29);
}

function computeModule(device: GPUDevice, code: string, kind: string): GPUShaderModule {
	let descriptor: GPUShaderModuleDescriptor = { label: "compute", computeCode: code, computeEntryPoint: "" };
	if (kind == "storage-buffer") {
		descriptor.bindings.push({ group: 1, binding: 0, kind: "storage-buffer", visibility: GPUShaderStage.COMPUTE as int32, bufferType: "storage", size: 4, nativeSlot: 0 });
	} else {
		descriptor.bindings.push({
			group: 1,
			binding: 0,
			kind: "storage-texture",
			visibility: GPUShaderStage.COMPUTE as int32,
			storageAccess: "write-only",
			storageFormat: "r32uint",
			nativeSlot: 0,
		});
	}
	return device.createShaderModule(descriptor);
}

function storageGroup(device: GPUDevice, pipeline: GPUComputePipeline, entry: GPUBindGroupEntry): GPUBindGroup {
	let descriptor: GPUBindGroupDescriptor = { label: "storage", layout: pipeline.getBindGroupLayout(1) };
	descriptor.entries[0] = entry;
	return device.createBindGroup(descriptor);
}

function dispatchTimes(device: GPUDevice, module: GPUShaderModule, entry: GPUBindGroupEntry, times: int32): void {
	const pipeline = device.createComputePipeline({ label: "compute", compute: { module: module, entryPoint: "" } });
	const group = storageGroup(device, pipeline, entry);
	const noOffsets: Vec<uint32> = [];
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginComputePass({ label: null });
	pass.setPipeline(pipeline);
	pass.setBindGroup(1, group, noOffsets);
	for (let i: int32 = 0; i < times; i++) { pass.dispatchWorkgroups(1, 1, 1); }
	pass.end();
	device.queue.submit(encoder.finish());
}

function storageBuffer(device: GPUDevice, values: Vec<uint32>): GPUBuffer {
	const storage = device.createBuffer({
		label: "storage",
		size: 16,
		usage: (GPUBufferUsage.STORAGE as int32) | (GPUBufferUsage.COPY_DST as int32) | (GPUBufferUsage.COPY_SRC as int32),
	});
	device.queue.writeBuffer(storage, 0, values);
	return storage;
}

function readStorage(device: GPUDevice, storage: GPUBuffer): Vec<uint8> {
	const readback = readbackBuffer(device, 16);
	copyAndSubmit(device, storage, 0, readback, 0, 16);
	return readBack(readback);
}

test "a compute pass doubles a storage buffer, directly and through an indirect dispatch" {
	const device = openDevice();
	const module = computeModule(device, DOUBLE_HLSL, "storage-buffer");
	const values: Vec<uint32> = [1, 2, 3, 40000];
	const storage = storageBuffer(device, values);
	dispatchTimes(device, module, { binding: 0, buffer: storage }, 1);
	let read = readStorage(device, storage);
	assert read[0] == 2 && read[4] == 4 && read[8] == 6;
	assert read[12] == 0x80 && read[13] == 0x38;

	const pipeline = device.createComputePipeline({ label: "indirect", compute: { module: module, entryPoint: "" } });
	const group = storageGroup(device, pipeline, { binding: 0, buffer: storage });
	const arguments = device.createBuffer({
		label: "arguments",
		size: 12,
		usage: (GPUBufferUsage.INDIRECT as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	const counts: Vec<uint32> = [1, 1, 1];
	device.queue.writeBuffer(arguments, 0, counts);
	const noOffsets: Vec<uint32> = [];
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginComputePass({ label: null });
	pass.setPipeline(pipeline);
	pass.setBindGroup(1, group, noOffsets);
	pass.dispatchWorkgroupsIndirect(arguments, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	read = readStorage(device, storage);
	assert read[0] == 4 && read[4] == 8 && read[8] == 12;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "three dispatches in one pass on one storage buffer each see the last one's writes" {
	const device = openDevice();
	const values: Vec<uint32> = [1, 2, 3, 4];
	const storage = storageBuffer(device, values);
	dispatchTimes(device, computeModule(device, DOUBLE_HLSL, "storage-buffer"), { binding: 0, buffer: storage }, 3);
	const read = readStorage(device, storage);
	assert read[0] == 8 && read[4] == 16 && read[8] == 24 && read[12] == 32;
	assert debugLayerMessages() == 0;
	device.destroy();
}

const FILL_HLSL = "RWTexture2D<uint> image : register(u0);\n[numthreads(4, 4, 1)] void main(uint3 id : SV_DispatchThreadID) { image[id.xy] = id.x + id.y * 10; }";

test "a compute pass writes a storage texture that copies back" {
	const device = openDevice();
	const texture = device.createTexture({
		label: "image",
		size: { width: 4, height: 4, depthOrArrayLayers: 1 },
		format: "r32uint",
		usage: (GPUTextureUsage.STORAGE_BINDING as int32) | (GPUTextureUsage.COPY_SRC as int32),
		sampleCount: 1,
	});
	dispatchTimes(device, computeModule(device, FILL_HLSL, "storage-texture"), { binding: 0, textureView: texture.createView({ label: null }) }, 1);
	const read = readTexture(device, texture, 0, 0, 4, 4);
	assert read[0] == 0 && read[4] == 1 && read[12] == 3;
	assert read[256] == 10 && read[3 * 256 + 3 * 4] == 33;
	assert debugLayerMessages() == 0;
	device.destroy();
}

const LOAD_UINT_HLSL = "Texture2D<uint4> src : register(t0);\nRWStructuredBuffer<uint4> dst : register(u0);\n[numthreads(4, 2, 1)] void main(uint3 id : SV_DispatchThreadID) { dst[id.y * 4 + id.x] = src.Load(int3(id.xy, 0)); }";
const LOAD_FLOAT_HLSL = "Texture2D<float4> src : register(t0);\nRWStructuredBuffer<uint4> dst : register(u0);\n[numthreads(4, 2, 1)] void main(uint3 id : SV_DispatchThreadID) { dst[id.y * 4 + id.x] = asuint(src.Load(int3(id.xy, 0))); }";

function u32At(bytes: Vec<uint8>, index: int32): uint32 {
	const at = index * 4;
	return (bytes[at] as uint32) | ((bytes[at + 1] as uint32) << 8) | ((bytes[at + 2] as uint32) << 16) | ((bytes[at + 3] as uint32) << 24);
}

function loadTexels<T>(device: GPUDevice, format: GPUTextureFormat, hlsl: string, sampleType: GPUTextureSampleType, values: Vec<T>): Vec<uint8> {
	let descriptor: GPUShaderModuleDescriptor = { label: "load", computeCode: hlsl, computeEntryPoint: "" };
	descriptor.bindings.push({ group: 1, binding: 0, kind: "texture", visibility: GPUShaderStage.COMPUTE as int32, sampleType: sampleType, nativeSlot: 0 });
	descriptor.bindings.push({ group: 1, binding: 1, kind: "storage-buffer", visibility: GPUShaderStage.COMPUTE as int32, bufferType: "storage", size: 16, nativeSlot: 0 });
	const module = device.createShaderModule(descriptor);
	const texture = device.createTexture({
		label: "data",
		size: { width: 4, height: 2, depthOrArrayLayers: 1 },
		format: format,
		usage: (GPUTextureUsage.TEXTURE_BINDING as int32) | (GPUTextureUsage.COPY_DST as int32),
		sampleCount: 1,
	});
	device.queue.writeTexture({ texture: texture }, values, { offset: 0, bytesPerRow: 64, rowsPerImage: 2 }, { width: 4, height: 2, depthOrArrayLayers: 1 });
	const storage = device.createBuffer({
		label: "out",
		size: 128,
		usage: (GPUBufferUsage.STORAGE as int32) | (GPUBufferUsage.COPY_SRC as int32),
	});
	const pipeline = device.createComputePipeline({ label: "load", compute: { module: module, entryPoint: "" } });
	let group: GPUBindGroupDescriptor = { label: "load", layout: pipeline.getBindGroupLayout(1) };
	group.entries[0] = { binding: 0, textureView: texture.createView({ label: null }) };
	group.entries[1] = { binding: 1, buffer: storage };
	const noOffsets: Vec<uint32> = [];
	const readback = readbackBuffer(device, 128);
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginComputePass({ label: null });
	pass.setPipeline(pipeline);
	pass.setBindGroup(1, device.createBindGroup(group), noOffsets);
	pass.dispatchWorkgroups(1, 1, 1);
	pass.end();
	encoder.copyBufferToBuffer(storage, 0, readback, 0, 128);
	device.queue.submit(encoder.finish());
	return readBack(readback);
}

test "an rgba32uint texture written by writeTexture loads exactly through a uint binding" {
	const device = openDevice();
	let values: Vec<uint32> = new Array(32);
	for (let i = 0; i < 32; i++) { values[i] = 16777217 + (i as uint32); }
	values[5] = 4294967295;
	values[31] = 2147483648;
	const read = loadTexels(device, "rgba32uint", LOAD_UINT_HLSL, "uint", values);
	for (let i = 0; i < 32; i++) { assert u32At(read, i) == values[i]; }
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "an rgba32float texture loads bit-exact through an unfilterable-float binding" {
	const device = openDevice();
	const patterns: Vec<uint32> = [0x3F800000, 0x40200000, 0xC0000000, 0x3DCCCCCD];
	const floats: Vec<float32> = [1.0, 2.5, -2.0, 0.1];
	let values: Vec<float32> = new Array(32);
	for (let i = 0; i < 32; i++) { values[i] = floats[i % 4]; }
	const read = loadTexels(device, "rgba32float", LOAD_FLOAT_HLSL, "unfilterable-float", values);
	for (let i = 0; i < 32; i++) { assert u32At(read, i) == patterns[i % 4]; }
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "two timestamps around a render pass and around a compute pass resolve to non-decreasing nanoseconds" {
	const device = openDevice();
	assert device.features().has("timestamp-query");
	const set = device.createQuerySet({ label: "timing", type: "timestamp", count: 4 });
	const pipeline = flatPipeline(device, flatShader(device), 1);
	const target = colourTarget(device, 1);
	let descriptor = clearingPass(target.createView({ label: null }), { id: 0 });
	descriptor.timestampWrites = { querySet: set, beginningOfPassWriteIndex: 0, endOfPassWriteIndex: 1 };
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(descriptor);
	drawTriangleIn(device, pipeline, pass);
	pass.end();
	const storage = device.createBuffer({ label: "storage", size: 16, usage: GPUBufferUsage.STORAGE as int32 });
	const computePipeline = device.createComputePipeline({ label: "compute", compute: { module: computeModule(device, DOUBLE_HLSL, "storage-buffer"), entryPoint: "" } });
	const noOffsets: Vec<uint32> = [];
	const compute = encoder.beginComputePass({
		label: "timed compute",
		timestampWrites: { querySet: set, beginningOfPassWriteIndex: 2, endOfPassWriteIndex: GPU_NO_QUERY_INDEX },
	});
	compute.setPipeline(computePipeline);
	compute.setBindGroup(1, storageGroup(device, computePipeline, { binding: 0, buffer: storage }), noOffsets);
	compute.dispatchWorkgroups(1, 1, 1);
	compute.end();
	const resolved = resolveBuffer(device, 24);
	encoder.resolveQuerySet(set, 0, 3, resolved, 0);
	device.queue.submit(encoder.finish());
	const times = readCounters(device, resolved, 3);
	assert times[0] > 0;
	assert times[1] >= times[0];
	assert times[2] >= times[1];
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "an occlusion query counts samples over a drawn triangle and none over an empty pass" {
	const device = openDevice();
	const set = device.createQuerySet({ label: "occlusion", type: "occlusion", count: 2 });
	const pipeline = flatPipeline(device, flatShader(device), 1);
	const target = colourTarget(device, 1);
	let descriptor = clearingPass(target.createView({ label: null }), { id: 0 });
	descriptor.occlusionQuerySet = set;
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(descriptor);
	pass.beginOcclusionQuery(0);
	drawTriangleIn(device, pipeline, pass);
	pass.endOcclusionQuery();
	pass.beginOcclusionQuery(1);
	pass.endOcclusionQuery();
	pass.end();
	const resolved = resolveBuffer(device, 512);
	encoder.resolveQuerySet(set, 0, 2, resolved, 256);
	encoder.resolveQuerySet(set, 0, 1, resolved, 0);
	device.queue.submit(encoder.finish());
	const counts = readCounters(device, resolved, 34);
	assert counts[0] > 0 && counts[32] == counts[0];
	assert counts[33] == 0;
	assert debugLayerMessages() == 0;
	device.destroy();
}

function drawTriangleAt(device: GPUDevice, dynamicOffset: uint32, entryOffset: int64): Vec<uint8> {
	const pipeline = flatPipeline(device, flatShader(device), 1);
	const group = uniformGroupAt(device, pipeline, colourUniforms(device), entryOffset);
	const vertices = vertexBuffer(device, 24);
	const triangle: Vec<float32> = [-0.5, -0.5, 0.0, 0.5, 0.5, -0.5];
	device.queue.writeBuffer(vertices, 0, triangle);
	const target = colourTarget(device, 1);
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, vertices, 0);
	const offsets: Vec<uint32> = [dynamicOffset];
	pass.setBindGroup(0, group, offsets);
	pass.draw(3, 1, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	return readTarget(device, target);
}

test "a draw and its readback advance the frame index once per submit and leave what they made alive" {
	const device = openDevice();
	assert device.frameIndex() == 1;
	const read = drawTriangleAt(device, 256, 0);
	assert device.frameIndex() == 3;
	assert texelAt(read, 256, 0, 0) == BLUE && texelAt(read, 256, 32, 32) == GREEN && texelAt(read, 256, 63, 63) == BLUE;
	const live = device.liveCounts();
	assert live.buffers == 3 && live.textures == 1 && live.views == 1 && live.shaderModules == 1 && live.pipelines == 1;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a bind group entry offset selects the second uniform block" {
	const device = openDevice();
	const read = drawTriangleAt(device, 0, 256);
	assert texelAt(read, 256, 32, 32) == GREEN && texelAt(read, 256, 0, 0) == BLUE;
	assert debugLayerMessages() == 0;
	device.destroy();
}

function stripPipeline(device: GPUDevice, module: GPUShaderModule, topology: GPUPrimitiveTopology): GPURenderPipeline {
	let descriptor: GPURenderPipelineDescriptor = { label: "strip" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 8;
	descriptor.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
	descriptor.primitive.topology = topology;
	return device.createRenderPipeline(descriptor);
}

function drawStrip(device: GPUDevice, topology: GPUPrimitiveTopology, points: Vec<float32>, count: int32, colourOffset: uint32, viewportWidth: float32): Vec<uint8> {
	const pipeline = stripPipeline(device, flatShader(device), topology);
	const group = uniformGroup(device, pipeline, colourUniforms(device));
	const vertices = vertexBuffer(device, 64);
	device.queue.writeBuffer(vertices, 0, points);
	const target = colourTarget(device, 1);
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 }));
	if (viewportWidth > 0) { pass.setViewport(0, 0, viewportWidth, SIZE, 0, 1); }
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, vertices, 0);
	const offsets: Vec<uint32> = [colourOffset];
	pass.setBindGroup(0, group, offsets);
	pass.draw(count, 1, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	return readTarget(device, target);
}

test "setViewport confines a full-target triangle strip to the left half" {
	const device = openDevice();
	const full: Vec<float32> = [-1.0, -1.0, -1.0, 1.0, 1.0, -1.0, 1.0, 1.0];
	const left = drawStrip(device, "triangle-strip", full, 4, 256, 32.0);
	assert texelAt(left, 256, 16, 32) == GREEN && texelAt(left, 256, 2, 2) == GREEN;
	assert texelAt(left, 256, 48, 32) == BLUE && texelAt(left, 256, 62, 62) == BLUE;
	assert texelAt(drawStrip(device, "triangle-strip", full, 4, 256, 0.0), 256, 48, 32) == GREEN;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a line-list draws a horizontal line and a triangle-strip fills a quad" {
	const device = openDevice();
	const line: Vec<float32> = [-1.0, -0.51, 1.0, -0.51];
	const lined = drawStrip(device, "line-list", line, 2, 0, 0.0);
	assert texelAt(lined, 256, 32, 48) == RED && texelAt(lined, 256, 32, 40) == BLUE && texelAt(lined, 256, 32, 56) == BLUE;
	const strip: Vec<float32> = [-0.5, -0.5, -0.5, 0.5, 0.5, -0.5, 0.5, 0.5];
	const quad = drawStrip(device, "triangle-strip", strip, 4, 0, 0.0);
	assert texelAt(quad, 256, 32, 32) == RED && texelAt(quad, 256, 20, 44) == RED && texelAt(quad, 256, 4, 4) == BLUE;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a unorm8x4 vertex colour from a second vertex buffer reaches the fragment shader" {
	const device = openDevice();
	const module = colouredShader(device);
	let descriptor: GPURenderPipelineDescriptor = { label: "coloured" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 8;
	descriptor.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
	descriptor.vertex.buffers[1].arrayStride = 4;
	descriptor.vertex.buffers[1].attributes[0] = { format: "unorm8x4", offset: 0, shaderLocation: 1 };
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
	const pipeline = device.createRenderPipeline(descriptor);
	const positions = vertexBuffer(device, 24);
	const triangle: Vec<float32> = [-0.5, -0.5, 0.0, 0.5, 0.5, -0.5];
	device.queue.writeBuffer(positions, 0, triangle);
	const colours = vertexBuffer(device, 12);
	const green: Vec<uint8> = [0, 255, 0, 255, 0, 255, 0, 255, 0, 255, 0, 255];
	device.queue.writeBuffer(colours, 0, green);
	const target = colourTarget(device, 1);
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, positions, 0);
	pass.setVertexBuffer(1, colours, 0);
	pass.draw(3, 1, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	const read = readTarget(device, target);
	assert texelAt(read, 256, 32, 32) == GREEN && texelAt(read, 256, 2, 2) == BLUE;
	assert debugLayerMessages() == 0;
	device.destroy();
}

function stencilPipeline(device: GPUDevice, module: GPUShaderModule, compare: GPUCompareFunction, passOp: GPUStencilOperation): GPURenderPipeline {
	let descriptor: GPURenderPipelineDescriptor = { label: "stencil" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 8;
	descriptor.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
	descriptor.primitive.topology = "triangle-strip";
	descriptor.depthStencil.format = "depth24plus-stencil8";
	descriptor.depthStencil.depthCompare = "always";
	descriptor.depthStencil.stencilFront = { compare: compare, passOp: passOp };
	descriptor.depthStencil.stencilBack = { compare: compare, passOp: passOp };
	return device.createRenderPipeline(descriptor);
}

test "a stencil write at reference 1 masks a later equal-test draw to the left half" {
	const device = openDevice();
	const module = flatShader(device);
	const writer = stencilPipeline(device, module, "always", "replace");
	const tester = stencilPipeline(device, module, "equal", "keep");
	const uniforms = colourUniforms(device);
	const vertices = vertexBuffer(device, 64);
	const left: Vec<float32> = [-1.0, -1.0, -1.0, 1.0, 0.0, -1.0, 0.0, 1.0];
	const full: Vec<float32> = [-1.0, -1.0, -1.0, 1.0, 1.0, -1.0, 1.0, 1.0];
	device.queue.writeBuffer(vertices, 0, left);
	device.queue.writeBuffer(vertices, 32, full);
	const target = colourTarget(device, 1);
	const depth = device.createTexture({
		label: "depth stencil",
		size: { width: SIZE, height: SIZE, depthOrArrayLayers: 1 },
		format: "depth24plus-stencil8",
		usage: GPUTextureUsage.RENDER_ATTACHMENT as int32,
		sampleCount: 1,
	});
	let descriptor = clearingPass(target.createView({ label: null }), { id: 0 });
	descriptor.depthStencilAttachment = {
		view: depth.createView({ label: null }),
		depthClearValue: 1.0,
		depthLoadOp: "clear",
		depthStoreOp: "store",
		stencilClearValue: 0,
		stencilLoadOp: "clear",
		stencilStoreOp: "discard",
	};
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(descriptor);
	const red: Vec<uint32> = [0];
	const green: Vec<uint32> = [256];
	pass.setStencilReference(1);
	pass.setPipeline(writer);
	pass.setVertexBuffer(0, vertices, 0);
	pass.setBindGroup(0, uniformGroup(device, writer, uniforms), red);
	pass.draw(4, 1, 0, 0);
	pass.setPipeline(tester);
	pass.setVertexBuffer(0, vertices, 32);
	pass.setBindGroup(0, uniformGroup(device, tester, uniforms), green);
	pass.draw(4, 1, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	const read = readTarget(device, target);
	assert texelAt(read, 256, 16, 32) == GREEN && texelAt(read, 256, 48, 32) == BLUE;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a stencil cleared to 1 and stored is loaded by the next pass while that pass clears its depth" {
	const device = openDevice();
	const target = colourTarget(device, 1);
	drawOverLoadedStencil(device, stencilPipeline(device, flatShader(device), "equal", "keep"), target);
	const read = readTarget(device, target);
	assert texelAt(read, 256, 0, 0) == GREEN && texelAt(read, 256, 63, 63) == GREEN;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a colour target with writeMask 0 keeps its clear colour where an omitted mask takes the triangle" {
	const device = openDevice();
	const target = colourTarget(device, 1);
	drawMaskedTriangle(device, flatShader(device), 0, target);
	assert texelAt(readTarget(device, target), 256, 32, 32) == BLUE;
	drawMaskedTriangle(device, flatShader(device), null, target);
	assert texelAt(readTarget(device, target), 256, 32, 32) == RED;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a pipeline with depth bias, slope scale and clamp creates" {
	const device = openDevice();
	const module = flatShader(device);
	let descriptor: GPURenderPipelineDescriptor = { label: "bias" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 8;
	descriptor.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
	descriptor.depthStencil.format = "depth32float";
	descriptor.depthStencil.depthWriteEnabled = true;
	descriptor.depthStencil.depthCompare = "less";
	descriptor.depthStencil.depthBias = 2;
	descriptor.depthStencil.depthBiasSlopeScale = 1.5;
	descriptor.depthStencil.depthBiasClamp = 0.1;
	const pipeline = device.createRenderPipeline(descriptor);
	assert pipeline.id != 0 && device.liveCounts().pipelines == 1;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a blend constant of 0.5 weights a red source over black to half red" {
	const device = openDevice();
	const module = flatShader(device);
	let descriptor: GPURenderPipelineDescriptor = { label: "blend" };
	descriptor.vertex.module = module;
	descriptor.vertex.buffers[0].arrayStride = 8;
	descriptor.vertex.buffers[0].attributes[0] = { format: "float32x2", offset: 0, shaderLocation: 0 };
	descriptor.fragment.module = module;
	descriptor.fragment.targets[0].format = "rgba8unorm";
	descriptor.fragment.targets[0].blendEnabled = true;
	descriptor.fragment.targets[0].blend = {
		color: { operation: "add", srcFactor: "constant", dstFactor: "one-minus-constant" },
		alpha: { operation: "add", srcFactor: "one", dstFactor: "zero" },
	};
	const pipeline = device.createRenderPipeline(descriptor);
	const group = uniformGroup(device, pipeline, colourUniforms(device));
	const vertices = vertexBuffer(device, 24);
	const triangle: Vec<float32> = [-0.5, -0.5, 0.0, 0.5, 0.5, -0.5];
	device.queue.writeBuffer(vertices, 0, triangle);
	const target = colourTarget(device, 1);
	let pass: GPURenderPassDescriptor = clearingPass(target.createView({ label: null }), { id: 0 });
	pass.colorAttachments[0].clearValue = { r: 0.0, g: 0.0, b: 0.0, a: 1.0 };
	const encoder = device.createCommandEncoder();
	const encoded = encoder.beginRenderPass(pass);
	encoded.setPipeline(pipeline);
	encoded.setVertexBuffer(0, vertices, 0);
	encoded.setBlendConstant({ r: 0.5, g: 0.5, b: 0.5, a: 0.5 });
	const offsets: Vec<uint32> = [0];
	encoded.setBindGroup(0, group, offsets);
	encoded.draw(3, 1, 0, 0);
	encoded.end();
	device.queue.submit(encoder.finish());
	const read = readTarget(device, target);
	const at = 32 * 256 + 32 * 4;
	assert read[at] >= 126 && read[at] <= 129;
	assert read[at + 1] == 0 && read[at + 2] == 0 && read[at + 3] == 255;
	assert texelAt(read, 256, 0, 0) == 0x000000FF;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a fragment shader reads a read-only storage buffer" {
	const device = openDevice();
	let descriptor = blobModule("storage fragment", VERTEX_HLSL, "StructuredBuffer<uint4> colors : register(t0);\nfloat4 main() : SV_Target0 { return asfloat(colors[0]); }");
	descriptor.bindings.push({
		group: 1,
		binding: 0,
		kind: "storage-buffer",
		visibility: GPUShaderStage.FRAGMENT as int32,
		bufferType: "read-only-storage",
		size: 16,
		nativeSlot: 0,
	});
	const pipeline = flatPipeline(device, device.createShaderModule(descriptor), 1);
	const colours = device.createBuffer({
		label: "colours",
		size: 16,
		usage: (GPUBufferUsage.STORAGE as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	const red: Vec<float32> = [1.0, 0.0, 0.0, 1.0];
	device.queue.writeBuffer(colours, 0, red);
	let group: GPUBindGroupDescriptor = { label: "colours", layout: pipeline.getBindGroupLayout(1) };
	group.entries[0] = { binding: 0, buffer: colours };
	const vertices = vertexBuffer(device, 24);
	const triangle: Vec<float32> = [-0.5, -0.5, 0.0, 0.5, 0.5, -0.5];
	device.queue.writeBuffer(vertices, 0, triangle);
	const target = colourTarget(device, 1);
	const noOffsets: Vec<uint32> = [];
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, vertices, 0);
	pass.setBindGroup(1, device.createBindGroup(group), noOffsets);
	pass.draw(3, 1, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	const read = readTarget(device, target);
	assert texelAt(read, 256, 0, 0) == BLUE && texelAt(read, 256, 32, 32) == RED;
	assert debugLayerMessages() == 0;
	device.destroy();
}

function readTexel(device: GPUDevice, texture: GPUTexture, mipLevel: int32, layer: int32, x: int32, y: int32): uint32 {
	const destination = readbackBuffer(device, 256);
	const encoder = device.createCommandEncoder();
	encoder.copyTextureToBuffer(
		{ texture: texture, mipLevel: mipLevel, origin: { x: x, y: y, z: layer } },
		{ buffer: destination, offset: 0, bytesPerRow: 256, rowsPerImage: 1 },
		{ width: 1, height: 1, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	return texelAt(readBack(destination), 256, 0, 0);
}

function sampledModule(device: GPUDevice, label: string, vertex: string, fragment: string, visibility: int32): GPUShaderModule {
	let descriptor = blobModule(label, vertex, fragment);
	descriptor.bindings.push({ group: 1, binding: 0, kind: "texture", visibility: visibility, size: 0, nativeSlot: 0 });
	descriptor.bindings.push({ group: 1, binding: 32, kind: "sampler", visibility: visibility, size: 0, nativeSlot: 0 });
	return device.createShaderModule(descriptor);
}

function texturedShader(device: GPUDevice): GPUShaderModule {
	return sampledModule(device, "textured", VERTEX_HLSL, TEXTURED_FRAGMENT_HLSL, GPUShaderStage.FRAGMENT as int32);
}

function sampledTexture(device: GPUDevice): GPUTexture {
	return device.createTexture({
		label: "sampled",
		size: { width: 2, height: 2, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.TEXTURE_BINDING as int32) | (GPUTextureUsage.COPY_DST as int32),
		sampleCount: 1,
	});
}

function resourceGroup(device: GPUDevice, pipeline: GPURenderPipeline, view: GPUTextureView, sampler: GPUSampler): GPUBindGroup {
	let descriptor: GPUBindGroupDescriptor = { label: "resources", layout: pipeline.getBindGroupLayout(1) };
	descriptor.entries[0] = { binding: 0, textureView: view };
	descriptor.entries[1] = { binding: 32, sampler: sampler };
	return device.createBindGroup(descriptor);
}

function quadBuffers(device: GPUDevice): GPUBuffer[] {
	const vertices = vertexBuffer(device, 32);
	const quad: Vec<float32> = [-1.0, -1.0, -1.0, 1.0, 1.0, 1.0, 1.0, -1.0];
	device.queue.writeBuffer(vertices, 0, quad);
	const indices = device.createBuffer({
		label: "indices",
		size: 12,
		usage: (GPUBufferUsage.INDEX as int32) | (GPUBufferUsage.COPY_DST as int32),
	});
	const order: Vec<uint16> = [0, 1, 2, 0, 2, 3];
	device.queue.writeBuffer(indices, 0, order);
	return [vertices, indices];
}

function sampleCentreWith(device: GPUDevice, module: GPUShaderModule, view: GPUTextureView): uint32 {
	const pipeline = flatPipeline(device, module, 1);
	const group = resourceGroup(device, pipeline, view, device.createSampler({ label: "nearest", magFilter: "nearest", minFilter: "nearest" }));
	const quad = quadBuffers(device);
	const target = colourTarget(device, 1);
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, quad[0], 0);
	pass.setIndexBuffer(quad[1], "uint16", 0);
	const noOffsets: Vec<uint32> = [];
	pass.setBindGroup(1, group, noOffsets);
	pass.drawIndexed(6, 1, 0, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	return texelAt(readTarget(device, target), 256, 32, 32);
}

function sampleCentre(device: GPUDevice, view: GPUTextureView): uint32 {
	return sampleCentreWith(device, texturedShader(device), view);
}

test "a resource group bound again in one frame copies no descriptors, another group copies its two tables, and the next frame copies again" {
	const device = openDevice();
	const pipeline = flatPipeline(device, texturedShader(device), 1);
	const sampler = device.createSampler({ label: "nearest", magFilter: "nearest", minFilter: "nearest" });
	const first = resourceGroup(device, pipeline, sampledTexture(device).createView({ label: null }), sampler);
	const second = resourceGroup(device, pipeline, sampledTexture(device).createView({ label: null }), sampler);
	const quad = quadBuffers(device);
	const view = colourTarget(device, 1).createView({ label: null });
	const noOffsets: Vec<uint32> = [];
	const start = descriptorStats().tableCopies;
	let encoder = device.createCommandEncoder();
	let pass = encoder.beginRenderPass(clearingPass(view, { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, quad[0], 0);
	pass.setIndexBuffer(quad[1], "uint16", 0);
	pass.setBindGroup(1, first, noOffsets);
	pass.drawIndexed(6, 1, 0, 0, 0);
	assert descriptorStats().tableCopies - start == 2;
	pass.setBindGroup(1, first, noOffsets);
	pass.drawIndexed(6, 1, 0, 0, 0);
	assert descriptorStats().tableCopies - start == 2;
	pass.setBindGroup(1, second, noOffsets);
	pass.drawIndexed(6, 1, 0, 0, 0);
	assert descriptorStats().tableCopies - start == 4;
	pass.end();
	pass = encoder.beginRenderPass(clearingPass(view, { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, quad[0], 0);
	pass.setIndexBuffer(quad[1], "uint16", 0);
	pass.setBindGroup(1, first, noOffsets);
	pass.drawIndexed(6, 1, 0, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	assert descriptorStats().tableCopies - start == 4;
	encoder = device.createCommandEncoder();
	pass = encoder.beginRenderPass(clearingPass(view, { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, quad[0], 0);
	pass.setIndexBuffer(quad[1], "uint16", 0);
	pass.setBindGroup(1, first, noOffsets);
	pass.drawIndexed(6, 1, 0, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	assert descriptorStats().tableCopies - start == 6;
	assert debugLayerMessages() == 0;
	device.destroy();
}

function drawGroupsAndRead(device: GPUDevice, pipeline: GPURenderPipeline, groups: Vec<GPUBindGroup>, quad: GPUBuffer[], target: GPUTexture): uint32 {
	const noOffsets: Vec<uint32> = [];
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, quad[0], 0);
	pass.setIndexBuffer(quad[1], "uint16", 0);
	for (const group of groups) {
		pass.setBindGroup(1, group, noOffsets);
		pass.drawIndexed(6, 1, 0, 0, 0);
	}
	pass.end();
	device.queue.submit(encoder.finish());
	return texelAt(readTarget(device, target), 256, 32, 32);
}

function redGroups(device: GPUDevice, pipeline: GPURenderPipeline, count: int32): Vec<GPUBindGroup> {
	const sampler = device.createSampler({ label: "nearest", magFilter: "nearest", minFilter: "nearest" });
	const texture = sampledTexture(device);
	device.queue.writeTexture({ texture: texture }, texels(255, 0, 0, 4), { offset: 0, bytesPerRow: 8, rowsPerImage: 2 }, { width: 2, height: 2, depthOrArrayLayers: 1 });
	const view = texture.createView({ label: null });
	let groups: Vec<GPUBindGroup> = [];
	for (let i: int32 = 0; i < count; i++) { groups.push(resourceGroup(device, pipeline, view, sampler)); }
	return groups;
}

test "300 groups in a frame grow the visible sampler heap once, and five such frames recycle it by serial instead of growing a third time" {
	const device = openDevice();
	const pipeline = flatPipeline(device, texturedShader(device), 1);
	const groups = redGroups(device, pipeline, 300);
	const quad = quadBuffers(device);
	const target = colourTarget(device, 1);
	const start = descriptorStats().heapSwitches;
	for (let frame: int32 = 0; frame < 5; frame++) {
		assert drawGroupsAndRead(device, pipeline, groups, quad, target) == RED;
		if (frame == 0) { assert descriptorStats().heapSwitches - start == 1; }
	}
	assert descriptorStats().heapSwitches - start <= 2;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "4200 groups a frame fill the largest sampler heap twice: the first frame makes five heaps and three more frames take full ones back from the pool instead of making two each" {
	const device = openDevice();
	const pipeline = flatPipeline(device, texturedShader(device), 1);
	const groups = redGroups(device, pipeline, 4200);
	const quad = quadBuffers(device);
	const target = colourTarget(device, 1);
	const start = descriptorStats().visibleHeapsMade;
	assert drawGroupsAndRead(device, pipeline, groups, quad, target) == RED;
	assert descriptorStats().visibleHeapsMade - start == 5;
	for (let frame: int32 = 1; frame < 4; frame++) { assert drawGroupsAndRead(device, pipeline, groups, quad, target) == RED; }
	assert descriptorStats().visibleHeapsMade - start <= 8;
	assert debugLayerMessages() == 0;
	device.destroy();
}

const HALF_TEXEL_VERTEX_HLSL = "Texture2D tex : register(t0);\nSamplerState smp : register(s0);\nstruct Out { float4 position : SV_Position; float4 color : TEXCOORD0; };\nOut main(float2 position : TEXCOORD0) { Out o; o.position = float4(position, 0.0, 1.0); o.color = tex.SampleLevel(smp, float2(0.5, 0.5), 0) * 0.5; return o; }";
const HALF_TEXEL_FRAGMENT_HLSL = "Texture2D tex : register(t0);\nSamplerState smp : register(s0);\nfloat4 main(float4 p : SV_Position, float4 color : TEXCOORD0) : SV_Target0 { return color + tex.Sample(smp, float2(0.5, 0.5)) * 0.5; }";

test "a texture and sampler visible to vertex and fragment are read in both stages" {
	const device = openDevice();
	const texture = sampledTexture(device);
	device.queue.writeTexture({ texture: texture }, texels(255, 0, 0, 4), { offset: 0, bytesPerRow: 8, rowsPerImage: 2 }, { width: 2, height: 2, depthOrArrayLayers: 1 });
	const both = (GPUShaderStage.VERTEX as int32) | (GPUShaderStage.FRAGMENT as int32);
	const module = sampledModule(device, "half texel", HALF_TEXEL_VERTEX_HLSL, HALF_TEXEL_FRAGMENT_HLSL, both);
	assert sampleCentreWith(device, module, texture.createView({ label: null })) == RED;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "comparison, anisotropic and mip-filtered samplers with W addressing and LOD clamps create" {
	const device = openDevice();
	const comparison = device.createSampler({ label: "shadow", magFilter: "linear", minFilter: "linear", compare: "less" });
	const anisotropic = device.createSampler({
		label: "aniso",
		addressModeU: "repeat",
		addressModeV: "mirror-repeat",
		addressModeW: "repeat",
		magFilter: "linear",
		minFilter: "linear",
		mipmapFilter: "linear",
		lodMinClamp: 1.0,
		lodMaxClamp: 8.0,
		maxAnisotropy: 8,
	});
	assert comparison.isAlive() && anisotropic.isAlive() && device.liveCounts().samplers == 2;
	comparison.destroy();
	anisotropic.destroy();
	assert device.liveCounts().samplers == 0;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "an sRGB render target stores a linear clear as its encoded bytes" {
	const device = openDevice();
	const target = device.createTexture({
		label: "srgb",
		size: { width: SIZE, height: SIZE, depthOrArrayLayers: 1 },
		format: "rgba8unorm-srgb",
		usage: (GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.COPY_SRC as int32),
		sampleCount: 1,
	});
	let descriptor: GPURenderPassDescriptor = { label: "srgb clear" };
	descriptor.colorAttachments[0] = {
		view: target.createView({ label: null }),
		clearValue: { r: 0.5, g: 0.5, b: 0.5, a: 1.0 },
		loadOp: "clear",
		storeOp: "store",
	};
	const encoder = device.createCommandEncoder();
	encoder.beginRenderPass(descriptor).end();
	device.queue.submit(encoder.finish());
	const red = readTexel(device, target, 0, 0, 10, 10) >> 24;
	assert red >= 186 && red <= 190;
	assert debugLayerMessages() == 0;
	device.destroy();
}

function formatRoundTrip(device: GPUDevice, format: GPUTextureFormat): boolean {
	const texture = device.createTexture({
		label: "format",
		size: { width: 8, height: 8, depthOrArrayLayers: 1 },
		format: format,
		usage: (GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.TEXTURE_BINDING as int32),
		sampleCount: 1,
	});
	const view = texture.createView({ label: null });
	const alive = view.isAlive();
	view.destroy();
	texture.destroy();
	return alive;
}

test "every pixel format of the descriptor creates a texture and a view" {
	const device = openDevice();
	const formats: GPUTextureFormat[] = [
		"r8unorm", "rg8unorm", "rgba8unorm", "rgba8unorm-srgb", "bgra8unorm", "bgra8unorm-srgb", "rgba8uint", "rgba8sint",
		"r16float", "rg16float", "rgba16float", "rgba16uint", "r32float", "rg32float", "rgba32float", "rgba32uint", "r32uint",
		"rgb10a2unorm", "rg11b10ufloat", "depth16unorm", "depth32float", "depth24plus-stencil8",
	];
	for (const format of formats) { assert formatRoundTrip(device, format); }
	assert device.liveCounts().textures == 0;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a view of mip 1 alone samples mip 1 of a three-mip texture" {
	const device = openDevice();
	const texture = device.createTexture({
		label: "mips",
		size: { width: 4, height: 4, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.TEXTURE_BINDING as int32) | (GPUTextureUsage.COPY_DST as int32),
		sampleCount: 1,
		mipLevelCount: 3,
	});
	device.queue.writeTexture({ texture: texture, mipLevel: 0 }, texels(255, 0, 0, 16), { offset: 0, bytesPerRow: 16, rowsPerImage: 4 }, { width: 4, height: 4, depthOrArrayLayers: 1 });
	device.queue.writeTexture({ texture: texture, mipLevel: 1 }, texels(0, 255, 0, 4), { offset: 0, bytesPerRow: 8, rowsPerImage: 2 }, { width: 2, height: 2, depthOrArrayLayers: 1 });
	device.queue.writeTexture({ texture: texture, mipLevel: 2 }, texels(0, 0, 255, 1), { offset: 0, bytesPerRow: 4, rowsPerImage: 1 }, { width: 1, height: 1, depthOrArrayLayers: 1 });
	assert sampleCentre(device, texture.createView({ label: null, baseMipLevel: 1, mipLevelCount: 1 })) == GREEN;
	assert sampleCentre(device, texture.createView({ label: null, baseMipLevel: 0, mipLevelCount: 1 })) == RED;
	assert sampleCentre(device, texture.createView({ label: null, baseMipLevel: 2, mipLevelCount: 1 })) == BLUE;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a single-mip attachment view renders into mip 1 and leaves mip 0 alone" {
	const device = openDevice();
	const target = device.createTexture({
		label: "mipped target",
		size: { width: SIZE, height: SIZE, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.COPY_SRC as int32),
		sampleCount: 1,
		mipLevelCount: 2,
	});
	const pipeline = flatPipeline(device, flatShader(device), 1);
	const group = uniformGroup(device, pipeline, colourUniforms(device));
	const vertices = vertexBuffer(device, 24);
	const triangle: Vec<float32> = [-0.5, -0.5, 0.0, 0.5, 0.5, -0.5];
	device.queue.writeBuffer(vertices, 0, triangle);
	const encoder = device.createCommandEncoder();
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null, baseMipLevel: 1, mipLevelCount: 1 }), { id: 0 }));
	pass.setPipeline(pipeline);
	pass.setVertexBuffer(0, vertices, 0);
	const offsets: Vec<uint32> = [0];
	pass.setBindGroup(0, group, offsets);
	pass.draw(3, 1, 0, 0);
	pass.end();
	device.queue.submit(encoder.finish());
	const half = readTexture(device, target, 1, 0, 32, 32);
	assert texelAt(half, 256, 0, 0) == BLUE && texelAt(half, 256, 16, 16) == RED;
	assert readTexel(device, target, 0, 0, 32, 32) == 0;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a two-dimensional array writes per layer and a 2d view at baseArrayLayer samples that layer" {
	const device = openDevice();
	const texture = device.createTexture({
		label: "layers",
		size: { width: 2, height: 2, depthOrArrayLayers: 3 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.TEXTURE_BINDING as int32) | (GPUTextureUsage.COPY_DST as int32),
		sampleCount: 1,
	});
	device.queue.writeTexture({ texture: texture, origin: { x: 0, y: 0, z: 2 } }, texels(0, 0, 255, 4), { offset: 0, bytesPerRow: 8, rowsPerImage: 2 }, { width: 2, height: 2, depthOrArrayLayers: 1 });
	let both: Vec<uint8> = texels(255, 0, 0, 4);
	const second = texels(0, 255, 0, 4);
	for (let i = 0; i < 16; i++) { both.push(second[i]); }
	device.queue.writeTexture({ texture: texture }, both, { offset: 0, bytesPerRow: 8, rowsPerImage: 2 }, { width: 2, height: 2, depthOrArrayLayers: 2 });
	assert texture.createView({ label: null }).isAlive();
	assert sampleCentre(device, texture.createView({ label: null, dimension: "2d", baseArrayLayer: 2 })) == BLUE;
	assert sampleCentre(device, texture.createView({ label: null, dimension: "2d", baseArrayLayer: 1 })) == GREEN;
	assert sampleCentre(device, texture.createView({ label: null, dimension: "2d", baseArrayLayer: 0 })) == RED;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a six-layer texture creates a cube view and a cube-array view" {
	const device = openDevice();
	const texture = device.createTexture({
		label: "cube",
		size: { width: 2, height: 2, depthOrArrayLayers: 6 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.TEXTURE_BINDING as int32) | (GPUTextureUsage.COPY_DST as int32),
		sampleCount: 1,
	});
	device.queue.writeTexture({ texture: texture, origin: { x: 0, y: 0, z: 5 } }, texels(255, 0, 0, 4), { offset: 0, bytesPerRow: 8, rowsPerImage: 2 }, { width: 2, height: 2, depthOrArrayLayers: 1 });
	const cube = texture.createView({ label: null, dimension: "cube" });
	const cubes = texture.createView({ label: null, dimension: "cube-array", arrayLayerCount: 6 });
	const faces = texture.createView({ label: null, dimension: "2d-array", baseArrayLayer: 3, arrayLayerCount: 3 });
	assert cube.isAlive() && cubes.isAlive() && faces.isAlive();
	assert debugLayerMessages() == 0;
	device.destroy();
}

const CUBE_FRAGMENT_HLSL = "TextureCube tex : register(t0);\nSamplerState smp : register(s0);\nfloat4 main(float4 p : SV_Position) : SV_Target0 { return tex.Sample(smp, float3(0.0, 0.0, 1.0)); }";

test "a cube view at baseArrayLayer 6 samples the second cube of a twelve-layer texture" {
	const device = openDevice();
	const texture = device.createTexture({
		label: "two cubes",
		size: { width: 2, height: 2, depthOrArrayLayers: 12 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.TEXTURE_BINDING as int32) | (GPUTextureUsage.COPY_DST as int32),
		sampleCount: 1,
	});
	device.queue.writeTexture({ texture: texture, origin: { x: 0, y: 0, z: 4 } }, texels(255, 0, 0, 4), { offset: 0, bytesPerRow: 8, rowsPerImage: 2 }, { width: 2, height: 2, depthOrArrayLayers: 1 });
	device.queue.writeTexture({ texture: texture, origin: { x: 0, y: 0, z: 10 } }, texels(0, 0, 255, 4), { offset: 0, bytesPerRow: 8, rowsPerImage: 2 }, { width: 2, height: 2, depthOrArrayLayers: 1 });
	const module = sampledModule(device, "cube", VERTEX_HLSL, CUBE_FRAGMENT_HLSL, GPUShaderStage.FRAGMENT as int32);
	assert sampleCentreWith(device, module, texture.createView({ label: null, dimension: "cube", baseArrayLayer: 6 })) == BLUE;
	assert sampleCentreWith(device, module, texture.createView({ label: null, dimension: "cube", baseArrayLayer: 0 })) == RED;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a 4x4x4 three-dimensional texture takes a write with rowsPerImage and a 3d view" {
	const device = openDevice();
	const texture = device.createTexture({
		label: "volume",
		size: { width: 4, height: 4, depthOrArrayLayers: 4 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.TEXTURE_BINDING as int32) | (GPUTextureUsage.COPY_DST as int32),
		sampleCount: 1,
		dimension: "3d",
		mipLevelCount: 2,
	});
	device.queue.writeTexture({ texture: texture }, texels(255, 0, 0, 64), { offset: 0, bytesPerRow: 16, rowsPerImage: 4 }, { width: 4, height: 4, depthOrArrayLayers: 4 });
	device.queue.writeTexture({ texture: texture, origin: { x: 0, y: 0, z: 2 } }, texels(0, 255, 0, 32), { offset: 0, bytesPerRow: 16, rowsPerImage: 4 }, { width: 4, height: 4, depthOrArrayLayers: 2 });
	device.queue.writeTexture({ texture: texture, mipLevel: 1 }, texels(0, 0, 255, 8), { offset: 0, bytesPerRow: 8, rowsPerImage: 2 }, { width: 2, height: 2, depthOrArrayLayers: 2 });
	const volume = texture.createView({ label: null, dimension: "3d" });
	const volumeMip = texture.createView({ label: null, dimension: "3d", baseMipLevel: 1, mipLevelCount: 1 });
	assert volume.isAlive() && volumeMip.isAlive();
	assert debugLayerMessages() == 0;
	device.destroy();
}

function resolveInto(device: GPUDevice, resolveView: GPUTextureView): void {
	const source = colourTarget(device, 4);
	const encoder = device.createCommandEncoder();
	encoder.beginRenderPass(clearingPass(source.createView({ label: null }), resolveView)).end();
	device.queue.submit(encoder.finish());
}

function clearRed(device: GPUDevice, view: GPUTextureView): void {
	let descriptor = clearingPass(view, { id: 0 });
	descriptor.colorAttachments[0].clearValue = { r: 1.0, g: 0.0, b: 0.0, a: 1.0 };
	const encoder = device.createCommandEncoder();
	encoder.beginRenderPass(descriptor).end();
	device.queue.submit(encoder.finish());
}

test "a resolve target at baseMipLevel 1 and at baseArrayLayer 1 receives the resolved clear and leaves the other subresources alone" {
	const device = openDevice();
	const usage = (GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.COPY_SRC as int32);
	const mipped = device.createTexture({ label: "mips", size: { width: 2 * SIZE, height: 2 * SIZE, depthOrArrayLayers: 1 }, format: "rgba8unorm", usage: usage, sampleCount: 1, mipLevelCount: 2 });
	clearRed(device, mipped.createView({ label: null, baseMipLevel: 0, mipLevelCount: 1 }));
	resolveInto(device, mipped.createView({ label: null, baseMipLevel: 1, mipLevelCount: 1 }));
	assert readTexel(device, mipped, 1, 0, SIZE / 2, SIZE / 2) == BLUE;
	assert readTexel(device, mipped, 0, 0, SIZE, SIZE) == RED;
	const layered = device.createTexture({ label: "layers", size: { width: SIZE, height: SIZE, depthOrArrayLayers: 2 }, format: "rgba8unorm", usage: usage, sampleCount: 1 });
	clearRed(device, layered.createView({ label: null, dimension: "2d", baseArrayLayer: 0 }));
	resolveInto(device, layered.createView({ label: null, dimension: "2d", baseArrayLayer: 1 }));
	assert readTexel(device, layered, 0, 1, SIZE / 2, SIZE / 2) == BLUE;
	assert readTexel(device, layered, 0, 0, SIZE / 2, SIZE / 2) == RED;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a colour attachment with depthSlice 2 clears that slice of a 3d texture alone" {
	const device = openDevice();
	const volume = device.createTexture({
		label: "volume target",
		size: { width: 4, height: 4, depthOrArrayLayers: 4 },
		format: "rgba8unorm",
		usage: (GPUTextureUsage.RENDER_ATTACHMENT as int32) | (GPUTextureUsage.COPY_SRC as int32),
		sampleCount: 1,
		dimension: "3d",
	});
	let descriptor = clearingPass(volume.createView({ label: null, dimension: "3d" }), { id: 0 });
	descriptor.colorAttachments[0].depthSlice = 2;
	const encoder = device.createCommandEncoder();
	encoder.beginRenderPass(descriptor).end();
	device.queue.submit(encoder.finish());
	assert readTexel(device, volume, 0, 2, 2, 2) == BLUE;
	assert readTexel(device, volume, 0, 1, 2, 2) == 0;
	assert readTexel(device, volume, 0, 3, 2, 2) == 0;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a writeTexture sub-rect reads back through copyTextureToBuffer from origin 2,1 with a 256-byte row" {
	const device = openDevice();
	const texture = copyTexture(device, 8, 4, 1, 1, "rgba8unorm");
	let data: Vec<uint8> = new Array(8 * 4 * 4);
	for (let i = 0; i < 32; i++) {
		data[i * 4] = i as uint8;
		data[i * 4 + 1] = (i * 2) as uint8;
		data[i * 4 + 2] = (i * 3) as uint8;
		data[i * 4 + 3] = 255;
	}
	device.queue.writeTexture({ texture: texture }, data, { offset: 0, bytesPerRow: 32, rowsPerImage: 4 }, { width: 8, height: 4, depthOrArrayLayers: 1 });
	const destination = readbackBuffer(device, 1024);
	const encoder = device.createCommandEncoder();
	encoder.copyTextureToBuffer(
		{ texture: texture, origin: { x: 2, y: 1, z: 0 } },
		{ buffer: destination, offset: 0, bytesPerRow: 256, rowsPerImage: 2 },
		{ width: 4, height: 2, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	const read = readBack(destination);
	for (let y = 0; y < 2; y++) {
		for (let x = 0; x < 4; x++) {
			const i = (y + 1) * 8 + x + 2;
			const want = ((i as uint32) << 24) | (((i * 2) as uint32) << 16) | (((i * 3) as uint32) << 8) | 255;
			assert texelAt(read, 256, x, y) == want;
		}
	}
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a depth16unorm texture round-trips a buffer copy" {
	const device = openDevice();
	const sixteen = device.createTexture({
		label: "depth16",
		size: { width: 4, height: 4, depthOrArrayLayers: 1 },
		format: "depth16unorm",
		usage: (GPUTextureUsage.COPY_DST as int32) | (GPUTextureUsage.COPY_SRC as int32),
		sampleCount: 1,
	});
	const upload = copyBuffer(device, 1024);
	let values: Vec<uint16> = [];
	for (let row = 0; row < 4; row++) {
		for (let column = 0; column < 128; column++) { values.push(column < 4 ? ((row * 4 + column + 1) * 1000) as uint16 : 0); }
	}
	device.queue.writeBuffer(upload, 0, values);
	const download = readbackBuffer(device, 1024);
	const encoder = device.createCommandEncoder();
	encoder.copyBufferToTexture({ buffer: upload, offset: 0, bytesPerRow: 256, rowsPerImage: 4 }, { texture: sixteen }, { width: 4, height: 4, depthOrArrayLayers: 1 });
	encoder.copyTextureToBuffer({ texture: sixteen }, { buffer: download, offset: 0, bytesPerRow: 256, rowsPerImage: 4 }, { width: 4, height: 4, depthOrArrayLayers: 1 });
	device.queue.submit(encoder.finish());
	const read = readBack(download);
	assert (read[0] as uint32) + ((read[1] as uint32) << 8) == 1000;
	assert (read[256 + 6] as uint32) + ((read[256 + 7] as uint32) << 8) == 8000;
	assert (read[3 * 256 + 6] as uint32) + ((read[3 * 256 + 7] as uint32) << 8) == 16000;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a MAP_READ buffer mapped over its first 8 bytes returns exactly those bytes" {
	const device = openDevice();
	const source = copyBuffer(device, 16);
	const bytes: Vec<uint8> = [9, 8, 7, 6, 5, 4, 3, 2, 1, 1, 1, 1, 1, 1, 1, 1];
	device.queue.writeBuffer(source, 0, bytes);
	const destination = readbackBuffer(device, 16);
	copyAndSubmit(device, source, 0, destination, 0, 16);
	destination.mapAsync(GPUMapMode.READ as int32, 0, 8);
	const read = destination.getMappedRange(0, 8);
	destination.unmap();
	assert read.length == 8;
	for (let i = 0; i < 8; i++) { assert read[i] == (9 - i) as uint8; }
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a compute module built from precompiled DXBC with empty text doubles a storage buffer" {
	const device = openDevice();
	let descriptor: GPUShaderModuleDescriptor = { label: "compute", computeCode: "", computeEntryPoint: "", computeBytecode: dxbc(DOUBLE_HLSL, "cs_5_0") };
	descriptor.bindings.push({ group: 1, binding: 0, kind: "storage-buffer", visibility: GPUShaderStage.COMPUTE as int32, bufferType: "storage", size: 4, nativeSlot: 0 });
	const values: Vec<uint32> = [1, 2, 3, 4];
	const storage = storageBuffer(device, values);
	dispatchTimes(device, device.createShaderModule(descriptor), { binding: 0, buffer: storage }, 1);
	const read = readStorage(device, storage);
	assert read[0] == 2 && read[4] == 4 && read[8] == 6 && read[12] == 8;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "the limits are the constants the backend enforces, and the features say what the device can do" {
	const device = openDevice();
	const limits = device.limits();
	assert limits.maxTextureDimension1D > 0 && limits.maxTextureDimension2D == 16384 && limits.maxTextureDimension3D == 2048;
	assert limits.maxTextureArrayLayers == 2048 && limits.maxBindGroups == 2;
	assert limits.maxSampledTexturesPerShaderStage > 0 && limits.maxSamplersPerShaderStage > 0;
	assert limits.maxStorageBuffersPerShaderStage > 0 && limits.maxStorageTexturesPerShaderStage > 0;
	assert limits.maxStorageBuffersInVertexStage > 0 && limits.maxStorageBuffersInVertexStage <= limits.maxStorageBuffersPerShaderStage;
	assert limits.maxUniformBuffersPerShaderStage > 0 && limits.maxUniformBufferBindingSize == 65536;
	assert limits.maxStorageBufferBindingSize >= 268435456 && limits.maxVertexBuffers == 2 && limits.maxVertexAttributes == 16;
	assert limits.maxColorAttachments == 4 && limits.maxComputeWorkgroupSizeX == 1024 && limits.maxComputeWorkgroupSizeY == 1024;
	assert limits.maxComputeWorkgroupSizeZ == 64 && limits.maxComputeInvocationsPerWorkgroup == 1024;
	assert limits.maxComputeWorkgroupsPerDimension == 65535;
	assert limits.minUniformBufferOffsetAlignment == 256 && limits.minStorageBufferOffsetAlignment == 256;
	const widest = device.createTexture({
		label: "widest",
		size: { width: limits.maxTextureDimension2D, height: 1, depthOrArrayLayers: 1 },
		format: "r8unorm",
		usage: GPUTextureUsage.TEXTURE_BINDING as int32,
	});
	assert widest.width() == limits.maxTextureDimension2D;
	const features = device.features();
	assert features.has("timestamp-query") && features.has("float32-filterable") && features.has("rg11b10ufloat-renderable");
	assert features.has("texture-compression-bc") && !features.has("texture-compression-etc2") && !features.has("depth32float-stencil8") && !features.has("shader-f16");
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "debug groups and markers in the encoder, a labelled render pass and a labelled compute pass balance" {
	const device = openDevice();
	const target = colourTarget(device, 1);
	const encoder = device.createCommandEncoder();
	encoder.pushDebugGroup("frame");
	encoder.insertDebugMarker("before");
	const pass = encoder.beginRenderPass(clearingPass(target.createView({ label: null }), { id: 0 }));
	pass.pushDebugGroup("inside");
	pass.insertDebugMarker("marker");
	pass.popDebugGroup();
	pass.end();
	const compute = encoder.beginComputePass({ label: "compute" });
	compute.pushDebugGroup("compute group");
	compute.popDebugGroup();
	compute.end();
	encoder.popDebugGroup();
	device.queue.submit(encoder.finish());
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "a label reaches the native object as its D3D12 name" {
	const device = openDevice();
	const texture = device.createTexture({
		label: "labelled texture",
		size: { width: 4, height: 4, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: GPUTextureUsage.TEXTURE_BINDING as int32,
	});
	let name: Vec<uint8> = new Array(64);
	const length = dx12ObjectName(nativeTexture(texture), name[0], 64);
	assert length == 16;
	assert name[0] == 108 && name[9] == 116 && name[15] == 101;
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "the swapchain texture copies out of a composition back buffer, resolved when it is multisampled" {
	const device = openDevice();
	const surface = openSurface(0, true, 8, 8, PRESENT_MODE_VSYNC);
	const renderView = (surface as uint64) as Ptr<void>;
	const screen = getCurrentTexture({ width: 8, height: 8, sampleCount: 1, renderView, resolveView: null, depthStencilView: null });
	const clear = device.createCommandEncoder();
	clear.beginRenderPass(clearingPass(screen.createView({ label: null }), { id: 0 })).end();
	const direct = readbackBuffer(device, 256 * 8);
	clear.copyTextureToBuffer({ texture: screen }, { buffer: direct, offset: 0, bytesPerRow: 256, rowsPerImage: 8 }, { width: 8, height: 8, depthOrArrayLayers: 1 });
	device.queue.submit(clear.finish());
	assert texelAt(readBack(direct), 256, 3, 3) == BLUE;
	const multi = getCurrentTexture({ width: 8, height: 8, sampleCount: 4, renderView, resolveView: null, depthStencilView: null });
	const frame = device.createCommandEncoder();
	frame.beginRenderPass(clearingPass(multi.createView({ label: null }), { id: 0 })).end();
	const copied = readbackBuffer(device, 256 * 8);
	frame.copyTextureToBuffer({ texture: multi }, { buffer: copied, offset: 0, bytesPerRow: 256, rowsPerImage: 8 }, { width: 8, height: 8, depthOrArrayLayers: 1 });
	device.queue.submit(frame.finish());
	assert texelAt(readBack(copied), 256, 7, 7) == BLUE;
	assert debugLayerMessages() == 0;
	closeSurface(surface);
	device.destroy();
}

test "queue idle covers Present work before swapchain resize and release" {
	const device = openDevice();
	const surface = openSurface(0, true, 8, 8, PRESENT_MODE_VSYNC);
	const renderView = (surface as uint64) as Ptr<void>;
	const sizes: int32[] = [8, 16];
	for (const size of sizes) {
		fitSurface(surface, size, size);
		let previous: uint64 = 0;
		for (let frame: int32 = 0; frame < 3; frame++) {
			const screen = getCurrentTexture({
				width: size, height: size, sampleCount: 1, renderView,
				resolveView: null, depthStencilView: null,
			});
			const native = nativeTexture(screen);
			assert native != 0 && native != previous;
			previous = native;
			const encoder = device.createCommandEncoder();
			encoder.beginRenderPass(clearingPass(screen.createView({ label: null }), { id: 0 })).end();
			device.queue.submit(encoder.finish());
			assert readTexel(device, screen, 0, 0, size - 1, size - 1) == BLUE;
			assert presentSurface(surface, false) == 0;
			assert debugLayerMessages() == 0;
		}
	}
	closeSurface(surface);
	assert debugLayerMessages() == 0;
	device.destroy();
}

test "two surfaces of different sizes each keep their depth: acquiring them in turn retires nothing" {
	const device = openDevice();
	const small = openSurface(0, true, 8, 8, PRESENT_MODE_VSYNC);
	const large = openSurface(0, true, 16, 16, PRESENT_MODE_VSYNC);
	const sizes: int32[] = [8, 16];
	const ids: uint32[] = [small, large];
	let depths: uint64[] = [0, 0];
	for (let frame: int32 = 0; frame < 3; frame++) {
		for (let i: int32 = 0; i < 2; i++) {
			const screen = getCurrentTexture({
				width: sizes[i], height: sizes[i], sampleCount: 1, renderView: (ids[i] as uint64) as Ptr<void>,
				resolveView: null, depthStencilView: null,
			});
			const depth = nativeTexture(getCurrentDepthTexture());
			assert depth != 0 && (frame == 0 || depth == depths[i]);
			depths[i] = depth;
			const encoder = device.createCommandEncoder();
			encoder.beginRenderPass(clearingPass(screen.createView({ label: null }), { id: 0 })).end();
			device.queue.submit(encoder.finish());
			assert presentSurface(ids[i], false) == 0;
			assert retiredCount() == 0;
		}
	}
	assert debugLayerMessages() == 0;
	closeSurface(small);
	closeSurface(large);
	device.destroy();
}

test "the door reads a cleared bgra8 target back as RGBA and refuses a buffer of the wrong size" {
	doorSetupWith({
		device: null,
		context: null,
		colorFormat: "rgba8unorm",
		sampleCount: 1,
		warp: true,
		debug: D3D12_DEBUG_LAYER,
	});
	const image = doorMakeTargetImage(8, 8, 4);
	const view = doorMakeTextureView(image);
	doorBeginColorPass(view, 0.0, 0.0, 1.0, 1.0);
	doorEndPass();
	let out: Vec<uint8> = new Array(8 * 8 * 4);
	assert doorReadTexture(image, 0, 0, 8, 8, out) == 1;
	assert out[0] == 0 && out[1] == 0 && out[2] == 255 && out[3] == 255;
	assert out[8 * 8 * 4 - 4] == 0 && out[8 * 8 * 4 - 2] == 255;
	let wrong: Vec<uint8> = new Array(8 * 8 * 4 - 1);
	assert doorReadTexture(image, 0, 0, 8, 8, wrong) == 0;
	assert debugLayerMessages() == 0;
	doorShutdown();
}
