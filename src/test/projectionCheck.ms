// A node with a CSS 3D transform: perspective(1000px) rotateY(20deg) about its centre, as Neon
// composes it (T(c) * M * T(-c)). The expectations are the CSS matrices multiplied out here in
// float64, apart from void2d's homography code, and the drawn draw records with no GPU.

import { NodeRef, Scene2D } from "../void2d/node";
import "../void2d/scene";
import { getBounds } from "../void2d/render";
import { begin2d, finishRecording, drawRect, setHomography, clearHomography } from "../void2d/draw";
import {
	commandField, commandHomography, commandProgram, currentContext,
	CMD_KIND, CMD_PIPELINE, CommandKind, Program2D,
} from "../void2d/displayList";
import { COMMAND_FLOATS } from "../void2d/commandFields";
import {
	Homography2D, INFINITE_COORDINATE, clippedBounds, homographyOfMatrix3d, inverseHomography,
} from "../void2d/homography";
import { Bounds2D, Color, emptyBounds, rgba, vec2 } from "../void2d/types";
import { BlendMode } from "../gpu/state";

const CARD_X: float64 = 60.0;
const CARD_Y: float64 = 40.0;
const CARD_W: float64 = 200.0;
const CARD_H: float64 = 120.0;
const DEPTH: float64 = 1000.0;
const ANGLE: float64 = 20.0 * Math.PI / 180.0;
const RED: Color = rgba(0.9, 0.2, 0.2, 1.0);
const BLUE: Color = rgba(0.2, 0.3, 0.9, 1.0);

// a * b, both 4x4 column-major as CSS matrix3d lists them.
function mul4(a: float64[], b: float64[]): float64[] {
	const out: float64[] = [];
	for (let col: int32 = 0; col < 4; col++) {
		for (let row: int32 = 0; row < 4; row++) {
			let sum: float64 = 0.0;
			for (let k: int32 = 0; k < 4; k++) { sum += a[k * 4 + row] * b[col * 4 + k]; }
			out.push(sum);
		}
	}
	return out;
}

function translate(x: float64, y: float64): float64[] {
	return [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, x, y, 0.0, 1.0];
}

function tilt(): float64[] {
	const perspective: float64[] = [
		1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, -1.0 / DEPTH, 0.0, 0.0, 0.0, 1.0,
	];
	const c: float64 = Math.cos(ANGLE);
	const s: float64 = Math.sin(ANGLE);
	const rotateY: float64[] = [c, 0.0, -s, 0.0, 0.0, 1.0, 0.0, 0.0, s, 0.0, c, 0.0, 0.0, 0.0, 0.0, 1.0];
	return mul4(mul4(translate(CARD_W / 2.0, CARD_H / 2.0), mul4(perspective, rotateY)),
		translate(-CARD_W / 2.0, -CARD_H / 2.0));
}

// A card point (u, v) from the centre, where the tilt draws it on the screen.
function drawnX(u: float64): float64 {
	const w: float64 = 1.0 + Math.sin(ANGLE) * u / DEPTH;
	return CARD_X + CARD_W / 2.0 + Math.cos(ANGLE) * u / w;
}

function drawnY(u: float64, v: float64): float64 {
	const w: float64 = 1.0 + Math.sin(ANGLE) * u / DEPTH;
	return CARD_Y + CARD_H / 2.0 + v / w;
}

struct Card {
	card: NodeRef;
	left: NodeRef;
	right: NodeRef;
}

function tiltedCard(s: Scene2D): Card {
	const card = s.group().at(CARD_X as float32, CARD_Y as float32);
	const left = s.rect((CARD_W / 2.0) as float32, CARD_H as float32, RED);
	const right = s.rect((CARD_W / 2.0) as float32, CARD_H as float32, BLUE)
		.at((CARD_W / 2.0) as float32, 0.0);
	card.addChild(left);
	card.addChild(right);
	s.add(card);
	card.setTransform3d(tilt());
	return { card: card, left: left, right: right };
}

function near(a: float32, b: float64, within: float64): boolean {
	const d: float64 = (a as float64) - b;
	return d <= within && d >= -within;
}

test "the tilt draws the near edge taller than the far one and getBounds is the drawn quad" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const c = tiltedCard(s);
	assert c.card.scene.projected(c.card.id.index);
	let b: Bounds2D = emptyBounds();
	c.card.getBounds(b);
	const hu: float64 = CARD_W / 2.0;
	const hv: float64 = CARD_H / 2.0;
	assert near(b.xMin, drawnX(-hu), 0.001);
	assert near(b.xMax, drawnX(hu), 0.001);
	assert near(b.yMin, drawnY(-hu, -hv), 0.001);
	assert near(b.yMax, drawnY(-hu, hv), 0.001);
	const nearHeight: float64 = drawnY(-hu, hv) - drawnY(-hu, -hv);
	const farHeight: float64 = drawnY(hu, hv) - drawnY(hu, -hv);
	assert nearHeight > CARD_H && farHeight < CARD_H;
	let rightBounds: Bounds2D = emptyBounds();
	c.right.getBounds(rightBounds);
	assert near(rightBounds.xMin, drawnX(0.0), 0.001);
	assert near(rightBounds.xMax, drawnX(hu), 0.001);
	assert near(rightBounds.yMin, drawnY(0.0, -hv), 0.001);
}

test "a hit follows the drawn plane: the drawn near corner reaches the child there, the flat far corner misses" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const c = tiltedCard(s);
	const hu: float64 = CARD_W / 2.0;
	const hv: float64 = CARD_H / 2.0;
	const nearCorner = vec2((drawnX(-hu) + 1.5) as float32, (drawnY(-hu, -hv) + 1.5) as float32);
	assert nearCorner.y < (CARD_Y as float32);
	assert c.left.hitTest(nearCorner);
	assert !c.right.hitTest(nearCorner);
	const flatFarCorner = vec2((CARD_X + CARD_W - 2.0) as float32, (CARD_Y + 1.0) as float32);
	assert !c.right.hitTest(flatFarCorner);
	assert !c.left.hitTest(flatFarCorner);
	const farInside = vec2((drawnX(hu) - 2.0) as float32, (CARD_Y + CARD_H / 2.0) as float32);
	assert c.right.hitTest(farInside);
	c.card.setTransform3d(null);
	assert !s.projected(c.card.id.index);
	assert c.right.hitTest(flatFarCorner);
}

test "a plane turned past the eye clips at w = 0: the part behind draws and hits nowhere" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const card = s.rect(200.0, 100.0, RED).at(0.0, 0.0);
	s.add(card);
	// w = 1 - x / 100: the plane meets the eye at x = 100 and is behind it past that.
	card.setTransform3d([
		1.0, 0.0, 0.0, -0.01, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0,
	]);
	let b: Bounds2D = emptyBounds();
	card.getBounds(b);
	assert b.xMin == 0.0 && b.xMax == INFINITE_COORDINATE;
	assert card.hitTest(vec2(50.0, 50.0));
	// Only x = 150, at w = -0.5, maps to (-300, 50), so no point in front of the eye is drawn there.
	assert !card.hitTest(vec2(-300.0, 50.0));
}

test "a 3D transform with no perspective joins the local matrix and draws with no target" {
	begin2d(320.0, 200.0, 1.0);
	finishRecording();
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	const card = s.rect(100.0, 100.0, RED).at(10.0, 10.0);
	s.add(card);
	card.setTransform3d(mul4(translate(5.0, 0.0), [
		2.0, 0.0, 0.0, 0.0, 0.0, 2.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0,
	]));
	assert !s.projected(card.id.index);
	let b: Bounds2D = emptyBounds();
	card.getBounds(b);
	assert b.xMin == 15.0 && b.xMax == 215.0 && b.yMin == 10.0 && b.yMax == 210.0;
}

test "clippedBounds of a plane in front of the eye is its corners' box, and of one behind it nothing" {
	const h: Homography2D = homographyOfMatrix3d(tilt());
	let b: Bounds2D = emptyBounds();
	clippedBounds(h, { xMin: 0.0, yMin: 0.0, xMax: 200.0, yMax: 120.0 }, b);
	assert near(b.xMin, drawnX(-CARD_W / 2.0) - CARD_X, 0.001);
	assert near(b.xMax, drawnX(CARD_W / 2.0) - CARD_X, 0.001);
	assert near(b.yMin, drawnY(-CARD_W / 2.0, -CARD_H / 2.0) - CARD_Y, 0.001);
	const inv: Homography2D = inverseHomography(h);
	let p = vec2(b.xMin, 60.0);
	assert h.unproject(p) && near(p.x, 0.0, 0.001) && near(p.y, 60.0, 0.001);
	assert inv.determinant() != 0.0;
	let none: Bounds2D = emptyBounds();
	const behind: Homography2D = {
		a: 1.0, b: 0.0, c: 0.0, d: 1.0, tx: 0.0, ty: 0.0, g: 0.0, h: 0.0, i: -1.0,
	};
	clippedBounds(behind, { xMin: 0.0, yMin: 0.0, xMax: 10.0, yMax: 10.0 }, none);
	assert none == emptyBounds();
}

test "a vertex run under setHomography records the projective program and its rows" {
	begin2d(320.0, 200.0, 1.0);
	const m: Homography2D = homographyOfMatrix3d(tilt());
	setHomography(m);
	drawRect(vec2(0.0, 0.0), vec2(100.0, 100.0), RED, BlendMode.Alpha);
	clearHomography();
	drawRect(vec2(0.0, 0.0), vec2(10.0, 10.0), BLUE, BlendMode.Alpha);
	finishRecording();
	const ctx = currentContext();
	const programs: int32[] = [];
	for (let i: int32 = 0; i < ctx.commandTotal; i++) {
		if ((commandField(i, CMD_KIND) as int32) != (CommandKind.Draw as int32)) { continue; }
		programs.push(commandProgram(commandField(i, CMD_PIPELINE) as int32, ctx.commands, i * COMMAND_FLOATS));
		if (programs.length == 1) { assert commandHomography(ctx.commands, i * COMMAND_FLOATS) == m; }
	}
	assert programs.length == 2;
	assert programs[0] == (Program2D.VertexProjective as int32);
	assert programs[1] == (Program2D.VertexPlain as int32);
}
