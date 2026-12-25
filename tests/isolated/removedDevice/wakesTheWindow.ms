import { GPUTextureUsage } from "../../../src/webgpu/types.ms";
import { requestDevice } from "../../../src/webgpu/device.ms";
import { nativeTexture, submitFailed } from "../../../src/webgpu/d3d12/backend.ms";
import { eventIsSetWithin, removeDeviceOf } from "./removedDevice.h";

test "a device the driver takes wakes the window that waits for its next frame" {
	const device = requestDevice({
		device: null,
		context: null,
		colorFormat: "rgba8unorm",
		depthFormat: "depth32float",
		sampleCount: 1,
		warp: true,
		debug: false,
	});
	const texture = device.createTexture({
		label: "held",
		size: { width: 4, height: 4, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: GPUTextureUsage.TEXTURE_BINDING as int32,
		sampleCount: 1,
		mipLevelCount: 1,
	});
	assert eventIsSetWithin(submitFailed(), 0) == 0, "a live device wakes nobody";
	assert removeDeviceOf(nativeTexture(texture)) == 1, "WARP takes its device away";
	assert eventIsSetWithin(submitFailed(), 1000) == 1, "the event a waiting window watches is set";
}
