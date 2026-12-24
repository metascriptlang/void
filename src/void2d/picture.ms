// A picture node: a Graphics node that draws its recorded picture flattened at the device scale it
// is drawn at, re-flattened when that scale changes (Impeller tessellates each path at its
// transform's max basis length, impeller/geometry/path_component.h kDefaultCurveTolerance). It draws
// as a mask tile when it can (pictureMask.ms) and as a mesh otherwise, the mesh built when drawn.

import { Scene2D, NodeRef, GraphicsMesh, NOT_PLACED, Changed, DrawKind, graphics, dropPictureMask } from "./node";
import { Picture, FlatDraw, FlatGradient, PaintKind, flatten } from "./pictureData";
import { GraphicsOpKind, fillContoursInto, fillContoursRampInto } from "./graphics";
import { currentRenderScale } from "./draw";
import { Transform2D } from "./types";
import { glyphAtlas, isPixelExact } from "./labelText";
import {
	PICTURE_SETTLED_FRAMES, PICTURE_TOLERANCE_DEVICE_PX, MaskBox, acquirePictureMask, maskBox,
} from "./pictureMask";
import { stop } from "./stop";

function pictureMesh(n: NodeRef, call: string): GraphicsMesh {
	const i: int32 = n.liveRow(call);
	if (n.scene.kinds[i] !== DrawKind.Graphics || n.scene.meshes[n.scene.payloads[i]].picture == null) {
		stop(`${call} asked of a node that is not a picture node`);
	}
	return n.scene.meshes[n.scene.payloads[i]];
}

export function picture(this s: Scene2D, p: Picture, width: float32, height: float32): NodeRef {
	const n: NodeRef = s.graphics();
	const m: GraphicsMesh = s.meshes[s.payloads[n.liveRow("picture")]];
	m.picture = p;
	m.pictureWidth = width;
	m.pictureHeight = height;
	return n;
}

function unsettle(m: GraphicsMesh): void {
	if (m.drawnFrame >= 0) { m.stillFrames = 0; }
	dropPictureMask(m);
}

export function setPicture(this n: NodeRef, p: Picture): NodeRef {
	const m: GraphicsMesh = pictureMesh(n, "setPicture");
	const held: Picture | null = m.picture;
	if (held != null && held.hash == p.hash) { return n; }
	m.picture = p;
	unsettle(m);
	m.flatScale = 0.0;
	n.scene.markChanged(n.liveRow("setPicture"), Changed.Content);
	return n;
}

function maxBasisLength(w: Transform2D): float32 {
	const x: float32 = w.a * w.a + w.b * w.b;
	const y: float32 = w.c * w.c + w.d * w.d;
	return Math.sqrt(x > y ? x : y) as float32;
}

function maskable(m: GraphicsMesh, p: Picture): boolean { return m.antialias && p.tint != null; }

export function refinePicture(s: Scene2D, i: int32): void {
	const m: GraphicsMesh = s.meshes[s.payloads[i]];
	const p: Picture | null = m.picture;
	if (p == null) { return; }
	const scale: float32 = currentRenderScale() * maxBasisLength(s.worlds[i]);
	if (scale == m.flatScale) { return; }
	if (m.flatScale != 0.0) { unsettle(m); }
	m.flatScale = scale;
	m.mesh = [];
	m.edges = [];
	m.indices = [];
	m.fringed = false;
	m.records = [];
	m.ramps = [];
	m.placed = NOT_PLACED;
	m.meshed = false;
	m.stale = true;
	if (scale <= 0.0) { return; }
	if (!maskable(m, p)) {
		meshPicture(m, p);
		return;
	}
	let xMin: float32 = 1e30;
	let yMin: float32 = 1e30;
	let xMax: float32 = -1e30;
	let yMax: float32 = -1e30;
	for (const f of p.flatten(PICTURE_TOLERANCE_DEVICE_PX / scale)) {
		for (const q of f.points) {
			if (q.x < xMin) { xMin = q.x; }
			if (q.y < yMin) { yMin = q.y; }
			if (q.x > xMax) { xMax = q.x; }
			if (q.y > yMax) { yMax = q.y; }
		}
	}
	if (xMin > xMax) { return; }
	s.bounds[i] = { xMin: xMin, yMin: yMin, xMax: xMax, yMax: yMax };
	m.vertexCount = 0;
	m.stale = false;
}

// The tile this draw shows the picture from, or -1 with its mesh built. `plain` says the draw puts
// nothing on the picture that a tinted quad on whole device pixels cannot carry.
export function pictureTile(s: Scene2D, i: int32, world: Transform2D, plain: boolean): int32 {
	const m: GraphicsMesh = s.meshes[s.payloads[i]];
	const p: Picture | null = m.picture;
	if (p == null) { return -1; }
	if (m.drawnFrame != glyphAtlas.frame) {
		m.drawnFrame = glyphAtlas.frame;
		m.stillFrames += 1;
	}
	const still: boolean = m.stillFrames > PICTURE_SETTLED_FRAMES;
	if (still && plain && maskable(m, p) && isPixelExact(world) && currentRenderScale() * world.a == m.flatScale) {
		if (m.maskTile < 0) { m.maskTile = acquirePictureMask(glyphAtlas, p, m.flatScale, pictureBox(s, i)); }
	} else {
		dropPictureMask(m);
	}
	if (m.maskTile < 0 && !m.meshed && m.flatScale > 0.0) { meshPicture(m, p); }
	return m.maskTile;
}

export function pictureBox(s: Scene2D, i: int32): MaskBox {
	return maskBox(s.bounds[i], s.meshes[s.payloads[i]].flatScale);
}

function meshPicture(m: GraphicsMesh, p: Picture): void {
	m.meshed = true;
	const flats: FlatDraw[] = p.flatten(PICTURE_TOLERANCE_DEVICE_PX / m.flatScale);
	for (const f of flats) {
		const g: FlatGradient | null = f.gradient;
		if (g == null) {
			fillContoursInto(m, f.points, f.loopEnds, f.color, f.rule);
			continue;
		}
		const kind: GraphicsOpKind = g.kind == PaintKind.Linear ? GraphicsOpKind.LinearRamp : GraphicsOpKind.FocalRadialRamp;
		const map = { ux: g.map.a, uy: g.map.c, uc: g.map.tx, vx: g.map.b, vy: g.map.d, vc: g.map.ty };
		fillContoursRampInto(m, f.points, f.loopEnds, f.rule, map, kind, g.count, g.focal, g.ramp);
	}
}
