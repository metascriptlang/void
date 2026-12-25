// Run in a process of its own (tests/isolated): it sets the door's device up.
//
// Metal: a screen cleared in a pass of its own holds that colour when the next pass draws, and only a
// crowd of sprites asks for it.

import { clearsApart } from "../../src/void2d/draw/replay";

when (macos && !voidDummy && !voidGlCore && !voidVulkan) {
	import { doorEndPass, doorReadTexture, doorSubmitFrame } from "../../src/gpu/doorGpu";
	import { DOOR_STAT_PASSES, countedThisFrame } from "../../src/gpu/doorGpu/stats";
	import { openScreenPass } from "../../src/gpu/doorGpu/passes";
	import { PixelFormat } from "../../src/gpu/door";
	import { RenderTarget } from "../../src/gpu/target";
	import { nativeTexture } from "../../src/webgpu/metal/backend.ms";
	import { closeTestDevice, openTestDevice } from "../../src/test/drawHelpers";

	const SIDE: int32 = 64;

	// How many passes the frame took, and the screen's first texel.
	function shown(red: float64, apart: boolean): [int32, uint32] {
		const screen = RenderTarget.allocate(SIDE, SIDE, PixelFormat.Rgba8, true);
		openScreenPass({
			width: SIDE, height: SIDE, sampleCount: 1, renderView: nativeTexture({ id: screen.image }),
			resolveView: null, depthStencilView: null,
		}, { r: red, g: 0, b: 1, a: 1 }, apart);
		doorEndPass();
		const took: int32 = countedThisFrame(DOOR_STAT_PASSES) as int32;
		doorSubmitFrame();
		let texel: Vec<uint8> = new Array(4);
		doorReadTexture(screen.image, 5, 5, 1, 1, texel);
		return [took, (texel[0] as uint32) | ((texel[2] as uint32) << 8)];
	}

	test "a screen cleared apart holds the clear in the pass that draws, frame after frame" {
		openTestDevice();
		defer closeTestDevice();
		const [together, first] = shown(1.0, false);
		const [apart, second] = shown(0.0, true);
		const [again, third] = shown(1.0, false);
		assert first == 0xFFFF && second == 0xFF00 && third == 0xFFFF;
		assert apart == together + 1 && again == together, `${together} ${apart} ${again} passes`;
	}

	test "only a crowd of sprites has the screen cleared apart" {
		assert !clearsApart(0) && !clearsApart(8191) && clearsApart(8192);
	}
} else {
	test "no other backend clears the screen apart" { assert !clearsApart(1 << 20); }
}
