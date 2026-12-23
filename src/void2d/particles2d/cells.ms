import { sinf, cosf } from "../../math/mat4";
import {
	RenderMode, RenderAlignment, RendererModule, SimulationSpace,
} from "../../particles/asset";
import { unitDraw } from "../../particles/curve";
import {
	ParticleSystem, POS_X, POS_Y, MOVE_X, MOVE_Y, ROT_Z, SIZE_X, SIZE_Y, COLOR_R, COLOR_G, COLOR_B,
	COLOR_A, FRAME, DRAW_FLIP_U, DRAW_FLIP_V,
} from "../../particles/system";
import { NodeRef } from "../node";
import { Tile, Transform2D, Vec2, rgba, vec2 } from "../types";
import { ParticleEmitter2D } from "./state";
import { redrawTrails } from "./trails";

function isFreeform(r: Borrow<RendererModule>): boolean {
	return r.renderMode == RenderMode.Stretch && r.freeformStretching;
}

// How far the node's frame turns what it draws on screen, clockwise.
function nodeTurn(n: NodeRef): float32 {
	const origin: Vec2 = n.localToGlobal(vec2(0.0, 0.0));
	const across: Vec2 = n.localToGlobal(vec2(1.0, 0.0));
	if (across.y == origin.y) { return across.x >= origin.x ? 0.0 : 3.1415927; }
	return Math.atan2((across.y - origin.y) as float64, (across.x - origin.x) as float64) as float32;
}

// The factor that brings a quad of size w x h whose larger side lies outside [lo, hi] to the limit.
function sizeFit(w: float32, h: float32, lo: float32, hi: float32): float32 {
	const big: float32 = w > h ? w : h;
	if (big > hi) { return hi / big; }
	if (big < lo && big > 0.0) { return lo / big; }
	return 1.0;
}

export function redraw(this ref e: ParticleEmitter2D, emitter: Transform2D, viewportWidth: float32): void {
	e.cells.length = 0;
	const nodeTurned: float32 = nodeTurn(e.node);
	const emitterTurned: float32 = Math.atan2(emitter.b as float64, emitter.a as float64) as float32;
	let run: int32 = 0;
	for (let k = 0; k < (e.effect.systems.length as int32); k++) {
		if (k == e.runEnds[run]) {
			e.runNodes[run].setTiles(e.cells);
			e.cells.length = 0;
			run = run + 1;
		}
		const sys: ParticleSystem = e.effect.systems[k];
		if (sys.asset.renderer.renderMode == RenderMode.None) { continue; }
		const cap: int32 = sys.stride;
		const frames: Vec<Tile> = e.frames[k];
		const last: int32 = (frames.length as int32) - 1;
		const renderer = sys.asset.renderer;
		const flip = renderer.flip;
		const pivot = renderer.pivot;
		const lo: float32 = renderer.minParticleSize * viewportWidth;
		const hi: float32 = renderer.maxParticleSize * viewportWidth;
		const freeform: boolean = isFreeform(renderer);
		const stretch: boolean = renderer.renderMode == RenderMode.Stretch && !freeform;
		const worldSpace: boolean = sys.asset.main.simulationSpace == SimulationSpace.World;
		const alongVelocity: boolean = renderer.renderMode == RenderMode.Billboard && renderer.alignment == RenderAlignment.Velocity;
		const sheet = sys.asset.textureSheetAnimation;
		const flipU: float32 = sheet.enabled ? flip.x + sheet.flipU - flip.x * sheet.flipU : flip.x;
		const flipV: float32 = sheet.enabled ? flip.y + sheet.flipV - flip.y * sheet.flipV : flip.y;
		for (let i = 0; i < sys.count; i++) {
			let frame: int32 = sheet.enabled ? sys.data[FRAME * cap + i] as int32 : 0;
			if (frame > last) { frame = last; }
			let t: Tile = frames[frame];
			const seed: uint32 = sys.seeds[i];
			if (unitDraw(seed, DRAW_FLIP_U) < flipU) { t = { ...t, u0: t.u1, u1: t.u0 }; }
			if (unitDraw(seed, DRAW_FLIP_V) < flipV) { t = { ...t, v0: t.v1, v1: t.v0 }; }
			const rawW: float32 = sys.data[SIZE_X * cap + i];
			const rawH: float32 = sys.data[SIZE_Y * cap + i];
			// Unity scales a quad to its size limits; a stretched one only in width, as its length is
			// built from the size it started with. A freeform quad is scaled whole about its centre by
			// the factor its unstretched size needs, and its pivot shift is not scaled.
			const fit: float32 = sizeFit(rawW, rawH, lo, hi);
			const w: float32 = rawW * fit;
			const h: float32 = stretch ? rawH : rawH * fit;
			const vx: float32 = sys.data[MOVE_X * cap + i];
			const vy: float32 = sys.data[MOVE_Y * cap + i];
			let x: float32 = sys.data[POS_X * cap + i];
			let y: float32 = -sys.data[POS_Y * cap + i];
			let along: float32 = 0.0;
			let rotation: float32 = sys.data[ROT_Z * cap + i];
			if (freeform) {
				// Unity's freeform quad (tests/unity/goldens/stretch_freeform*): the particle's quad, its
				// pivot shift and rotation applied, stretched about the particle along the total
				// velocity by (size.y * lengthScale + speed * velocityScale) / size.y. That is one affine
				// of the particle's own axes; the cell holds it as rotate * shear * scale.
				const speed: float32 = Math.sqrt((vx * vx + vy * vy) as float64) as float32;
				if (speed == 0.0 || rawH == 0.0) { continue; }
				const dx: float32 = vx / speed;
				const dy: float32 = vy / speed;
				const turn: float32 = renderer.rotateWithStretchDirection
					? rotation + (Math.atan2(dy as float64, -dx as float64) as float32)
					: rotation - nodeTurned;
				const grow: float32 = renderer.lengthScale + speed * renderer.velocityScale / rawH - 1.0;
				const co: float32 = cosf(turn);
				const si: float32 = sinf(turn);
				const g11: float32 = 1.0 + grow * dx * dx;
				const g12: float32 = grow * dx * dy;
				const g22: float32 = 1.0 + grow * dy * dy;
				// The image of the tile's x and y axes on screen, y down, per tile unit.
				const a: float32 = (g11 * co - g12 * si) * (rawW / t.w);
				const b: float32 = -(g12 * co - g22 * si) * (rawW / t.w);
				const c: float32 = (-g11 * si - g12 * co) * (rawH / t.h);
				const d: float32 = -(-g12 * si - g22 * co) * (rawH / t.h);
				const det: float32 = a * d - b * c;
				if (det == 0.0) { continue; }
				const across: float32 = Math.sqrt((a * a + b * b) as float64) as float32;
				e.cells.push({
					x: x + (a * pivot.x * t.w - c * pivot.y * t.h), y: y + (b * pivot.x * t.w - d * pivot.y * t.h),
					tile: t,
					color: rgba(
						sys.data[COLOR_R * cap + i], sys.data[COLOR_G * cap + i],
						sys.data[COLOR_B * cap + i], sys.data[COLOR_A * cap + i],
					),
					scaleX: across * fit, scaleY: det / across * fit,
					rotation: Math.atan2(b as float64, a as float64) as float32,
					skew: (a * c + b * d) / det,
				});
				continue;
			}
			if (stretch) {
				// Unity's stretched quad (tests/unity/goldens/stretch_*): its head at the particle, its
				// tail behind along the total velocity; the particle's rotation is ignored.
				const speed: float32 = Math.sqrt((vx * vx + vy * vy) as float64) as float32;
				if (speed == 0.0) { continue; }
				const dx: float32 = vx / speed;
				const dy: float32 = vy / speed;
				along = h * renderer.lengthScale + speed * renderer.velocityScale;
				const ahead: float32 = 2.0 * pivot.y * h - 0.5 * along;
				x = x + pivot.x * w * dy + ahead * dx;
				y = y + pivot.x * w * dx - ahead * dy;
				rotation = Math.atan2(dy as float64, -dx as float64) as float32;
			} else {
				if (alongVelocity) {
					rotation = Math.atan2(-vy as float64, vx as float64) as float32;
				} else if (renderer.alignment == RenderAlignment.Local) {
					// Unity turns a Local-aligned quad with the emitter: the node carries that turn in a
					// Local-space system, and a World-space system's node does not.
					if (worldSpace) { rotation = rotation + emitterTurned; }
				} else {
					// View and World alignment keep the quad as the screen sees it, whatever turns the node.
					rotation = rotation - nodeTurned;
				}
				if (pivot.x != 0.0 || pivot.y != 0.0) {
					const co: float32 = cosf(rotation);
					const si: float32 = sinf(rotation);
					x = x + pivot.x * w * co + pivot.y * h * si;
					y = y + pivot.x * w * si - pivot.y * h * co;
				}
			}
			e.cells.push({
				x: x, y: y, tile: t,
				color: rgba(
					sys.data[COLOR_R * cap + i], sys.data[COLOR_G * cap + i],
					sys.data[COLOR_B * cap + i], sys.data[COLOR_A * cap + i],
				),
				scaleX: stretch ? along / t.w : w / t.w,
				scaleY: (stretch ? w : h) / t.h,
				rotation: rotation, skew: 0.0,
			});
		}
	}
	e.runNodes[run].setTiles(e.cells);
	for (let k = 0; k < (e.trailSystems.length as int32); k++) { e.redrawTrails(k); }
}
