// Run in a process of its own (tests/isolated): it sets the door's device up.
//
// Draws that take their instances or vertices from one stream bind that stream once and start inside it, and each still
// draws its own: the pixels are read back on every real backend, because where a draw starts is the backend's to honour.

import { doorBindStats, doorReadTexture, doorSubmitFrame } from "../../src/gpu/doorGpu";
import { RenderTarget } from "../../src/gpu/target";
import { PixelFormat } from "../../src/gpu/door";
import { Scene2D, NodeRef, setColorAdd } from "../../src/void2d/node";
import { create, add, prepare, drawTarget, close } from "../../src/void2d/scene";
import { setup2d, frameEnd, drawCallCount } from "../../src/void2d/draw";
import { fillTriangle } from "../../src/void2d/graphics";
import { rgba, vec2 } from "../../src/void2d/types";
import { closeTestDevice, openTestDevice } from "../../src/test/drawHelpers";

const W: int32 = 128;
const H: int32 = 96;
const COLUMNS: int32 = 16;
const STEP: int32 = 8;

struct Drawn {
	draws: int32;
	binds: int64;
	wrongPixels: int32;
}

// One frame of `count` marks, each its own draw because its added colour differs.
function drawn(count: int32, triangles: boolean): Drawn {
	const target = RenderTarget.allocate(W, H, PixelFormat.Rgba8, true);
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	for (let i: int32 = 0; i < count; i++) {
		const red: float32 = i % 2 == 0 ? 1.0 : 0.0;
		const colour = rgba(red, 1.0 - red, 0.0, 1.0);
		let mark: NodeRef = s.rect(6.0, 6.0, colour);
		if (triangles) {
			mark = s.graphics();
			mark.fillTriangle(vec2(0.0, 0.0), vec2(14.0, 0.0), vec2(0.0, 14.0), colour);
		}
		mark.at(((i % COLUMNS) * STEP) as float32, ((i / COLUMNS) * STEP * 2) as float32);
		mark.setColorAdd(rgba(0.0, 0.0, ((i + 1) as float32) / 255.0, 0.0));
		s.add(mark);
	}
	const before: int64 = doorBindStats().bindCalls;
	s.prepare(W as float32, H as float32, 1.0);
	s.drawTarget(target);
	doorSubmitFrame();
	const draws: int32 = drawCallCount();
	frameEnd();
	const binds: int64 = doorBindStats().bindCalls - before;
	let wrong: int32 = 0;
	when (!voidDummy) {
		let out: Vec<uint8> = new Array(W * H * 4);
		doorReadTexture(target.image, 0, 0, W, H, out);
		for (let i: int32 = 0; i < count; i++) {
			const at: int32 = (((i / COLUMNS) * STEP * 2 + 3) * W + (i % COLUMNS) * STEP + 3) * 4;
			const red: uint8 = (i % 2 == 0 ? 255 : 0) as uint8;
			if (out[at] != red || out[at + 1] != 255 - red || out[at + 2] != ((i + 1) as uint8)) { wrong++; }
		}
	}
	s.close();
	return { draws: draws, binds: binds, wrongPixels: wrong };
}

test "many draws of one instance stream bind it as often as two do" {
	openTestDevice();
	defer closeTestDevice();
	setup2d();
	const many = drawn(48, false);
	const two = drawn(2, false);
	assert many.draws == 48 && two.draws == 2;
	assert many.wrongPixels == 0 && two.wrongPixels == 0;
	assert many.binds == two.binds;
}

test "many draws of one vertex stream bind it as often as two do" {
	openTestDevice();
	defer closeTestDevice();
	setup2d();
	const many = drawn(48, true);
	const two = drawn(2, true);
	assert many.draws == 48 && two.draws == 2;
	assert many.wrongPixels == 0 && two.wrongPixels == 0;
	assert many.binds == two.binds;
}
