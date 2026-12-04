import { Scene2D } from "../void2d/node";
import "../void2d/scene";
import { Tile, rgba, whiteTile } from "../void2d/types";

function fresh(): Scene2D { return Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)); }

function frames(count: int32): Tile[] {
	let out: Tile[] = [];
	for (let i: int32 = 0; i < count; i++) { out.push(whiteTile(8.0, 8.0)); }
	return out;
}

test "a looping Anim counts every cycle it completes, several in one long tick" {
	const s = fresh();
	const a = s.anim(frames(3), 10.0);
	s.add(a);
	s.tick(0.35);
	assert a.animFrames().cycles == 1;
	assert a.animFrames().frameIndex() == 0;
	s.tick(1.0);
	assert a.animFrames().cycles == 4;
	assert a.animFrames().frameIndex() == 1;
	assert !a.animFrames().ended;
}

test "a tick of exactly one cycle completes one cycle and shows the frame it started on" {
	const s = fresh();
	const a = s.anim(frames(2), 8.0);
	s.add(a);
	s.tick(0.25);
	assert a.animFrames().cycles == 1;
	assert a.animFrames().frameIndex() == 0;
}

test "a one-shot Anim ends once, after its last frame's delay, and stays ended" {
	const s = fresh();
	const a = s.anim(frames(3), 10.0).setLooping(false);
	s.add(a);
	s.tick(0.25);
	assert a.animFrames().frameIndex() == 2;
	assert !a.animFrames().ended;
	assert a.animFrames().cycles == 0;
	s.tick(0.1);
	assert a.animFrames().ended;
	assert a.animFrames().cycles == 1;
	assert a.animFrames().frameIndex() == 2;
	s.tick(5.0);
	assert a.animFrames().cycles == 1;
	assert a.animFrames().frameIndex() == 2;
}

test "restarting an ended one-shot lets it end again, and looping it resumes play" {
	const s = fresh();
	const a = s.anim(frames(3), 10.0).setLooping(false);
	s.add(a);
	s.tick(1.0);
	assert a.animFrames().ended;
	a.setFrame(0);
	assert !a.animFrames().ended;
	s.tick(1.0);
	assert a.animFrames().ended;
	assert a.animFrames().cycles == 2;
	a.setLooping(true);
	s.tick(0.1);
	assert a.animFrames().frameIndex() == 0;
	assert a.animFrames().cycles == 3;
}
