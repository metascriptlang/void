// A browser frees a GPU object when destroy is called and not when a reference to it goes, and refuses a
// submit that names a destroyed one. So what a program destroys is gone once the commands that name it are
// submitted, a resized page keeps one set of screen attachments, a pass keeps no samples it has resolved,
// and the screen has a depth buffer only when the app asks for one (VOID_SCREEN_DEPTH=1), on WebGL2 too.
import { gfxSetup, setScreenDepth } from "../../src/host/gpu";
import { doorDevice } from "../../src/gpu/doorGpu";
import { commit, endPass } from "../../src/gpu/door";
import { beginScreenPass } from "../../src/gpu/target";
import { GPUBufferUsage, GPUTextureUsage } from "../../src/webgpu/types";
import {
	copyTextureToBuffer, createBuffer, createCommandEncoder, createTexture, destroy, finish, submit,
} from "../../src/webgpu/device";
import { voidCaptureEnvInt, voidCaptureExit } from "../capture/capture.h";
import { voidRunConfigured } from "../harness/window";
import {
	voidPageAlive, voidPageAttachments, voidPageDepths, voidPageErrors, voidPageResize, voidPageSamplesStored,
	voidPageWatch,
} from "./pageMemory.h";

const LABEL = "pageMemory";
const RESIZES: int32 = 5;
const LAST: int32 = RESIZES + 10;
const withDepth: boolean = voidCaptureEnvInt("VOID_SCREEN_DEPTH", 0) != 0;
let drawn: int32 = 0;
let kept: int32 = 0;
let failed: boolean = false;

function expect(what: string, found: int32, wanted: int32): void {
	if (found == wanted) { return; }
	failed = true;
	console.log(`FAIL page memory: ${what}: ${found}, not ${wanted}`);
}

function init(): void {
	if (withDepth) { setScreenDepth(true); }
	gfxSetup();
}

// Destroys a texture and a buffer between the copy that names them and its submit.
function destroyRecorded(): void {
	const device = doorDevice();
	const texture = device.createTexture({
		label: LABEL,
		size: { width: 64, height: 64, depthOrArrayLayers: 1 },
		format: "rgba8unorm",
		usage: GPUTextureUsage.COPY_SRC | GPUTextureUsage.TEXTURE_BINDING,
		sampleCount: 1, dimension: null, mipLevelCount: 1, textureBindingViewDimension: null,
	});
	const buffer = device.createBuffer({
		label: LABEL, size: 64 * 256, usage: GPUBufferUsage.COPY_DST as int32, transient: false,
	});
	const encoder = device.createCommandEncoder();
	encoder.copyTextureToBuffer(
		{ texture, mipLevel: 0, origin: { x: 0, y: 0, z: 0 } },
		{ buffer, offset: 0, bytesPerRow: 256, rowsPerImage: 64 },
		{ width: 64, height: 64, depthOrArrayLayers: 1 },
	);
	expect("made under the label", voidPageAlive(LABEL), 2);
	texture.destroy();
	buffer.destroy();
	device.queue.submit(encoder.finish());
	expect("alive after destroy and the submit", voidPageAlive(LABEL), 0);
}

function frame(): void {
	when (webgpu) {
		if (drawn == 0) { destroyRecorded(); }
	}
	beginScreenPass({ x: 0.0, y: 0.5, z: 0.0, w: 1.0 });
	endPass();
	commit();
	drawn++;
	if (drawn == 2) {
		kept = voidPageAttachments();
		expect("the screen's depth buffers", voidPageDepths(), withDepth ? 1 : 0);
	}
	if (drawn >= 2 && drawn < 2 + RESIZES) { voidPageResize(160 + drawn * 16, 120); }
	if (drawn < LAST) { return; }
	expect("attachments after the resizes", voidPageAttachments(), kept);
	expect("passes that stored the samples they resolved", voidPageSamplesStored(), 0);
	expect("errors", voidPageErrors(), 0);
	if (!failed) { console.log(`PASS page memory: ${kept} screen attachments`); }
	voidCaptureExit(failed ? 1 : 0);
}

voidPageWatch();
voidRunConfigured(160, 120, 4, 0, init, frame);
