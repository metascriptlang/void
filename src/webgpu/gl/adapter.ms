import { GPUAdapterInfo, GPUDevice } from "../types.ms";
import { NativeEnvironment } from "../types/nativeHandles.ms";
import { cachedCanvas } from "../validate.ms";
import { resetBound, resetComputeBound } from "./bound";
import { closeVertexArray, openVertexArray, resetStateCache } from "./cache";
import { readFeatures } from "./capabilities";
import { GL_MAX_SAMPLES, GL_UNPACK_ALIGNMENT } from "./constants";
import { checkMirroredConstants } from "./constantsCheck";
import { readContext } from "./context";
import { checkError, clearEarlierErrors } from "./errors";
import { closeFramebuffers, openFramebuffers } from "./framebuffer";
import { resetPass } from "./passState";
import { PROFILE, enableSeamlessCubemaps } from "./profile";
import { closeDummySampler, openDummySampler } from "./sampler";
import { forgetStarted } from "./startedPrograms";
import { stop, stopOnMember } from "./stop";
import {
	oglGetInteger,
	oglLoad,
	oglLoadMissing,
	oglPixelStore,
	oglRenderer,
	oglUnload,
} from "./glCalls";

export const BACKEND = "gl";

when (webgl2) {
	export function beginUse(): void {}
	export function endUse(): void {}
} else {
	import { oglUseBegin, oglUseEnd } from "./glCalls";
	export function beginUse(): void { oglUseBegin(); }
	export function endUse(): void { oglUseEnd(); }
}

let deviceName: string = "";
let rendersOnCpu = false;

// wgpu-hal gles/adapter.rs:143 @4fb3cca, whose list holds the one name Dawn reads.
const CPU_RENDERERS: string[] = ["mesa offscreen", "swiftshader", "llvmpipe"];

export function setup(environment: NativeEnvironment): GPUDevice {
	if (oglLoad() == 0) {
		const missing: string = oglLoadMissing() as string;
		stop(`requestDevice needs a current GL context; ${missing} did not load`);
	}
	clearEarlierErrors();
	checkMirroredConstants();
	readContext();
	if (cachedCanvas().sampleCount > oglGetInteger(GL_MAX_SAMPLES)) {
		stopOnMember("NativeEnvironment.sampleCount", `${cachedCanvas().sampleCount}`);
	}
	deviceName = oglRenderer() as string;
	const renderer = deviceName.toLowerCase();
	rendersOnCpu = CPU_RENDERERS.some((name) => renderer.includes(name));
	readFeatures();
	openVertexArray();
	openFramebuffers();
	openDummySampler();
	oglPixelStore(GL_UNPACK_ALIGNMENT, 1);
	enableSeamlessCubemaps();
	resetStateCache();
	checkError("setup");
	resetPass();
	resetBound();
	resetComputeBound();
	return { id: 1, queue: { id: 1 } };
}

export function shutdown(): void {
	deviceName = "";
	closeDummySampler();
	closeFramebuffers();
	closeVertexArray();
	forgetStarted();
	oglUnload();
}

export function adapterInfo(): GPUAdapterInfo {
	return {
		backend: PROFILE,
		originTopLeft: true,
		device: deviceName,
		isFallbackAdapter: rendersOnCpu,
	};
}
