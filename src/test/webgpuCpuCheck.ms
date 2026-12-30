import {
	GPUDevice, GPUTexture, GPUTextureFormat, GPUTextureUsage,
} from "../webgpu/types.ms";
import { getCurrentTexture } from "../webgpu/device.ms";
import { openTestDevice } from "./testDevice";
import { clearingPass, readBack, readbackBuffer } from "./webgpuFixtures";

when (voidCpu) {
	const PITCH = 256;

	function texture(
		device: GPUDevice, side: int32, format: GPUTextureFormat, mips: int32, samples: int32,
	): GPUTexture {
		return device.createTexture({
			label: "texels",
			size: { width: side, height: side, depthOrArrayLayers: 1 },
			format,
			mipLevelCount: mips,
			sampleCount: samples,
			usage: (GPUTextureUsage.RENDER_ATTACHMENT as int32) |
				(GPUTextureUsage.COPY_SRC as int32) | (GPUTextureUsage.COPY_DST as int32),
		});
	}

	// The texels of one level, each row PITCH bytes apart.
	function rowsOf(device: GPUDevice, source: GPUTexture, level: int32, side: int32): Vec<uint8> {
		const target = readbackBuffer(device, (PITCH * side) as int64);
		const encoder = device.createCommandEncoder();
		encoder.copyTextureToBuffer(
			{ texture: source, mipLevel: level },
			{ buffer: target, offset: 0, bytesPerRow: PITCH, rowsPerImage: side },
			{ width: side, height: side, depthOrArrayLayers: 1 },
		);
		device.queue.submit(encoder.finish());
		return readBack(target);
	}

	function holds(bytes: Vec<uint8>, at: int32, texel: uint8[]): boolean {
		for (let i = 0; i < 4; i++) {
			if (bytes[at + i] != texel[i]) { return false; }
		}
		return true;
	}

	test "a pass clears every texel of its target, in the target's channel order" {
		const device = openTestDevice();
		const formats: GPUTextureFormat[] = ["rgba8unorm", "bgra8unorm"];
		const cleared: uint8[][] = [[255, 128, 0, 255], [0, 128, 255, 255]];
		for (let f = 0; f < formats.length; f++) {
			const target = texture(device, 3, formats[f], 1, 1);
			let pass = clearingPass(target.createView({ label: null }), { id: 0 });
			pass.colorAttachments[0].clearValue = { r: 1.0, g: 0.5, b: 0.0, a: 2.0 };
			const encoder = device.createCommandEncoder();
			encoder.beginRenderPass(pass).end();
			device.queue.submit(encoder.finish());
			const bytes = rowsOf(device, target, 0, 3);
			for (let y = 0; y < 3; y++) {
				for (let x = 0; x < 3; x++) { assert holds(bytes, y * PITCH + x * 4, cleared[f]); }
			}
		}
	}

	test "a pass over multisampled texels resolves them" {
		const device = openTestDevice();
		const samples = texture(device, 2, "rgba8unorm", 1, 4);
		const target = texture(device, 2, "rgba8unorm", 1, 1);
		const encoder = device.createCommandEncoder();
		encoder.beginRenderPass(clearingPass(
			samples.createView({ label: null }), target.createView({ label: null }),
		)).end();
		device.queue.submit(encoder.finish());
		assert holds(rowsOf(device, target, 0, 2), PITCH + 4, [0, 0, 255, 255]);
	}

	test "writeTexture reaches one rectangle of one level, and a copy carries it on" {
		const device = openTestDevice();
		const source = texture(device, 4, "rgba8unorm", 2, 1);
		const texels: Vec<uint32> = [0x04030201, 0, 0x08070605, 0];
		device.queue.writeTexture(
			{ texture: source, mipLevel: 1, origin: { x: 1, y: 0, z: 0 } },
			texels,
			{ offset: 0, bytesPerRow: 8, rowsPerImage: 2 },
			{ width: 1, height: 2, depthOrArrayLayers: 1 },
		);
		const target = texture(device, 4, "rgba8unorm", 1, 1);
		const encoder = device.createCommandEncoder();
		encoder.copyTextureToTexture(
			{ texture: source, mipLevel: 1 },
			{ texture: target, origin: { x: 2, y: 2, z: 0 } },
			{ width: 2, height: 2, depthOrArrayLayers: 1 },
		);
		device.queue.submit(encoder.finish());
		const bytes = rowsOf(device, target, 0, 4);
		assert holds(bytes, 2 * PITCH + 2 * 4, [0, 0, 0, 0]);
		assert holds(bytes, 2 * PITCH + 3 * 4, [1, 2, 3, 4]);
		assert holds(bytes, 3 * PITCH + 3 * 4, [5, 6, 7, 8]);
		assert holds(bytes, 1 * PITCH + 3 * 4, [0, 0, 0, 0]);
		assert holds(rowsOf(device, source, 0, 4), 4, [0, 0, 0, 0]);
	}

	test "the screen keeps its texels until its size changes" {
		const device = openTestDevice();
		const screen = getCurrentTexture({ width: 2, height: 2 });
		const encoder = device.createCommandEncoder();
		encoder.beginRenderPass(
			clearingPass(screen.createView({ label: null }), { id: 0 }),
		).end();
		device.queue.submit(encoder.finish());
		assert holds(rowsOf(device, getCurrentTexture({ width: 2, height: 2 }), 0, 2), 4, [0, 0, 255, 255]);
		assert holds(rowsOf(device, getCurrentTexture({ width: 3, height: 3 }), 0, 3), 4, [0, 0, 0, 0]);
	}
}
