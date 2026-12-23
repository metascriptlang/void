// A particle effect drawn by void2d: the effect simulates in Unity's units with y up, and every
// live particle becomes one cell of a TileGroup, its sheet frame as the cell's tile
// (docs/PARTICLES.md: one model for 2D and 3D; the TileGroup is RENDER §A.1's 2D particle shape).
// A system's trails draw as triangle strips into a Graphics node under its particles.

import { Mat4 } from "../math/math3d";
import { ParticleEffect, ParticleSystemAsset, RenderMode, SimTarget, TextureSheetAnimationModule } from "../particles/asset";
import {
	EffectInstance, EffectError, EffectErrorKind, playEffect, stopEffect, updateEffect,
} from "../particles/effect";
import { ParticleSystem, ParticleSystemError } from "../particles/system";
import { TrailChains } from "../particles/trail";
import { BlendMode } from "../gpu/state";
import { Scene2D, NodeRef } from "./node";
import { Tile, Transform2D, whiteTile, identity2d } from "./types";
import { ParticleEmitter2D } from "./particles2d/state";
import { redraw } from "./particles2d/cells";

export { ParticleEmitter2D } from "./particles2d/state";

export enum Particles2DErrorKind {
	Effect,
	// HorizontalBillboard, VerticalBillboard and Mesh need a third axis a 2D scene does not have.
	RenderModeNeedsThirdAxis,
	// A Stretch system's cameraVelocityScale needs a camera velocity, and the 2D scene supplies none.
	CameraVelocity,
	// A system asks for the GPU target: a 2D scene draws its particles as nodes, from the CPU's columns.
	GpuTarget,
}

// `effect` is meaningful only for the Effect kind.
export struct Particles2DError {
	kind: Particles2DErrorKind;
	system: int32;
	effect: EffectError;
}

function refused(kind: Particles2DErrorKind, system: int32): Particles2DError {
	return {
		kind: kind, system: system,
		effect: { kind: EffectErrorKind.System, system: system, cause: ParticleSystemError.EmptyRange },
	};
}

// The y-up placement of an emitter given in void2d's y-down frame.
function liftY(m: Transform2D): Mat4 {
	return {
		m11: m.a, m12: -m.b, m13: 0.0, m14: 0.0,
		m21: -m.c, m22: m.d, m23: 0.0, m24: 0.0,
		m31: 0.0, m32: 0.0, m33: 1.0, m34: 0.0,
		m41: m.tx, m42: -m.ty, m43: 0.0, m44: 1.0,
	};
}

// The sheet frames of `t`, left to right then top to bottom, centred on the particle.
function sheetFrames(t: Tile, sys: ParticleSystem): Vec<Tile> {
	const sheet: Borrow<TextureSheetAnimationModule> = sys.asset.textureSheetAnimation;
	const across: int32 = sheet.enabled ? sheet.numTilesX : 1;
	const down: int32 = sheet.enabled ? sheet.numTilesY : 1;
	const w: float32 = t.w / (across as float32);
	const h: float32 = t.h / (down as float32);
	const du: float32 = (t.u1 - t.u0) / (across as float32);
	const dv: float32 = (t.v1 - t.v0) / (down as float32);
	let out: Vec<Tile> = [];
	for (let row = 0; row < down; row++) {
		for (let col = 0; col < across; col++) {
			out.push({
				...t,
				u0: t.u0 + du * (col as float32), v0: t.v0 + dv * (row as float32),
				u1: t.u0 + du * ((col + 1) as float32), v1: t.v0 + dv * ((row + 1) as float32),
				w: w, h: h, dx: -w * 0.5, dy: -h * 0.5,
			});
		}
	}
	return out;
}

// An emitter of `effect` whose system k draws from `tiles[k]`, split by its texture sheet.
export function particles(
	this s: Scene2D, effect: ParticleEffect, tiles: Tile[], seed: uint32,
): Result<ParticleEmitter2D, Particles2DError> {
	if ((tiles.length as int32) != (effect.systems.length as int32)) {
		console.log(`void2d: particles got ${tiles.length} tiles for ${effect.systems.length} systems; give one tile per system`);
		unreachable;
	}
	let systems: Vec<ParticleSystemAsset> = [];
	for (let k = 0; k < (effect.systems.length as int32); k++) {
		if (effect.systems[k].simTarget == SimTarget.Gpu) { return Result.err(refused(Particles2DErrorKind.GpuTarget, k)); }
		systems.push({ ...effect.systems[k], simTarget: SimTarget.Cpu });
		const r = effect.systems[k].renderer;
		if (r.renderMode == RenderMode.HorizontalBillboard || r.renderMode == RenderMode.VerticalBillboard || r.renderMode == RenderMode.Mesh) {
			return Result.err(refused(Particles2DErrorKind.RenderModeNeedsThirdAxis, k));
		}
		if (r.renderMode == RenderMode.Stretch && r.cameraVelocityScale != 0.0) {
			return Result.err(refused(Particles2DErrorKind.CameraVelocity, k));
		}
	}
	const made = EffectInstance.create({ systems }, seed);
	if (!made.ok) { return Result.err({ kind: Particles2DErrorKind.Effect, system: made.error.system, effect: made.error }); }
	let frames: Vec<Vec<Tile>> = [];
	for (let k = 0; k < (tiles.length as int32); k++) { frames.push(sheetFrames(tiles[k], made.value.systems[k])); }
	const root: NodeRef = s.group();
	let trailSystems: Vec<int32> = [];
	let trailNodes: Vec<NodeRef> = [];
	let trailTiles: Vec<Tile> = [];
	for (let k = 0; k < (effect.systems.length as int32); k++) {
		if (!effect.systems[k].trails.enabled) { continue; }
		const g: NodeRef = s.graphics();
		root.addChild(g);
		trailSystems.push(k);
		trailNodes.push(g);
		trailTiles.push(whiteTile(1.0, 1.0));
	}
	const node: NodeRef = s.tileGroup();
	root.addChild(node);
	let blends: Vec<BlendMode> = [];
	for (let k = 0; k < (effect.systems.length as int32); k++) { blends.push(BlendMode.Alpha); }
	return Result.ok({
		blends: blends, runNodes: [node], runEnds: [effect.systems.length as int32],
		effect: made.value, node: node, frames: frames, cells: [], root: root,
		trailSystems: trailSystems, trailNodes: trailNodes, trailTiles: trailTiles,
		chains: TrailChains.create(), points: [], uvs: [], colors: [],
	});
}

// The tile system `system`'s trails sample: u runs along the trail, v across it. A texture mode
// that repeats wants the tile to be its whole texture, sampled with wrap.
export function setTrailTile(this ref e: ParticleEmitter2D, system: int32, t: Tile): void {
	for (let k = 0; k < (e.trailSystems.length as int32); k++) {
		if (e.trailSystems[k] == system) {
			e.trailTiles[k] = t;
			return;
		}
	}
	console.log(`void2d: setTrailTile asked of system ${system}, which has no Trails module`);
	unreachable;
}

// h2d.ParticleGroup.blendMode: how system `system`'s particles blend, Alpha until this says so. The
// systems keep the effect's order. Its trails keep their own nodes' blend.
export function setParticleBlend(this ref e: ParticleEmitter2D, system: int32, blend: BlendMode): void {
	if (system < 0 || system >= (e.blends.length as int32)) {
		console.log(`void2d: setParticleBlend asked of system ${system}; the effect has ${e.blends.length}`);
		unreachable;
	}
	if (e.blends[system] == blend) { return; }
	e.blends[system] = blend;
	e.runEnds.length = 0;
	const count: int32 = e.blends.length as int32;
	for (let k = 1; k <= count; k++) {
		if (k < count && e.blends[k] == e.blends[k - 1]) { continue; }
		const run: int32 = e.runEnds.length as int32;
		if (run == (e.runNodes.length as int32)) {
			const added: NodeRef = e.node.scene.tileGroup();
			e.node.addChild(added);
			e.runNodes.push(added);
		}
		e.runNodes[run].setBlend(e.blends[k - 1]);
		e.runEnds.push(k);
	}
	for (let r: int32 = e.runEnds.length as int32; r < (e.runNodes.length as int32); r++) {
		e.runNodes[r].clear();
	}
}

export function play(this ref e: ParticleEmitter2D, emitter: Transform2D): void {
	playEffect(e.effect, liftY(emitter));
}

export function stop(this ref e: ParticleEmitter2D, clear: boolean): void {
	stopEffect(e.effect, clear);
	if (clear) { e.redraw(identity2d(), 0.0); }
}

// Advances the effect by `dt` seconds with the emitter at `emitter` in the node's frame, then
// rewrites the node's cells. `viewportWidth` is the width of the view in the node's units, the unit
// of minParticleSize and maxParticleSize. Returns the live particle count.
export function update(
	this ref e: ParticleEmitter2D, dt: float64, emitter: Transform2D, viewportWidth: float32,
): Result<int32, ParticleSystemError> {
	const count = try updateEffect(e.effect, dt, liftY(emitter));
	e.redraw(emitter, viewportWidth);
	return Result.ok(count);
}
