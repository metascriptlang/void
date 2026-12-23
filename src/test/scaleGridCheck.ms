import { add, paint } from "../void2d/scene";
import { NodeRef, Scene2D } from "../void2d/node";
import { frameEnd } from "../void2d/draw";
import { vertexCount, vertexField } from "../void2d/displayList";
import { rgba, whiteTile } from "../void2d/types";
import { approx } from "./helpers";

const QUAD: int32 = 6;

function quads(s: Scene2D): int32 {
	s.paint(400.0, 300.0, 1.0);
	const count: int32 = vertexCount() / QUAD;
	frameEnd();
	s.clearChanges();
	return count;
}

function grid(s: Scene2D, w: float32, h: float32): NodeRef {
	return s.add(s.scaleGrid(whiteTile(40.0, 40.0), 10.0, 10.0, 10.0, 10.0)).setSize(w, h);
}

test "a nine-slice repeats its edges, its middle or both, and stretches the rest" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const n = grid(s, 90.0, 60.0);
	assert quads(s) == 9;
	n.setGridRepeat(true, false);
	assert quads(s) == 4 + 2 * 4 + 2 * 2 + 1;
	n.setGridRepeat(false, true);
	assert quads(s) == 8 + 4 * 2;
	n.setGridRepeat(true, true);
	assert quads(s) == 4 + 2 * 4 + 2 * 2 + 4 * 2;
	n.setGridRepeat(false, false);
	assert quads(s) == 9;
}

test "the last piece of a repeated edge is cut in the picture as on the screen" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	grid(s, 90.0, 60.0).setGridRepeat(true, false);
	s.paint(400.0, 300.0, 1.0);
	const last: int32 = 4 * QUAD;
	const whole: int32 = 3 * QUAD;
	assert approx(vertexField(whole, 0), 50.0) && approx(vertexField(whole + 1, 0), 70.0);
	assert approx(vertexField(last, 0), 70.0) && approx(vertexField(last + 1, 0), 80.0);
	const wholeU: float32 = vertexField(whole + 1, 2) - vertexField(whole, 2);
	assert approx(vertexField(last + 1, 2) - vertexField(last, 2), wholeU * 0.5);
	frameEnd();
}

test "an edge as long as its pieces takes no sliver after them, and one with no room draws none" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const n = grid(s, 80.0, 40.0).setGridRepeat(true, true);
	assert quads(s) == 4 + 2 * 3 + 2 + 3;
	n.setSize(20.0, 20.0);
	assert quads(s) == 4;
}
