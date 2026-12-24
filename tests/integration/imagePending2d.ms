// A sprite of an image that is still loading draws nothing, its scene asks for a frame when the
// image arrives, and then it draws the image: beside a sprite that never changed, in a filtered
// group, after the retained frames in between, and across a context lost before it arrives. Lost after,
// it is clear until its file loads again (docs/ASSETS.md), and this one has no file.
when (!voidDummy && !voidVulkan && !voidGlCore && (macos || windows)) {
	import { PixelFormat, doorSetup, doorShutdown, doorSubmitFrame, doorReadTexture } from "../../src/gpu/doorGpu";
	import { RenderTarget } from "../../src/gpu/target";
	import { ImageEntry } from "../../src/assets/imageLoad";
	import { imageTexture, release } from "../../src/assets/imageTexture";
	import { LoadState, settleLoads } from "../../src/loader/load";
	import { setup2d } from "../../src/void2d/draw";
	import { void2dFrameEnd } from "../../src/void2d/batcher";
	import { Scene2D } from "../../src/void2d/node";
	import { create, close, add, prepare, drawTarget, isDirty } from "../../src/void2d/scene";
	import { colorMatrixFilter, rgba, tile } from "../../src/void2d/types";
	import { identity } from "../../src/math/math3d";

	when (macos) {
		import { metalSystemDevice } from "../../src/test/metalDevice.h";
		@compile("../../src/test/metalDevice.m");
	} else {
		import { doorSetupWith } from "../../src/gpu/doorGpu.ms";
		import { D3D12_DEBUG_LAYER } from "../../src/test/d3d12DebugLayer";
	}

	const WIDTH: int32 = 16;
	const HEIGHT: int32 = 8;

	class SlowImage extends ImageEntry {
		arrived: boolean = false;

		constructor() {
			super("slow");
			this.holders = 1;
		}

		settle(): void {
			if (!this.arrived) { return; }
			this.width = 2;
			this.height = 1;
			this.pixels = [0xFF0000FF as uint32, 0xFF00FF00 as uint32];
			this.state = LoadState.Ready;
		}
	}

	function expect(scene: Scene2D, target: RenderTarget, stage: string, wants: readonly uint32[]): void {
		scene.prepare(WIDTH as float32, HEIGHT as float32, 1.0);
		scene.drawTarget(target);
		doorSubmitFrame();
		void2dFrameEnd();
		let bytes: Vec<uint8> = new Array(WIDTH * HEIGHT * 4);
		if (doorReadTexture(target.image, 0, 0, WIDTH, HEIGHT, bytes) != 1) { throw new Error(`${stage}: no readback`); }
		const columns: int32[] = [0, 3, 5, 8, 10, 13];
		for (let i = 0; i < columns.length; i++) {
			const at = (2 * WIDTH + columns[i]) * 4;
			const got = (bytes[at] as uint32) | ((bytes[at + 1] as uint32) << 8) | ((bytes[at + 2] as uint32) << 16);
			if (got != wants[i]) { throw new Error(`${stage}: column ${columns[i]} is ${got}, not ${wants[i]}`); }
		}
		if (scene.isDirty()) { throw new Error(`${stage}: a drawn scene is dirty`); }
	}

	function openDoor(): void {
		when (macos) {
			const device = metalSystemDevice();
			if (device == null) { throw new Error("Metal device unavailable"); }
			doorSetup(device, null, 2, 0, 1);
		} else {
			doorSetupWith({ device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1, warp: true, debug: D3D12_DEBUG_LAYER });
		}
	}

	// What a host does once its context is lost (host/bridge.c voidRestoreContextIfLost).
	function expectAfterLoss(scene: Scene2D, stage: string, wants: readonly uint32[]): void {
		doorShutdown();
		openDoor();
		if (!scene.isDirty()) { throw new Error(`${stage}: a lost context left the scene clean`); }
		const target = RenderTarget.allocate(WIDTH, HEIGHT, PixelFormat.Rgba8, false);
		defer target.close();
		expect(scene, target, stage, wants);
	}

	function run(): void {
		openDoor();
		defer doorShutdown();
		setup2d();
		const slow = new SlowImage();
		const made = imageTexture(slow);
		if (!made.ok) { throw new Error("a pending image was refused"); }
		const first = RenderTarget.allocate(WIDTH, HEIGHT, PixelFormat.Rgba8, false);
		const scene = Scene2D.create(rgba(0.0, 0.0, 1.0, 1.0));
		defer scene.close();
		scene.add(scene.sprite(tile(made.value.texture, 4.0, 4.0)).at(0.0, 0.0));
		const still = scene.rect(4.0, 4.0, rgba(1.0, 1.0, 1.0, 1.0)).at(5.0, 0.0);
		scene.add(still);
		const group = scene.group();
		scene.add(group);
		group.addChild(scene.sprite(tile(made.value.texture, 4.0, 4.0)).at(10.0, 0.0));
		// The filter adds blue to what it covers, so an unfiltered sprite would show.
		group.setFilter(colorMatrixFilter(identity(), rgba(0.0, 0.0, 1.0, 0.0)));
		const blue: uint32 = 0xFF0000;
		const white: uint32 = 0xFFFFFF;
		const without: uint32[] = [blue, blue, white, white, blue, blue];
		const shown: uint32[] = [0x0000FF, 0x00FF00, white, white, 0xFF00FF, 0xFFFF00];
		expect(scene, first, "loading", without);
		expect(scene, first, "still loading", without);
		first.close();
		expectAfterLoss(scene, "lost while loading", without);
		const target = RenderTarget.allocate(WIDTH, HEIGHT, PixelFormat.Rgba8, false);
		slow.arrived = true;
		if (scene.isDirty()) { throw new Error("the scene is dirty before settleLoads"); }
		if (settleLoads() != 0 || !scene.isDirty()) { throw new Error("an arrived image left the scene clean"); }
		expect(scene, target, "arrived", shown);
		expect(scene, target, "kept", shown);
		target.close();
		expectAfterLoss(scene, "lost once shown", without);
		made.value.release();
		console.log("PASS image pending 2d: clear while loading, then the image in a sprite and in a filtered group, clear again once the context is lost");
	}

	run();
} else {
	console.log("SKIP image pending 2d: this check reads back on Metal and D3D12");
}
