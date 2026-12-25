// Run in a process of its own (tests/isolated): it sets the door's device up.
//
// Metal: a list written whole again goes into the buffer it stands in once the GPU is done with
// every frame that read it, the one right after a part of it was sent too, and into a second one while
// a frame still does, whose pixels keep what the list held.

when (macos && !voidDummy && !voidGlCore && !voidVulkan) {
	import { doorReadTexture, doorSubmitFrame } from "../../src/gpu/doorGpu";
	import { PixelFormat } from "../../src/gpu/door";
	import { RenderTarget } from "../../src/gpu/target";
	import { Scene2D, NodeRef } from "../../src/void2d/node";
	import { add, close, drawTarget, prepare } from "../../src/void2d/scene";
	import { frameEnd, setup2d } from "../../src/void2d/draw";
	import { Color, rgba } from "../../src/void2d/types";
	import { LIST_UI, listAt } from "../../src/void2d/batcher/lists";
	import { bufferRecords } from "../../src/webgpu/pool";
	import { NO_BUFFER, buffers } from "../../src/webgpu/metal/buffer";
	import { mtlWaitFrame } from "../../src/webgpu/metal/metal.h";
	import { currentFrame } from "../../src/webgpu/validate";
	import { closeTestDevice, openTestDevice } from "../../src/test/drawHelpers";

	const SIDE: int32 = 2048;
	const LAYERS: int32 = 600;
	const RED: Color = rgba(1.0, 0.0, 0.0, 0.5);
	const BLUE: Color = rgba(0.0, 0.0, 1.0, 0.5);
	const GREEN: Color = rgba(0.0, 1.0, 0.0, 0.5);

	function layers(s: Scene2D, ink: Color): NodeRef[] {
		const out: NodeRef[] = [];
		for (let i: int32 = 0; i < LAYERS; i++) {
			const r = s.rect(SIDE as float32, SIDE as float32, ink);
			s.add(r);
			out.push(r);
		}
		return out;
	}

	function draw(s: Scene2D, target: RenderTarget): void {
		s.prepare(SIDE as float32, SIDE as float32, 1.0);
		s.drawTarget(target);
		doorSubmitFrame();
		frameEnd();
	}

	function corner(target: RenderTarget): uint32 {
		let out: Vec<uint8> = new Array(4);
		doorReadTexture(target.image, 5, 5, 1, 1, out);
		return (out[0] as uint32) | ((out[2] as uint32) << 8);
	}

	function copies(s: Scene2D): int32 {
		const slot = bufferRecords.slotIndex(listAt(s.view.context.id).buf[LIST_UI]);
		return buffers[slot].natives[1] == NO_BUFFER ? 1 : 2;
	}

	test "a list rewritten when no frame reads it keeps its buffer, and one a frame reads keeps its pixels" {
		openTestDevice();
		defer closeTestDevice();
		setup2d();
		const first = RenderTarget.allocate(SIDE, SIDE, PixelFormat.Rgba8, true);
		const second = RenderTarget.allocate(SIDE, SIDE, PixelFormat.Rgba8, true);
		const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
		const nodes = layers(s, RED);
		draw(s, first);
		assert corner(first) == 0xFF;
		for (const n of nodes) { n.setColor(BLUE); }
		draw(s, first);
		assert corner(first) == 0xFF00;
		assert copies(s) == 1;
		nodes[0].setColor(GREEN);
		draw(s, first);
		mtlWaitFrame(currentFrame() - 1);
		for (const n of nodes) { n.setColor(RED); }
		draw(s, first);
		assert corner(first) == 0xFF;
		assert copies(s) == 1;
		for (const n of nodes) { n.setColor(BLUE); }
		draw(s, first);
		for (const n of nodes) { n.setColor(RED); }
		draw(s, second);
		assert copies(s) == 2;
		assert corner(first) == 0xFF00 && corner(second) == 0xFF;
		s.close();
	}
}
