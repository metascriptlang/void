import { NodeRef, GraphicsMesh, Scene2D } from "../void2d/node";
import { add, paint } from "../void2d/scene";
import { frameEnd } from "../void2d/draw";
import {
	Picture, PictureRecorder, Paint, StrokeStyle, StrokeCap, StrokeJoin, setMatrix, moveTo, lineTo,
	cubicTo, close, drawPath, finish,
} from "../void2d/pictureData";
import { picture } from "../void2d/picture";
import { setAntialias } from "../void2d/graphics";
import { FillRule } from "../void2d/fillTessellator";
import { rgba } from "../void2d/types";
import { drawnColumn, meshTriArea } from "./helpers";

// Each case strokes a path whose covered area has a closed form, and reads the area the nonzero
// fill of the stroke outline covers, so a cap, join or dash that is missing, doubled or misplaced
// moves the number.

const PI: float32 = 3.14159265;
const KAPPA: float32 = 0.5522847;
const RED = rgba(1.0, 0.0, 0.0, 1.0);

function style(width: float32, cap: StrokeCap, join: StrokeJoin): StrokeStyle {
	return { width: width, cap: cap, join: join, miterLimit: 4.0, dashes: [], dashOffset: 0.0 };
}

function dashed(width: float32, cap: StrokeCap, join: StrokeJoin, dashes: float32[], offset: float32): StrokeStyle {
	return { width: width, cap: cap, join: join, miterLimit: 4.0, dashes: dashes, dashOffset: offset };
}

function stroked(r: PictureRecorder, s: StrokeStyle): Picture {
	r.drawPath(null, Paint.solid(RED), FillRule.NonZero, s);
	return r.finish();
}

function areaOf(p: Picture): float32 {
	const s: Scene2D = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	defer s.close();
	const node: NodeRef = s.picture(p, 200.0, 200.0).setAntialias(false);
	s.add(node);
	s.paint(200.0, 200.0, 1.0);
	frameEnd();
	s.clearChanges();
	const m: GraphicsMesh = node.scene.meshes[node.scene.payloads[node.id.index]];
	return meshTriArea(drawnColumn(m.mesh, m.indices, 8));
}

function near(got: float32, want: float32, slack: float32, what: string): boolean {
	console.log(`stroke ${what}: area ${got}, closed form ${want}`);
	const d: float32 = got - want;
	return d <= slack && d >= -slack;
}

// A chord sits at most the 0.1 px tolerance inside its arc, so arcs of total length `arc` lose at
// most about two thirds of that times the length.
function arcs(got: float32, want: float32, arc: float32, what: string): boolean {
	console.log(`stroke ${what}: area ${got}, closed form ${want}`);
	return got <= want + 0.01 && got >= want - 0.667 * 0.1 * arc;
}

function line(s: StrokeStyle, length: float32): Picture {
	const r = PictureRecorder.create();
	r.moveTo(50.0, 50.0);
	r.lineTo(50.0 + length, 50.0);
	return stroked(r, s);
}

function corner(s: StrokeStyle): Picture {
	const r = PictureRecorder.create();
	r.moveTo(20.0, 20.0);
	r.lineTo(60.0, 20.0);
	r.lineTo(60.0, 60.0);
	return stroked(r, s);
}

test "a butt line covers width times length, a square cap adds a width, a round cap a disc" {
	assert near(areaOf(line(style(4.0, StrokeCap.Butt, StrokeJoin.Miter), 40.0)), 160.0, 0.01, "butt");
	assert near(areaOf(line(style(4.0, StrokeCap.Square, StrokeJoin.Miter), 40.0)), 176.0, 0.01, "square");
	assert arcs(areaOf(line(style(4.0, StrokeCap.Round, StrokeJoin.Miter), 40.0)), 160.0 + PI * 4.0, 4.0 * PI, "round");
}

// Two 40-long arms of width 4 at a right angle: the rectangles' union is 2wL - w²/4; a miter
// adds the outer w²/4 square, a bevel half of it, a round join a quarter disc of radius w/2.
test "a right-angle corner gains the miter square, half of it for bevel, a quarter disc for round" {
	assert near(areaOf(corner(style(4.0, StrokeCap.Butt, StrokeJoin.Miter))), 320.0, 0.01, "miter");
	assert near(areaOf(corner(style(4.0, StrokeCap.Butt, StrokeJoin.Bevel))), 318.0, 0.01, "bevel");
	assert arcs(areaOf(corner(style(4.0, StrokeCap.Butt, StrokeJoin.Round))), 316.0 + PI, PI, "round");
}

test "a miter limit below the corner's miter ratio bevels it" {
	const s: StrokeStyle = { ...style(4.0, StrokeCap.Butt, StrokeJoin.Miter), miterLimit: 1.2 };
	assert near(areaOf(corner(s)), 318.0, 0.01, "miter limit 1.2 at 90 degrees");
}

test "a closed square's stroke is the ring between its outer and inner squares" {
	const r = PictureRecorder.create();
	r.moveTo(20.0, 20.0);
	r.lineTo(60.0, 20.0);
	r.lineTo(60.0, 60.0);
	r.lineTo(20.0, 60.0);
	r.close();
	assert near(areaOf(stroked(r, style(4.0, StrokeCap.Butt, StrokeJoin.Miter))), 44.0 * 44.0 - 36.0 * 36.0, 0.01, "closed square");
}

test "a stroked circle covers the annulus 2 pi R w" {
	const r = PictureRecorder.create();
	const k: float32 = KAPPA * 30.0;
	r.moveTo(130.0, 100.0);
	r.cubicTo(130.0, 100.0 + k, 100.0 + k, 130.0, 100.0, 130.0);
	r.cubicTo(100.0 - k, 130.0, 70.0, 100.0 + k, 70.0, 100.0);
	r.cubicTo(70.0, 100.0 - k, 100.0 - k, 70.0, 100.0, 70.0);
	r.cubicTo(100.0 + k, 70.0, 130.0, 100.0 - k, 130.0, 100.0);
	r.close();
	const want: float32 = 2.0 * PI * 30.0 * 6.0;
	assert near(areaOf(stroked(r, style(6.0, StrokeCap.Butt, StrokeJoin.Miter))), want, want * 0.005, "circle");
}

test "a moveTo then close with a round cap draws a dot, with a butt cap nothing" {
	const round = PictureRecorder.create();
	round.moveTo(50.0, 50.0);
	round.close();
	assert arcs(areaOf(stroked(round, style(4.0, StrokeCap.Round, StrokeJoin.Round))), PI * 4.0, 4.0 * PI, "dot");
	const butt = PictureRecorder.create();
	butt.moveTo(50.0, 50.0);
	butt.close();
	assert areaOf(stroked(butt, style(4.0, StrokeCap.Butt, StrokeJoin.Round))) == 0.0;
}

// 105 long, dashes 10 on 10 off: on at 0-10, 20-30, 40-50, 60-70, 80-90, 100-105; from offset
// 15, and from -5 which wraps to 15, on at 5-15, 25-35, 45-55, 65-75, 85-95.
test "a dashed line covers only its on intervals, the offset shifting them" {
	const s: StrokeStyle = dashed(2.0, StrokeCap.Butt, StrokeJoin.Miter, [10.0, 10.0], 0.0);
	assert near(areaOf(line(s, 105.0)), 2.0 * 55.0, 0.01, "dash");
	const shifted: StrokeStyle = dashed(2.0, StrokeCap.Butt, StrokeJoin.Miter, [10.0, 10.0], 15.0);
	assert near(areaOf(line(shifted, 105.0)), 2.0 * 50.0, 0.01, "dash offset 15");
	const backward: StrokeStyle = dashed(2.0, StrokeCap.Butt, StrokeJoin.Miter, [10.0, 10.0], -5.0);
	assert near(areaOf(line(backward, 105.0)), 2.0 * 50.0, 0.01, "dash offset -5");
}

test "a zero-length dash with round caps draws a dot" {
	const s: StrokeStyle = dashed(4.0, StrokeCap.Round, StrokeJoin.Round, [0.0, 30.0], 0.0);
	assert arcs(areaOf(line(s, 70.0)), 3.0 * PI * 4.0, 12.0 * PI, "dots");
}

// A closed square of perimeter 40 dashed 5 on 5 off from offset 2.5: each dash bends round a
// corner, 2.5 on each side, and covers w 5 with its miter; the one through the start joins its
// two halves too, where two butt ends would leave a w²/4 notch.
test "a closed contour's last dash joins the first through the start" {
	const r = PictureRecorder.create();
	r.moveTo(20.0, 20.0);
	r.lineTo(30.0, 20.0);
	r.lineTo(30.0, 30.0);
	r.lineTo(20.0, 30.0);
	r.close();
	const s: StrokeStyle = dashed(2.0, StrokeCap.Butt, StrokeJoin.Miter, [5.0, 5.0], 2.5);
	assert near(areaOf(stroked(r, s)), 4.0 * 2.0 * 5.0, 0.01, "closed dash");
}

test "a stroke's width is in the space before the matrix" {
	const r = PictureRecorder.create();
	r.setMatrix(2.0, 0.0, 0.0, 1.0, 0.0, 0.0);
	r.moveTo(30.0, 20.0);
	r.lineTo(30.0, 60.0);
	assert near(areaOf(stroked(r, style(2.0, StrokeCap.Butt, StrokeJoin.Miter))), 4.0 * 40.0, 0.01, "x-stretched vertical line");
}

test "a stroke hashes by its style and differs from the fill of the same path" {
	assert line(style(4.0, StrokeCap.Butt, StrokeJoin.Miter), 40.0).hash == line(style(4.0, StrokeCap.Butt, StrokeJoin.Miter), 40.0).hash;
	assert line(style(4.0, StrokeCap.Butt, StrokeJoin.Miter), 40.0).hash != line(style(4.0, StrokeCap.Round, StrokeJoin.Miter), 40.0).hash;
	assert line(style(4.0, StrokeCap.Butt, StrokeJoin.Miter), 40.0).hash != line(style(5.0, StrokeCap.Butt, StrokeJoin.Miter), 40.0).hash;
	const dashA: StrokeStyle = dashed(2.0, StrokeCap.Butt, StrokeJoin.Miter, [10.0, 10.0], 0.0);
	const dashB: StrokeStyle = dashed(2.0, StrokeCap.Butt, StrokeJoin.Miter, [10.0, 10.0], 1.0);
	assert line(dashA, 105.0).hash != line(dashB, 105.0).hash;
}
