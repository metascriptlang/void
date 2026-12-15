import { NodeRef, GraphicsMesh, Scene2D, setPosition, setScale, setScaleX, setRotation, setBlend, remove, dispose } from "../void2d/node";
import { add, paint } from "../void2d/scene";
import { frameEnd } from "../void2d/draw";
import {
	Picture, PictureRecorder, Paint, StrokeStyle, GradientStop, moveTo, lineTo, close, drawPath, finish, solid, linear,
} from "../void2d/pictureData";
import { picture, setPicture } from "../void2d/picture";
import { setAntialias } from "../void2d/graphics";
import { PICTURE_MASK_MAX_SIDE, PICTURE_SETTLED_FRAMES, pictureMaskKey, rasterizePicture } from "../void2d/pictureMask";
import { FillRule } from "../void2d/fillTessellator";
import { glyphAtlas } from "../void2d/labelText";
import { PageKind, maskKey, packed } from "../void2d/glyphAtlas";
import { RAW_COVERAGE_FLAG, InstanceMode } from "../void2d/instance";
import { VERTEX_FLOATS } from "../void2d/displayList";
import { UI_WORDS, WORD_UI_PARAMS0, WORD_UI_ORIGIN_SIZE } from "../void2d/instanceLayout";
import { bitcastU32toF32 } from "../shader/std";
import { BlendMode } from "../gpu/state";
import { Color, rgba } from "../void2d/types";

const INK: Color = rgba(0.1, 0.2, 0.3, 1.0);

function box(r: PictureRecorder, x: float32, y: float32, w: float32, h: float32): void {
	r.moveTo(x, y);
	r.lineTo(x + w, y);
	r.lineTo(x + w, y + h);
	r.lineTo(x, y + h);
	r.close();
}

function boxes(rows: float32[][], colors: Color[]): Picture {
	const r = PictureRecorder.create();
	for (let i: int32 = 0; i < (rows.length as int32); i++) {
		box(r, rows[i][0], rows[i][1], rows[i][2], rows[i][3]);
		r.drawPath(Paint.solid(colors[i]), null, FillRule.NonZero, StrokeStyle.solidLine(1.0));
	}
	return r.finish();
}

function square(side: float32): Picture { return boxes([[1.0, 1.0, side, side]], [INK]); }

function blank(): Scene2D { return Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0)); }

function frame(s: Scene2D): void {
	s.paint(600.0, 600.0, 1.0);
	frameEnd();
	s.clearChanges();
}

function meshOf(n: NodeRef): GraphicsMesh { return n.scene.meshes[n.scene.payloads[n.id.index]]; }

function masked(n: NodeRef): boolean {
	const m: GraphicsMesh = meshOf(n);
	return m.maskTile >= 0 && !m.meshed;
}

function lane(s: Scene2D, word: int32): float32 {
	const c = s.view.context;
	return bitcastU32toF32(c.uiInstances[(c.uiInstanceTotal - 1) * UI_WORDS + word]);
}

test "a mask holds the exact area each pixel is covered by" {
	const a = rasterizePicture(boxes([[0.5, 0.25, 2.0, 1.0]], [INK]), 1.0, { x: 0, y: 0, w: 3, h: 2 });
	assert a[0] == 96 && a[1] == 191 && a[2] == 96;
	assert a[3] == 32 && a[4] == 64 && a[5] == 32;
	const twice = rasterizePicture(boxes([[0.5, 0.25, 2.0, 1.0]], [INK]), 2.0, { x: 1, y: 0, w: 4, h: 3 });
	assert twice[0] == 128 && twice[3] == 128 && twice[4] == 255 && twice[8] == 128;
}

test "overlapping loops under nonzero and a hole under evenodd cover as their rule says" {
	const r = PictureRecorder.create();
	box(r, 0.0, 0.0, 4.0, 4.0);
	box(r, 1.0, 1.0, 2.0, 2.0);
	r.drawPath(Paint.solid(INK), null, FillRule.EvenOdd, StrokeStyle.solidLine(1.0));
	const ring = rasterizePicture(r.finish(), 1.0, { x: 0, y: 0, w: 4, h: 4 });
	assert ring[0] == 255 && ring[5] == 0 && ring[10] == 0 && ring[15] == 255;
	const n = PictureRecorder.create();
	box(n, 0.0, 0.0, 4.0, 4.0);
	box(n, 1.0, 1.0, 2.0, 2.0);
	n.drawPath(Paint.solid(INK), null, FillRule.NonZero, StrokeStyle.solidLine(1.0));
	const whole = rasterizePicture(n.finish(), 1.0, { x: 0, y: 0, w: 4, h: 4 });
	for (const v of whole) { assert v == 255; }
}

test "draws of one colour composite their alphas in the mask, and one draw leaves its alpha to the tint" {
	const half: Color = { ...INK, a: 0.5 };
	const two: Picture = boxes([[0.0, 0.0, 2.0, 1.0], [1.0, 0.0, 2.0, 1.0]], [half, half]);
	const m = rasterizePicture(two, 1.0, { x: 0, y: 0, w: 3, h: 1 });
	assert m[0] == 128 && m[1] == 192 && m[2] == 128;
	assert two.tint != null && two.tint.a == 1.0;
	const one: Picture = boxes([[0.0, 0.0, 2.0, 1.0]], [half]);
	assert one.tint != null && one.tint.a == 0.5;
	assert rasterizePicture(one, 1.0, { x: 0, y: 0, w: 2, h: 1 })[0] == 255;
	assert boxes([[0.0, 0.0, 2.0, 1.0], [1.0, 0.0, 2.0, 1.0]], [INK, rgba(1.0, 0.0, 0.0, 1.0)]).tint == null;
}

test "a still one-colour picture draws as one raw-coverage quad on whole pixels and no vertices" {
	const s: Scene2D = blank();
	defer s.close();
	const n = s.picture(square(10.0), 12.0, 12.0);
	n.setPosition(20.4, 30.6);
	s.add(n);
	frame(s);
	assert masked(n);
	assert s.view.context.uiInstanceTotal == 1;
	assert (s.view.context.vertices.length as int32) <= VERTEX_FLOATS;
	assert lane(s, WORD_UI_PARAMS0) == (InstanceMode.Glyph as int32) as float32;
	assert lane(s, WORD_UI_PARAMS0 + 1) == RAW_COVERAGE_FLAG;
	assert lane(s, WORD_UI_ORIGIN_SIZE) == 21.0 && lane(s, WORD_UI_ORIGIN_SIZE + 1) == 32.0;
	assert lane(s, WORD_UI_ORIGIN_SIZE + 2) == 10.0 && lane(s, WORD_UI_ORIGIN_SIZE + 3) == 10.0;
}

test "two nodes of the same content share a tile, and moving them rasterizes nothing" {
	const s: Scene2D = blank();
	defer s.close();
	const before: int32 = glyphAtlas.rasterizations;
	const a = s.picture(square(11.0), 12.0, 12.0);
	const b = s.picture(square(11.0), 12.0, 12.0);
	s.add(a);
	s.add(b);
	frame(s);
	assert masked(a) && meshOf(a).maskTile == meshOf(b).maskTile;
	assert glyphAtlas.tiles[meshOf(a).maskTile].refs == 2;
	for (let i: int32 = 0; i < 20; i++) {
		a.setPosition((i as float32) * 0.3, (i as float32) * 0.7);
		frame(s);
		assert masked(a);
	}
	assert glyphAtlas.rasterizations == before + 1;
}

test "a picture that changes every frame stays a mesh and takes no atlas room" {
	const s: Scene2D = blank();
	defer s.close();
	const n = s.picture(square(5.0), 12.0, 12.0);
	s.add(n);
	frame(s);
	const before: int32 = glyphAtlas.rasterizations;
	const slots: int32 = glyphAtlas.tileSlots();
	for (let i: int32 = 1; i <= 200; i++) {
		n.setPicture(square(5.0 + (i as float32) * 0.01));
		frame(s);
		assert !masked(n) && meshOf(n).maskTile < 0 && meshOf(n).vertexCount >= 0;
		assert (s.view.context.vertices.length as int32) > VERTEX_FLOATS;
	}
	assert glyphAtlas.rasterizations == before && glyphAtlas.tileSlots() == slots;
}

test "a changed or rescaled picture returns to its mask after its settled frames" {
	const s: Scene2D = blank();
	defer s.close();
	const n = s.picture(square(6.0), 12.0, 12.0);
	s.add(n);
	frame(s);
	n.setPicture(square(7.0));
	for (let i: int32 = 0; i < PICTURE_SETTLED_FRAMES; i++) {
		n.setPosition(i as float32, 0.0);
		frame(s);
		assert meshOf(n).maskTile < 0;
	}
	n.setPosition(9.0, 0.0);
	frame(s);
	assert meshOf(n).maskTile >= 0;
	n.setScale(2.0);
	frame(s);
	assert meshOf(n).maskTile < 0;
}

test "what a tinted quad on whole pixels cannot carry draws as a mesh" {
	const stops: GradientStop[] = [{ offset: 0.0, color: INK }, { offset: 1.0, color: rgba(1.0, 1.0, 1.0, 1.0) }];
	const r = PictureRecorder.create();
	box(r, 0.0, 0.0, 8.0, 8.0);
	r.drawPath(Paint.linear({ a: 1.0, b: 0.0, c: 0.0, d: 1.0, tx: 0.0, ty: 0.0 }, 0.0, 0.0, 8.0, 0.0, stops), null,
		FillRule.NonZero, StrokeStyle.solidLine(1.0));
	const s: Scene2D = blank();
	defer s.close();
	const gradient = s.picture(r.finish(), 8.0, 8.0);
	const turned = s.picture(square(8.0), 12.0, 12.0);
	turned.setRotation(0.3);
	const stretched = s.picture(square(8.0), 12.0, 12.0);
	stretched.setScaleX(2.0);
	const large = s.picture(square((PICTURE_MASK_MAX_SIDE + 1) as float32), 300.0, 300.0);
	const hard = s.picture(square(8.0), 12.0, 12.0).setAntialias(false);
	const added = s.picture(square(8.0), 12.0, 12.0);
	added.setBlend(BlendMode.Add);
	for (const n of [gradient, turned, stretched, large, hard, added]) { s.add(n); }
	frame(s);
	for (const n of [gradient, turned, stretched, large, hard, added]) {
		assert meshOf(n).maskTile < 0 && meshOf(n).meshed && (meshOf(n).mesh.length as int32) > 0;
	}
	assert s.view.context.uiInstanceTotal == 0;
}

test "a picture gives its tile back when it leaves the tree and when it is destroyed" {
	const s: Scene2D = blank();
	defer s.close();
	const n = s.picture(square(13.0), 14.0, 14.0);
	s.add(n);
	frame(s);
	const tile: int32 = meshOf(n).maskTile;
	assert glyphAtlas.tiles[tile].refs == 1;
	n.remove();
	assert glyphAtlas.tiles[tile].refs == 0 && meshOf(n).maskTile < 0;
	s.add(n);
	frame(s);
	assert meshOf(n).maskTile == tile && glyphAtlas.tiles[tile].refs == 1;
	n.dispose();
	assert glyphAtlas.tiles[tile].refs == 0;
}

test "a picture's key differs by content and scale and never meets an icon's" {
	const a: uint64 = square(5.0).hash;
	assert pictureMaskKey(a, 1.0) != pictureMaskKey(a, 2.0);
	assert pictureMaskKey(a, 1.0) != pictureMaskKey(square(6.0).hash, 1.0);
	assert (pictureMaskKey(a, 1.0) & 15) == 15;
	assert (maskKey(3, 48, 48).packed() & 15) == 0;
	assert maskKey(3, 48, 48).kind == PageKind.Mask;
}
