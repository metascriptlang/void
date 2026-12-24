import { NodeRef, Scene2D, setPosition, setRotation, setScale, setScaleX } from "../void2d/node";
import { add, paint } from "../void2d/scene";
import { frameEnd } from "../void2d/draw";
import {
	fillCircle, fillRing, fillRoundedRect, setAntialias, strokeLine,
} from "../void2d/graphics";
import { DrawContext2D, Pipeline, VERTEX_FLOATS, pipelineAt } from "../void2d/displayList";
import { InstanceMode } from "../void2d/instance";
import {
	WORD_UI_BORDERS, WORD_UI_ORIGIN_SIZE, WORD_UI_PARAMS0, WORD_UI_UV_RADII,
} from "../void2d/instanceLayout";
import { bitcastU32toF32 } from "../shader/std";
import { Color, rgba, vec2 } from "../void2d/types";

const INK: Color = rgba(0.1, 0.2, 0.3, 1.0);
const TURN: float32 = 6.2831853;

function drawn(shape: (g: NodeRef) => void, place: (g: NodeRef) => void, dpi: float32): DrawContext2D {
	const s: Scene2D = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const g: NodeRef = s.graphics();
	shape(g);
	place(g);
	s.add(g);
	s.paint(600.0, 600.0, dpi);
	frameEnd();
	return s.view.context;
}

// Whether the first instance holds these lanes from `word` on.
function holds(c: DrawContext2D, word: int32, expected: float32[]): boolean {
	for (let i: int32 = 0; i < expected.length; i++) {
		if (bitcastU32toF32(c.uiInstances[word + i]) != expected[i]) { return false; }
	}
	return true;
}

function byFormula(c: DrawContext2D): boolean {
	return c.uiInstanceTotal == 1 && (c.points.length as int32) <= VERTEX_FLOATS;
}

function byMesh(c: DrawContext2D): boolean {
	return c.uiInstanceTotal == 0 && (c.points.length as int32) > VERTEX_FLOATS;
}

function circle(g: NodeRef): void { g.fillCircle(20.0, 30.0, 8.0, INK); }
function still(g: NodeRef): void {}

test "a circle, a rounded rect and a full ring are one box each, turned and scaled alike" {
	const disc = drawn(circle, still, 1.0);
	assert byFormula(disc);
	assert holds(disc, WORD_UI_PARAMS0, [(InstanceMode.Box as int32) as float32]);
	assert holds(disc, WORD_UI_ORIGIN_SIZE, [12.0, 22.0, 16.0, 16.0]);
	assert holds(disc, WORD_UI_UV_RADII, [8.0, 8.0, 8.0, 8.0]);
	const card = drawn((g) => { g.fillRoundedRect(4.0, 6.0, 40.0, 24.0, 5.0, INK); },
		(g) => { g.setRotation(0.7); g.setScale(2.5); }, 2.0);
	assert byFormula(card);
	assert holds(card, WORD_UI_UV_RADII, [5.0, 5.0, 5.0, 5.0]);
	const ring = drawn((g) => { g.fillRing(20.0, 20.0, 10.0, 6.0, 0.0, TURN, INK); }, still, 1.0);
	assert byFormula(ring);
	assert holds(ring, WORD_UI_BORDERS, [4.0, 4.0, 4.0, 4.0]);
}

test "a map that turns a circle into an ellipse keeps the mesh" {
	assert byMesh(drawn(circle, (g) => { g.setScaleX(1.2); }, 1.0));
}

test "a dot under three device pixels and a band under one keep the mesh" {
	const dot = (g: NodeRef): void => { g.fillCircle(20.0, 30.0, 1.0, INK); };
	assert byMesh(drawn(dot, still, 1.0));
	assert byFormula(drawn(dot, still, 2.0));
	const band = (g: NodeRef): void => { g.fillRing(20.0, 20.0, 10.0, 9.4, 0.0, TURN, INK); };
	assert byMesh(drawn(band, still, 1.0));
	assert byFormula(drawn(band, still, 2.0));
	assert byMesh(drawn((g) => { g.fillRing(20.0, 20.0, 5.0, 1.0, 0.0, TURN, INK); }, still, 1.0));
}

test "a part of a ring and a shape with hard edges keep the mesh" {
	assert byMesh(drawn((g) => { g.fillRing(20.0, 20.0, 10.0, 6.0, 0.0, 3.0, INK); }, still, 1.0));
	assert byMesh(drawn((g) => { g.setAntialias(false); circle(g); }, still, 1.0));
}

function oneMeshDraw(c: DrawContext2D): boolean {
	return byMesh(c) && c.commandTotal == 1 && pipelineAt(c.commands, 0) != Pipeline.Ui;
}

test "circles between lines, or beside one too small, are one mesh draw with them" {
	assert oneMeshDraw(drawn((g) => {
		g.strokeLine(vec2(0.0, 0.0), vec2(40.0, 40.0), 3.0, INK);
		circle(g);
		g.strokeLine(vec2(40.0, 0.0), vec2(0.0, 40.0), 3.0, INK);
	}, still, 1.0));
	assert oneMeshDraw(drawn((g) => { circle(g); g.fillCircle(60.0, 30.0, 1.0, INK); }, still, 1.0));
}
