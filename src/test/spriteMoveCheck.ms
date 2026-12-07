import { add, paint } from "../void2d/scene";
import { Scene2D, NodeRef } from "../void2d/node";
import { frameEnd } from "../void2d/draw";
import { spriteInstanceCount, spriteInstanceField } from "../void2d/displayList";
import { REC_SPRITE_FLOATS } from "../void2d/instanceLayout";
import { rgba, whiteTile } from "../void2d/types";

const W: float32 = 400.0;
const H: float32 = 300.0;
const COUNT: int32 = 1100;

function frame(s: Scene2D): Vec<float64> {
	s.paint(W, H, 1.0);
	let out: Vec<float64> = [];
	for (let i: int32 = 0; i < spriteInstanceCount(); i++) {
		for (let f: int32 = 0; f < REC_SPRITE_FLOATS; f++) { out.push(spriteInstanceField(i, f)); }
	}
	frameEnd();
	s.clearChanges();
	return out;
}

function fullFrame(s: Scene2D): Vec<float64> {
	s.view.context.painted = false;
	s.view.viewInit = false;
	return frame(s);
}

function identical(a: Vec<float64>, b: Vec<float64>): boolean {
	if (a.length != b.length) { return false; }
	for (let k: int32 = 0; k < (a.length as int32); k++) {
		if (a[k] != b[k]) { return false; }
	}
	return true;
}

function build(): [Scene2D, Vec<NodeRef>] {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	let nodes: Vec<NodeRef> = [];
	for (let k: int32 = 0; k < COUNT; k++) {
		const n = s.sprite(whiteTile(8.0, 8.0)).at((k % 40) as float32 * 9.0, (k / 40) as float32 * 9.0);
		s.add(n);
		nodes.push(n);
	}
	frame(s);
	return [s, nodes];
}

test "sprites that only moved are rewritten in place, even on a mostly dirty frame" {
	const [s, nodes] = build();
	for (let k: int32 = 0; k < COUNT; k++) {
		nodes[k].setPosition((k % 40) as float32 * 9.0 + 1.5, (k / 40) as float32 * 9.0 + 2.5);
	}
	const patches: int32 = s.patches;
	const moved = frame(s);
	assert s.patches == patches + 1;
	assert s.retiled == COUNT && s.repainted == 0;
	assert identical(moved, fullFrame(s));
}

test "a moved sprite that leaves the cull rect re-records the frame" {
	const [s, nodes] = build();
	nodes[5].setPosition(-500.0, 10.0);
	const patches: int32 = s.patches;
	const moved = frame(s);
	assert s.patches == patches && s.retiled == 0;
	assert identical(moved, fullFrame(s));
	nodes[5].setPosition(20.0, 10.0);
	const back = frame(s);
	assert s.patches == patches && s.retiled == 0;
	assert identical(back, fullFrame(s));
}

test "a sprite moved across a clip is not rewritten" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const panel = s.mask(40.0, 40.0).at(10.0, 10.0);
	const inside = s.sprite(whiteTile(8.0, 8.0)).at(4.0, 4.0);
	panel.addChild(inside);
	s.add(panel);
	s.add(s.sprite(whiteTile(8.0, 8.0)).at(100.0, 100.0));
	frame(s);
	inside.setPosition(60.0, 4.0);
	const out = frame(s);
	assert s.retiled == 0;
	assert identical(out, fullFrame(s));
	inside.setPosition(6.0, 6.0);
	const back = frame(s);
	assert s.retiled == 0;
	assert identical(back, fullFrame(s));
}
