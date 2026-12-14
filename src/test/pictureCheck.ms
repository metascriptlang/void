import { NodeRef, GraphicsMesh, Scene2D } from "../void2d/node";
import { add, paint, isDirty } from "../void2d/scene";
import { frameEnd } from "../void2d/draw";
import {
	Picture, PictureRecorder, Paint, StrokeStyle, FlatDraw, flatten, setMatrix, moveTo, lineTo,
	cubicTo, close, drawPath, finish,
} from "../void2d/pictureData";
import { PICTURE_TOLERANCE_DEVICE_PX, picture, setPicture } from "../void2d/picture";
import { setAntialias } from "../void2d/graphics";
import { FillRule } from "../void2d/fillTessellator";
import { rgba } from "../void2d/types";
import { meshTriArea } from "./helpers";

const KAPPA: float32 = 0.5522847;
const RED = rgba(1.0, 0.0, 0.0, 1.0);

function circle(r: PictureRecorder, cx: float32, cy: float32, radius: float32): void {
	const k: float32 = KAPPA * radius;
	r.moveTo(cx + radius, cy);
	r.cubicTo(cx + radius, cy + k, cx + k, cy + radius, cx, cy + radius);
	r.cubicTo(cx - k, cy + radius, cx - radius, cy + k, cx - radius, cy);
	r.cubicTo(cx - radius, cy - k, cx - k, cy - radius, cx, cy - radius);
	r.cubicTo(cx + k, cy - radius, cx + radius, cy - k, cx + radius, cy);
	r.close();
}

function disc(radius: float32): Picture {
	const r = PictureRecorder.create();
	circle(r, 20.0, 20.0, radius);
	r.drawPath(Paint.solid(RED), null, FillRule.NonZero, StrokeStyle.solidLine(1.0));
	return r.finish();
}

function pointCount(flats: FlatDraw[]): int32 {
	let n: int32 = 0;
	for (const f of flats) { n += f.points.length as int32; }
	return n;
}

test "a 16 times finer tolerance flattens into at most about 4 times the points (Wang's bound)" {
	const p = disc(10.0);
	const coarse: int32 = pointCount(p.flatten(0.4));
	const fine: int32 = pointCount(p.flatten(0.025));
	console.log(`picture flatten: points at 0.4 = ${coarse}, at 0.025 = ${fine}`);
	assert fine > coarse;
	assert fine <= coarse * 4 + 8;
}

test "the same recording hashes the same and a moved point hashes differently" {
	assert disc(10.0).hash == disc(10.0).hash;
	assert disc(10.0).hash != disc(10.5).hash;
}

test "setMatrix maps the points that follow, before flattening" {
	const r = PictureRecorder.create();
	r.setMatrix(2.0, 0.0, 0.0, 2.0, 5.0, 7.0);
	r.moveTo(0.0, 0.0);
	r.lineTo(10.0, 0.0);
	r.lineTo(0.0, 10.0);
	r.close();
	r.drawPath(Paint.solid(RED), null, FillRule.NonZero, StrokeStyle.solidLine(1.0));
	const flats: FlatDraw[] = r.finish().flatten(0.1);
	assert (flats.length as int32) == 1 && (flats[0].points.length as int32) == 3;
	assert flats[0].points[1].x == 25.0 && flats[0].points[1].y == 7.0;
	assert flats[0].points[2].x == 5.0 && flats[0].points[2].y == 27.0;
}

test "a line after close starts its subpath at the closed one's start" {
	const r = PictureRecorder.create();
	r.moveTo(0.0, 0.0);
	r.lineTo(10.0, 0.0);
	r.lineTo(10.0, 10.0);
	r.close();
	r.lineTo(-10.0, 0.0);
	r.lineTo(-10.0, -10.0);
	r.close();
	r.drawPath(Paint.solid(RED), null, FillRule.NonZero, StrokeStyle.solidLine(1.0));
	const flat: FlatDraw = r.finish().flatten(0.1)[0];
	assert (flat.loopEnds.length as int32) == 2 && flat.loopEnds[0] == 3 && flat.loopEnds[1] == 6;
	assert flat.points[3].x == 0.0 && flat.points[3].y == 0.0;
}

// A chord sits at most `tolerance` inside the curve, so the flattened disc loses at most about
// two thirds of tolerance times the perimeter.
function coversDisc(n: NodeRef, radius: float32, tolerance: float32): boolean {
	const ideal: float32 = 3.1415927 * radius * radius;
	const area: float32 = meshTriArea(geometry(n).mesh);
	return area <= ideal * 1.001 && area >= ideal - 0.667 * tolerance * 6.2831853 * radius;
}

function geometry(n: NodeRef): GraphicsMesh { return n.scene.meshes[n.scene.payloads[n.id.index]]; }

function frame(s: Scene2D, dpi: float32): void {
	s.paint(200.0, 200.0, dpi);
	frameEnd();
	s.clearChanges();
}

test "a picture node flattens at the device scale it draws at and covers the disc's area" {
	const s: Scene2D = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	defer s.close();
	const node = s.picture(disc(10.0), 40.0, 40.0).setAntialias(false);
	s.add(node);
	frame(s, 1.0);
	const atOne: int32 = geometry(node).vertexCount;
	assert coversDisc(node, 10.0, PICTURE_TOLERANCE_DEVICE_PX);
	frame(s, 1.0);
	assert geometry(node).vertexCount == atOne;
	frame(s, 4.0);
	const atFour: int32 = geometry(node).vertexCount;
	console.log(`picture node: vertices at dpi 1 = ${atOne}, at dpi 4 = ${atFour}`);
	assert atFour > atOne;
	assert coversDisc(node, 10.0, PICTURE_TOLERANCE_DEVICE_PX / 4.0);
}

test "setPicture with the same content leaves the scene clean, new content dirties it" {
	const s: Scene2D = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	defer s.close();
	const node = s.picture(disc(10.0), 40.0, 40.0).setAntialias(false);
	s.add(node);
	frame(s, 1.0);
	node.setPicture(disc(10.0));
	assert !s.isDirty();
	node.setPicture(disc(12.0));
	assert s.isDirty();
	frame(s, 1.0);
	assert coversDisc(node, 12.0, PICTURE_TOLERANCE_DEVICE_PX);
}
