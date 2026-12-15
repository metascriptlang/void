// A picture node: a Graphics node whose mesh is the recorded picture flattened at the device
// scale it is drawn at, re-flattened when that scale changes (Impeller tessellates each path at
// its transform's max basis length, impeller/geometry/path_component.h kDefaultCurveTolerance).

import { Scene2D, NodeRef, GraphicsMesh, Changed, DrawKind, graphics } from "./node";
import { Picture, FlatDraw, FlatGradient, PaintKind, flatten } from "./pictureData";
import { GraphicsOpKind, fillContoursInto, fillContoursRampInto } from "./graphics";
import { currentRenderScale } from "./draw";
import { Transform2D } from "./types";

export const PICTURE_TOLERANCE_DEVICE_PX: float32 = 0.1;

function pictureMesh(n: NodeRef, call: string): GraphicsMesh {
	const i: int32 = n.liveRow(call);
	if (n.scene.kinds[i] !== DrawKind.Graphics || n.scene.meshes[n.scene.payloads[i]].picture == null) {
		console.log(`void2d: ${call} asked of a node that is not a picture node`);
		unreachable;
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

export function setPicture(this n: NodeRef, p: Picture): NodeRef {
	const m: GraphicsMesh = pictureMesh(n, "setPicture");
	const held: Picture | null = m.picture;
	if (held != null && held.hash == p.hash) { return n; }
	m.picture = p;
	m.flatScale = 0.0;
	n.scene.markChanged(n.liveRow("setPicture"), Changed.Content);
	return n;
}

function maxBasisLength(w: Transform2D): float32 {
	const x: float32 = w.a * w.a + w.b * w.b;
	const y: float32 = w.c * w.c + w.d * w.d;
	return Math.sqrt(x > y ? x : y) as float32;
}

export function refinePicture(s: Scene2D, i: int32): void {
	const m: GraphicsMesh = s.meshes[s.payloads[i]];
	const p: Picture | null = m.picture;
	if (p == null) { return; }
	const scale: float32 = currentRenderScale() * maxBasisLength(s.worlds[i]);
	if (scale == m.flatScale) { return; }
	m.flatScale = scale;
	m.mesh = [];
	m.edges = [];
	m.fringed = false;
	m.records = [];
	m.ramps = [];
	m.stale = true;
	if (scale <= 0.0) { return; }
	const flats: FlatDraw[] = p.flatten(PICTURE_TOLERANCE_DEVICE_PX / scale);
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
