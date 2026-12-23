import { Vec3 } from "../../math/math3d";
import { ParticleSystem } from "../../particles/system";
import { TrailChains, TrailVertex, buildTrails } from "../../particles/trail";
import { NodeRef } from "../node";
import { fillTexTriangles } from "../graphics";
import { Tile, Vec2, Color, rgba, vec2 } from "../types";
import { ParticleEmitter2D } from "./state";

const MITER_LIMIT: float32 = 4.0;

function flat(p: Vec3): Vec2 {
	return vec2(p.x, -p.y);
}

// The left normal of a to b, zero when they meet.
function normalOf(a: Vec2, b: Vec2): Vec2 {
	const dx: float32 = b.x - a.x;
	const dy: float32 = b.y - a.y;
	const len: float32 = Math.sqrt(dx * dx + dy * dy) as float32;
	if (len < 1e-6) { return vec2(0.0, 0.0); }
	return vec2(-dy / len, dx / len);
}

// Where vertex k of chain [start, end) sits its edges: its half width along the mitre of its
// two segments.
function offsetAt(chains: TrailChains, start: int32, end: int32, k: int32): Vec2 {
	const p: Vec2 = flat(chains.vertices[k].position);
	const before: Vec2 = k > start
		? normalOf(flat(chains.vertices[k - 1].position), p)
		: vec2(0.0, 0.0);
	const after: Vec2 = k + 1 < end
		? normalOf(p, flat(chains.vertices[k + 1].position))
		: vec2(0.0, 0.0);
	let mx: float32 = before.x + after.x;
	let my: float32 = before.y + after.y;
	const len: float32 = Math.sqrt(mx * mx + my * my) as float32;
	const half: float32 = chains.vertices[k].width * 0.5;
	if (len < 1e-6) {
		const side: Vec2 = after.x != 0.0 || after.y != 0.0 ? after : before;
		return vec2(side.x * half, side.y * half);
	}
	mx = mx / len;
	my = my / len;
	const edge: Vec2 = after.x != 0.0 || after.y != 0.0 ? after : before;
	const cosine: float32 = mx * edge.x + my * edge.y;
	const scale: float32 = cosine > 1.0 / MITER_LIMIT ? 1.0 / cosine : MITER_LIMIT;
	return vec2(mx * half * scale, my * half * scale);
}

function corner(this ref e: ParticleEmitter2D, p: Vec2, uv: Vec2, c: Color): void {
	e.points.push(p);
	e.uvs.push(uv);
	e.colors.push(c);
}

export function redrawTrails(this ref e: ParticleEmitter2D, k: int32): void {
	const sys: ParticleSystem = e.effect.systems[e.trailSystems[k]];
	const node: NodeRef = e.trailNodes[k];
	const t: Tile = e.trailTiles[k];
	node.clear();
	buildTrails(sys, e.chains);
	e.points.length = 0;
	e.uvs.length = 0;
	e.colors.length = 0;
	const du: float32 = t.u1 - t.u0;
	for (let c = 0; c < e.chains.chainCount(); c++) {
		const start: int32 = e.chains.starts[c];
		const end: int32 = e.chains.chainEnd(c);
		for (let v = start; v + 1 < end; v++) {
			const va: TrailVertex = e.chains.vertices[v];
			const vb: TrailVertex = e.chains.vertices[v + 1];
			const a: Vec2 = flat(va.position);
			const b: Vec2 = flat(vb.position);
			const oa: Vec2 = offsetAt(e.chains, start, end, v);
			const ob: Vec2 = offsetAt(e.chains, start, end, v + 1);
			const ua: float32 = t.u0 + va.u * du;
			const ub: float32 = t.u0 + vb.u * du;
			const ca: Color = rgba(va.color.r, va.color.g, va.color.b, va.color.a);
			const cb: Color = rgba(vb.color.r, vb.color.g, vb.color.b, vb.color.a);
			const al: Vec2 = vec2(a.x + oa.x, a.y + oa.y);
			const ar: Vec2 = vec2(a.x - oa.x, a.y - oa.y);
			const bl: Vec2 = vec2(b.x + ob.x, b.y + ob.y);
			const br: Vec2 = vec2(b.x - ob.x, b.y - ob.y);
			e.corner(al, vec2(ua, t.v0), ca);
			e.corner(ar, vec2(ua, t.v1), ca);
			e.corner(br, vec2(ub, t.v1), cb);
			e.corner(al, vec2(ua, t.v0), ca);
			e.corner(br, vec2(ub, t.v1), cb);
			e.corner(bl, vec2(ub, t.v0), cb);
		}
	}
	if ((e.points.length as int32) > 0) { node.fillTexTriangles(t, e.points, e.uvs, e.colors); }
}
