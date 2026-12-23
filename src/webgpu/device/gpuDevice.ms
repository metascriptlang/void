import * as backend from "./backend";
import {
	GPUAdapterInfo,
	GPUBindGroup,
	GPUBuffer,
	GPUCanvasConfiguration,
	GPUDevice,
	GPULiveCounts,
	GPUQuerySet,
	GPUSampler,
	GPUShaderModule,
	GPUSupportedFeatures,
	GPUSupportedLimits,
	GPUTextureFormat,
	isCompressedFormat,
} from "../types.ms";
import {
	cacheCanvas,
	cacheFeatures,
	cacheLimits,
	cachedCanvas,
	cachedFeatures,
	cachedLimits,
	checkedShutdown,
	currentFrame,
	resetEncoder,
	resetFrame,
} from "../validate.ms";
import {
	bindGroupRecords,
	bufferRecords,
	free,
	live,
	liveIds,
	pipelineRecords,
	querySetRecords,
	resetRecords,
	samplerRecords,
	shaderRecords,
	slotIndex,
	textureRecords,
	viewRecords,
} from "../pool.ms";
import "./bindGroup";
import "./buffer";
import { enterDeviceThread, leaveDeviceThread, onDeviceThread, useDevice } from "./deviceThread";
import { destroyPipeline } from "./pipeline";
import "./query";
import "./sampler";
import "./shader";
import { reserveSwapchain } from "./swapchain";
import { convertTimestampsOn, forgetTimestampPipeline, timestampPipeline } from "./timestamps";

export type GPUNativeEnvironment = backend.NativeEnvironment;

export function requestDevice(environment: GPUNativeEnvironment): GPUDevice {
	backend.beginUse();
	defer backend.endUse();
	enterDeviceThread();
	resetEncoder();
	resetFrame();
	resetRecords(backend.BACKEND);
	cacheCanvas(environment.colorFormat, environment.depthFormat, environment.sampleCount);
	const device = backend.setup(environment);
	convertTimestampsOn(device);
	cacheLimits(backend.limits());
	cacheFeatures(backend.features());
	reserveSwapchain();
	return device;
}

export function destroy(this self: GPUDevice): void {
	useDevice("GPUDevice.destroy");
	defer backend.endUse();
	checkedShutdown();
	for (const id of querySetRecords.liveIds()) {
		const querySet: GPUQuerySet = { id: id };
		querySet.destroy();
	}
	for (const id of bindGroupRecords.liveIds()) {
		const bindGroup: GPUBindGroup = { id: id };
		bindGroup.destroy();
	}
	for (const id of pipelineRecords.liveIds()) { destroyPipeline(id); }
	for (const id of shaderRecords.liveIds()) {
		const module: GPUShaderModule = { id: id };
		module.destroy();
	}
	for (const id of samplerRecords.liveIds()) {
		const sampler: GPUSampler = { id: id };
		sampler.destroy();
	}
	for (const id of viewRecords.liveIds()) { discardView(id); }
	for (const id of textureRecords.liveIds()) { discardTexture(id); }
	for (const id of bufferRecords.liveIds()) {
		const buffer: GPUBuffer = { id: id };
		buffer.destroy();
	}
	backend.shutdown();
	resetEncoder();
	leaveDeviceThread();
	forgetTimestampPipeline();
}

function discardView(id: uint32): void {
	if (!viewRecords.slots[viewRecords.slotIndex(id)].swapchain) {
		backend.destroyView({ id: id });
	}
	free(viewRecords, id);
}

function discardTexture(id: uint32): void {
	if (textureRecords.slots[textureRecords.slotIndex(id)].swapchainView == 0) {
		backend.destroyTexture({ id: id });
	}
	free(textureRecords, id);
}

export function getAdapterInfo(this self: GPUDevice): GPUAdapterInfo {
	useDevice("GPUDevice.getAdapterInfo");
	defer backend.endUse();
	return backend.adapterInfo();
}

@inline export function limits(this self: GPUDevice): GPUSupportedLimits {
	onDeviceThread("GPUDevice.limits");
	return cachedLimits();
}
@inline export function features(this self: GPUDevice): GPUSupportedFeatures {
	onDeviceThread("GPUDevice.features");
	return cachedFeatures();
}

export function getCanvasConfiguration(this self: GPUDevice): GPUCanvasConfiguration {
	useDevice("GPUDevice.getCanvasConfiguration");
	defer backend.endUse();
	return cachedCanvas();
}

export function isRenderable(this self: GPUDevice, format: GPUTextureFormat): boolean {
	useDevice("GPUDevice.isRenderable");
	defer backend.endUse();
	return !isCompressedFormat(format) && backend.formatRenderable(format);
}

export function frameIndex(this self: GPUDevice): uint32 {
	onDeviceThread("GPUDevice.frameIndex");
	return (currentFrame() + 1) as uint32;
}

export function liveCounts(this self: GPUDevice): GPULiveCounts {
	useDevice("GPUDevice.liveCounts");
	defer backend.endUse();
	let counts: GPULiveCounts = { buffers: bufferRecords.live() };
	for (const id of textureRecords.liveIds()) {
		if (textureRecords.slots[textureRecords.slotIndex(id)].swapchainView == 0) {
			counts.textures += 1;
		}
	}
	for (const id of viewRecords.liveIds()) {
		if (!viewRecords.slots[viewRecords.slotIndex(id)].swapchain) { counts.views += 1; }
	}
	counts.samplers = samplerRecords.live();
	counts.shaderModules = shaderRecords.live();
	counts.pipelines = pipelineRecords.live();
	if (timestampPipeline != 0) {
		counts.buffers -= 1;
		counts.shaderModules -= 1;
		counts.pipelines -= 1;
	}
	return counts;
}
