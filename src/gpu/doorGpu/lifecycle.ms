import { GPUNativeEnvironment } from "../../webgpu/device.ms";
import { featureSetup } from "../feature";
import { timerBuild } from "../gpuTimer";
import { forgetBindGroups } from "./bindGroups";
import { forgetAppends } from "./buffers";
import { closeDevice, countGeneration, device, openDevice } from "./device";
import { endLingering, forgetCommands } from "./frame";
import { forgetImages } from "./images";
import { forgetPass } from "./openPass";
import { forgetScreenPass } from "./passes";
import { forgetPipelines } from "./pipelines";
import { PixelFormat, textureFormatOf } from "./pixelFormat";
import { forgetShaders } from "./programs";
import { forgetResidents } from "./resident";
import { resetBindStats, resetStats } from "./stats";
import { openUniforms } from "./uniforms";

// The platform hands its device over once it exists, and again after a device loss; ids made
// before a new setup are stale, which doorContextGeneration tells the layers above. It starts at
// 1 and only a setup after the first moves it, as bridgeWin.c and bridgeWeb.c counted, so 0 stays
// the generation nothing current carries.
export function doorSetup(
	nativeDevice: Ptr<void> | null,
	nativeContext: Ptr<void> | null,
	colorFormat: int32,
	depthFormat: int32,
	sampleCount: int32,
): void {
	let environment: GPUNativeEnvironment = {
		device: nativeDevice,
		context: nativeContext,
		colorFormat: textureFormatOf(colorFormat as PixelFormat),
		sampleCount,
	};
	if ((depthFormat as PixelFormat) != PixelFormat.None) {
		environment.depthFormat = textureFormatOf(depthFormat as PixelFormat);
	}
	doorSetupWith(environment);
}

export function doorSetupWith(environment: GPUNativeEnvironment): void {
	openDevice(environment);
	forgetShaders();
	forgetPipelines();
	forgetBindGroups();
	forgetAppends();
	forgetScreenPass();
	forgetImages();
	openUniforms();
	forgetCommands();
	forgetPass();
	forgetResidents();
	resetStats();
	resetBindStats();
	featureSetup(device);
	timerBuild(device);
	countGeneration();
}

export function doorShutdown(): void {
	if (device.id == 0) { return; }
	endLingering();
	closeDevice();
	featureSetup(device);
	forgetResidents();
	resetStats();
}
