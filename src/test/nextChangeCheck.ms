import { NodeRef, Scene2D } from "../void2d/node";
import "../void2d/scene";
import { cursorShown, labelTexts } from "../void2d/labelText";
import { Tile, rgba, whiteTile } from "../void2d/types";
import { approx } from "./helpers";

const white = rgba(1.0, 1.0, 1.0, 1.0);
const EARLY: float32 = 0.0005;

function fresh(): Scene2D { return Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)); }

function caretOn(n: NodeRef): boolean {
	return cursorShown(labelTexts[n.scene.payloads[n.id.index]]);
}

function frames(count: int32): Tile[] {
	let out: Tile[] = [];
	for (let i: int32 = 0; i < count; i++) { out.push(whiteTile(8.0, 8.0)); }
	return out;
}

test "a scene with nothing blinking or playing has no change due" {
	const s = fresh();
	s.add(s.label("still", 10.0, white));
	s.add(s.rect(4.0, 4.0, white));
	assert s.nextChangeSeconds() == (Infinity as float32);
}

test "a caret flips exactly at the change it reports, not before" {
	const s = fresh();
	const n = s.label("hello", 10.0, white).setCursorIndex(2, white).setCursorBlinkTime(0.5);
	s.add(n);
	s.tick(0.2);
	assert approx(s.nextChangeSeconds(), 0.3);
	const shown: boolean = caretOn(n);
	s.tick(s.nextChangeSeconds() - EARLY);
	assert caretOn(n) == shown;
	s.tick(s.nextChangeSeconds());
	assert caretOn(n) != shown;
}

test "a caret flips at the reported time wherever float32 rounding leaves its clock" {
	const s = fresh();
	const n = s.label("hello", 10.0, white).setCursorIndex(2, white).setCursorBlinkTime(0.53);
	s.add(n);
	for (let k: int32 = 0; k < 64; k++) {
		s.tick(0.0137 * (((k % 7) + 1) as float32));
		const shown: boolean = caretOn(n);
		s.tick(s.nextChangeSeconds());
		assert caretOn(n) != shown;
	}
	s.tick(3600.3);
	for (let k: int32 = 0; k < 4; k++) {
		const shown: boolean = caretOn(n);
		s.tick(s.nextChangeSeconds());
		assert caretOn(n) != shown;
	}
}

test "a hidden or steady caret has no change due" {
	const s = fresh();
	s.add(s.label("a", 10.0, white).setCursorIndex(-1, white));
	s.add(s.label("b", 10.0, white).setCursorIndex(0, white).setCursorBlinkTime(0.0));
	assert s.nextChangeSeconds() == (Infinity as float32);
}

test "an Anim changes frame at the reported time, scaled by its speed" {
	const s = fresh();
	const a = s.anim(frames(3), 10.0).setSpeed(2.0);
	s.add(a);
	s.tick(0.03);
	assert approx(s.nextChangeSeconds(), 0.02);
	s.tick(s.nextChangeSeconds() - EARLY);
	assert a.animFrames().frameIndex() == 0;
	s.tick(s.nextChangeSeconds());
	assert a.animFrames().frameIndex() == 1;
}

test "an Anim changes frame at the reported time wherever float32 rounding leaves its carry" {
	const s = fresh();
	const a = s.anim(frames(3), 10.0);
	s.add(a);
	for (let k: int32 = 0; k < 200; k++) {
		s.tick(0.0011 * (((k % 13) + 1) as float32));
		const shown: int32 = a.animFrames().frameIndex();
		s.tick(s.nextChangeSeconds());
		assert a.animFrames().frameIndex() != shown;
	}
}

test "a paused, stopped one-shot, single-frame or still Anim has no change due" {
	const s = fresh();
	s.add(s.anim(frames(3), 10.0).setPaused(true));
	s.add(s.anim(frames(1), 10.0));
	s.add(s.anim(frames(3), 10.0).setSpeed(0.0));
	const once = s.anim(frames(2), 10.0).setLooping(false);
	s.add(once);
	s.tick(0.5);
	assert once.animFrames().frameIndex() == 1;
	assert s.nextChangeSeconds() == (Infinity as float32);
}

test "the scene reports the soonest of its carets and Anims" {
	const s = fresh();
	s.add(s.label("hello", 10.0, white).setCursorIndex(1, white).setCursorBlinkTime(0.5));
	s.add(s.anim(frames(2), 4.0));
	assert approx(s.nextChangeSeconds(), 0.25);
	s.tick(0.25);
	assert approx(s.nextChangeSeconds(), 0.25);
	s.tick(0.1);
	assert approx(s.nextChangeSeconds(), 0.15);
}
