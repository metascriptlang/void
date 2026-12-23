import { dx12AdapterDescribe, dx12AdapterDescription, dx12AdapterIsSoftware } from "../d3d12.h";
import { GPUAdapterInfo, GPUDevice, GPUTextureFormat } from "../../types.ms";
import { stop } from "../frame.ms";
import { dropSwapchain, holdSamples } from "./canvas.ms";
import {
	adapter,
	closeStores,
	commanded,
	device,
	drained,
	openDevice,
	opened,
	releaseDevice,
} from "./device.ms";
import { closeSignatures, openSignatures } from "./indirect.ms";
import { dropPipelines } from "./pipeline.ms";
import { dropQuerySets } from "./query.ms";
import { dropEncoder } from "./queue.ms";
import { surfaces } from "./surface.ms";

export const BACKEND = "d3d12";

export struct NativeEnvironment {
	device: Ptr<void> | null;
	context: Ptr<void> | null;
	colorFormat: GPUTextureFormat;
	depthFormat: GPUTextureFormat | null;
	sampleCount: int32;
	warp: boolean;
	debug: boolean;
}

export function beginUse(): void {}

export function endUse(): void {}

let deviceName: string = "";

export function setup(environment: NativeEnvironment): GPUDevice {
	if (environment.device !== null || environment.context !== null) {
		stop(
			"requestDevice opens its own ID3D12Device; " +
				"NativeEnvironment.device and .context stay null",
		);
	}
	if (device != 0) {
		stop("requestDevice while a D3D12 device is open; destroy that device first");
	}
	openDevice(environment.warp, environment.debug);
	holdSamples(environment.sampleCount);
	openSignatures();
	deviceName = adapterDescription();
	return { id: 1, queue: { id: 1 } };
}

export function shutdown(): void {
	deviceName = "";
	if (surfaces.length > 0) {
		const id = surfaces[0].chain.id;
		stop(`destroy while d3d12 surface ${id} is open; close every surface first`);
	}
	dropSwapchain();
	drained("destroy");
	closeStores();
	dropPipelines();
	dropQuerySets();
	closeSignatures();
	dropEncoder();
	releaseDevice();
}

export function adapterInfo(): GPUAdapterInfo {
	return {
		backend: "d3d12", originTopLeft: true, depthZeroToOne: true, device: deviceName,
		isFallbackAdapter: dx12AdapterIsSoftware() == 1,
	};
}

export function adapterDescription(): string {
	opened("adapterDescription");
	let vendorId: uint32 = 0;
	let deviceId: uint32 = 0;
	commanded(dx12AdapterDescribe(adapter, vendorId, deviceId));
	return dx12AdapterDescription() as string;
}
