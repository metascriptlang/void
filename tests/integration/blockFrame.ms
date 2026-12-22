import { gfxSetup } from "../../src/host/gpu";
import { PixelFormat, commit, endPass, makeLevelView } from "../../src/gpu/door";
import { blockFormatOn } from "../../src/gpu/doorGpu.ms";
import { Texture, TextureError } from "../../src/gpu/texture";
import { SWAPCHAIN_LAYOUT, beginScreenPass } from "../../src/gpu/target";
import { DrawContext, linearClampSampler, withUniformCapacity } from "../../src/void3d/draw";
import { ScaledCopy, drawScaledCopy, empty, makeScreenTriangle } from "../../src/void3d/screenFx";
import { CHAIN_COLOURS, SOLID_BLOCKS, chainTexture, solidTexture } from "../../src/test/blockImages";
import {
	voidCaptureBackend, voidCaptureExit, voidCaptureGrab, voidCapturePixel,
} from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

// One compressed image a frame, stretched over the screen: every format this device has, then each
// level of a BC1 chain. The colour read back is the one its blocks were written for.
interface Shown {
	name: string;
	texture: Texture;
	level: int32;
	colour: int32[];
}

const SIDE: int32 = 64;
let context: DrawContext | null = null;
let copy: ScaledCopy | null = null;
let triangle: uint32 = 0;
const shown: Shown[] = [];
let at: int32 = 0;

function fail(message: string): void {
	console.log(`FAIL compressed blocks: ${message}`);
	voidCaptureExit(1);
}

function made(name: string, result: Result<Texture, TextureError>): Texture {
	if (!result.ok) { fail(`${name}: ${result.error.toString()}`); unreachable; }
	return result.value;
}

function init(): void {
	gfxSetup();
	if (voidCaptureBackend() == 0) { fail("no capture backend"); }
	context = DrawContext.withUniformCapacity(0);
	copy = ScaledCopy.empty();
	triangle = makeScreenTriangle();
	for (const solid of SOLID_BLOCKS) {
		const name = solid.format.toString();
		if (!blockFormatOn(solid.format)) { console.log(`compressed blocks: no ${name} here`); continue; }
		shown.push({
			name: name, texture: made(name, solidTexture(solid)), level: 0,
			colour: [solid.red, solid.green, solid.blue],
		});
	}
	if (!blockFormatOn(PixelFormat.Bc1)) { return; }
	const chain = made("chain", chainTexture(4));
	for (let level = 0; level < 4; level++) {
		shown.push({ name: `level ${level}`, texture: chain, level: level, colour: CHAIN_COLOURS[level] });
	}
}

function frame(): void {
	if (shown.length == 0) { fail("this device has no compressed format"); return; }
	if (context === null || copy === null) { unreachable; }
	const one = shown[at];
	beginScreenPass({ x: 0.0, y: 0.0, z: 0.0, w: 1.0 });
	drawScaledCopy(copy, makeLevelView(one.texture.image, one.level), context.linearClampSampler(),
		triangle, SIDE, SIDE, false, SWAPCHAIN_LAYOUT);
	endPass();
	commit();
	if (voidCaptureGrab(0) == 0) { fail("readback failed"); }
	const rgb: int64 = voidCapturePixel(0, SIDE / 2, SIDE / 2) >> 8;
	const read: int32[] = [((rgb >> 16) & 0xFF) as int32, ((rgb >> 8) & 0xFF) as int32, (rgb & 0xFF) as int32];
	for (let i = 0; i < 3; i++) {
		if (Math.abs(read[i] - one.colour[i]) > 3) {
			fail(`${one.name} drew ${read.join(",")}, not ${one.colour.join(",")}`);
			return;
		}
	}
	at += 1;
	if (at < (shown.length as int32)) { return; }
	console.log(`PASS compressed blocks: ${shown.map((s) => s.name).join(" ")}`);
	voidCaptureExit(0);
}

voidRunConfigured(SIDE, SIDE, 1, 0, init, frame);
