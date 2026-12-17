import { doorDevice } from "../../src/gpu/doorGpu";
import { GPUBufferUsage, GPUMapMode, GPUTexture } from "../../src/webgpu/types";
import {
	copyTextureToBuffer, createBuffer, createCommandEncoder, finish, getMappedRange, mapAsync, submit,
} from "../../src/webgpu/device";
import { voidCheckReadWgpu, voidCheckExit } from "./externalImageCopy.h";

const EXPECTED: readonly int32[] = [255, 0, 0, 255, 0, 255, 0, 128, 200, 100, 50, 64, 10, 20, 30, 0];

function readGl(texture: GPUTexture): void {
	const device = doorDevice();
	const buffer = device.createBuffer({
		label: null, size: 512, usage: GPUBufferUsage.COPY_DST | GPUBufferUsage.MAP_READ, transient: false,
	});
	const encoder = device.createCommandEncoder();
	encoder.copyTextureToBuffer(
		{ texture, mipLevel: 0, origin: { x: 0, y: 0, z: 0 } },
		{ buffer, offset: 0, bytesPerRow: 256, rowsPerImage: 2 },
		{ width: 2, height: 2, depthOrArrayLayers: 1 },
	);
	device.queue.submit(encoder.finish());
	buffer.mapAsync(GPUMapMode.READ as int32, 0, 0);
	const bytes = buffer.getMappedRange(0, 0);
	let got = "";
	let same = true;
	for (let i = 0; i < 16; i++) {
		const value = bytes[(i < 8 ? 0 : 248) + i] as int32;
		got = i == 0 ? `${value}` : `${got},${value}`;
		if (value != EXPECTED[i]) { same = false; }
	}
	console.log(`${same ? "PASS" : "FAIL"} external image copy: webgl2 texels ${got}`);
	voidCheckExit(same ? 0 : 1);
}

// The 2x2 alpha 255/128/64/0 image both checks copy; WebGPU reads back through its own JS.
export function readCopiedTexels(texture: GPUTexture, label: string): void {
	when (webgpu) {
		voidCheckReadWgpu(label);
	} else {
		readGl(texture);
	}
}
