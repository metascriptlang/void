// Run in a process of its own (tests/isolated): it sets the door's device up.
//
// Metal: a frame that draws into the window's drawable starts on the GPU once the last such frame ended,
// though they share nothing, and frames that draw only into textures of their own overlap.

when (macos && !voidDummy && !voidGlCore && !voidVulkan) {
	import { doorEndPass, doorSubmitFrame } from "../../src/gpu/doorGpu";
	import { openScreenPass } from "../../src/gpu/doorGpu/passes";
	import { PixelFormat } from "../../src/gpu/door";
	import { RenderTarget } from "../../src/gpu/target";
	import { Scene2D } from "../../src/void2d/node";
	import { add, close, drawTarget, prepare } from "../../src/void2d/scene";
	import { frameEnd, setup2d } from "../../src/void2d/draw";
	import { rgba } from "../../src/void2d/types";
	import { nativeCommandBuffer, nativeTexture } from "../../src/webgpu/metal/backend.ms";
	import { closeTestDevice, openTestDevice } from "../../src/test/drawHelpers";

	@compile("./framesInTurn.m");
	@include("./framesInTurn.h");
	extern function framesInTurnKeep(index: int32, commandBuffer: Ptr<void>): void;
	extern function framesInTurnGap(): float64;

	const SIDE: int32 = 2048;
	const LAYERS: int32 = 600;

	function layers(): Scene2D {
		const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
		for (let i: int32 = 0; i < LAYERS; i++) {
			s.add(s.rect(SIDE as float32, SIDE as float32, rgba(1.0, 0.0, 0.0, 0.5)));
		}
		return s;
	}

	function draw(index: int32, s: Scene2D, target: RenderTarget, screen: RenderTarget | null): void {
		s.prepare(SIDE as float32, SIDE as float32, 1.0);
		if (screen != null) {
			openScreenPass({
				width: SIDE, height: SIDE, sampleCount: 1, renderView: nativeTexture({ id: screen.image }),
				resolveView: null, depthStencilView: null,
			}, { r: 0, g: 0, b: 0, a: 1 });
			doorEndPass();
		}
		s.drawTarget(target);
		framesInTurnKeep(index, nativeCommandBuffer());
		doorSubmitFrame();
		frameEnd();
	}

	// Seconds from the end of the first of two heavy frames to the start of the second.
	function gapBetween(onScreen: boolean): float64 {
		const targets: RenderTarget[] = [];
		const screens: RenderTarget[] = [];
		const scenes: Scene2D[] = [];
		for (let i: int32 = 0; i < 2; i++) {
			targets.push(RenderTarget.allocate(SIDE, SIDE, PixelFormat.Rgba8, true));
			screens.push(RenderTarget.allocate(SIDE, SIDE, PixelFormat.Rgba8, true));
			scenes.push(layers());
		}
		for (let i: int32 = 0; i < 2; i++) {
			draw(i, scenes[i], targets[i], onScreen ? screens[i] : null);
		}
		const gap: float64 = framesInTurnGap();
		for (const s of scenes) { s.close(); }
		return gap;
	}

	test "two frames with a drawable each do not overlap on the GPU, and two without do" {
		openTestDevice();
		defer closeTestDevice();
		setup2d();
		const shown: float64 = gapBetween(true);
		assert shown >= 0.0, `the second began ${-shown * 1000.0} ms before the first ended`;
		const offscreen: float64 = gapBetween(false);
		assert offscreen < 0.0, `the second waited ${offscreen * 1000.0} ms after the first`;
	}
}
