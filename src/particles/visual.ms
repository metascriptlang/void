// The part of a Program.ParticleVisual instance that is the same for every particle of a system,
// from its renderer and texture sheet: the CPU writer (void3d/particleWriter.ms) and the GPU target's
// kernel (gpuExecutor.ms) both write instances from it.

import { Mat4, Vec3, identity, transformDirection, vec3 } from "../math/math3d";
import { ParticleSystemAsset, SimulationSpace } from "./asset";
import { flag } from "./simTables";
import { axisRows } from "./spawnRun";
import { DRAW_FLIP_U, DRAW_FLIP_V, wrapped } from "./simBlocks";
import { unitDraw } from "./curve";
import { Vec3f, Vec4f, min, vec3f, vec4f } from "../shader/std";

export struct VisualRows {
	// x the columns' stride and y the capacity, set by the GPU target; zw the proportions of
	// particles mirrored along u and v.
	shape: Vec4f;
	// From the simulation's space to the world.
	toX: Vec4f;
	toY: Vec4f;
	toZ: Vec4f;
	// The texture region the sheet lies on: u, v, u2, v2.
	tile: Vec4f;
	// Frames across and down, 1 when the FRAME column picks one, 1 when MOVE is read.
	sheet: Vec4f;
	// xy the quad point placed on the particle; Unity's pivot moves the quad by that many sizes.
	anchor: Vec4f;
	// RenderMode, RenderAlignment, pivot.z and the flags of shader3d.ms particleVisualPoint.
	look: Vec4f;
	// lengthScale, velocityScale, minParticleSize, maxParticleSize.
	scale: Vec4f;
	// The camera's velocity by cameraVelocityScale, then the emitter's axes without its scale.
	pull: Vec4f;
	right: Vec4f;
	up: Vec4f;
}

// The texture region of `frame` of the sheet, mirrored by the particle's own draws. `shape`, `tile` and `sheet`
// are VisualRows'.
export function visualUv(shape: Vec4f, tile: Vec4f, sheet: Vec4f, seed: uint32, shown: float32): Vec4f {
	const frame: float32 = sheet.z == 1.0 ? min(shown, sheet.x * sheet.y - 1.0) : 0.0;
	const column = wrapped(frame, sheet.x);
	const row = (frame - column) / sheet.x;
	const du: float32 = (tile.z - tile.x) / sheet.x;
	const dv: float32 = (tile.w - tile.y) / sheet.y;
	let uv = vec4f(tile.x + du * column, tile.y + dv * row, tile.x + du * (column + 1.0), tile.y + dv * (row + 1.0));
	if (unitDraw(seed, DRAW_FLIP_U) < shape.z) { uv = vec4f(uv.z, uv.y, uv.x, uv.w); }
	if (unitDraw(seed, DRAW_FLIP_V) < shape.w) { uv = vec4f(uv.x, uv.w, uv.z, uv.y); }
	return uv;
}

// `v` through a matrix's rows by output axis; a point takes their w, `at` 1.
export function throughRows(v: Vec3f, at: float32, x: Vec4f, y: Vec4f, z: Vec4f): Vec3f {
	return vec3f(
		v.x * x.x + v.y * x.y + v.z * x.z + x.w * at, v.x * y.x + v.y * y.y + v.z * y.z + y.w * at,
		v.x * z.x + v.y * z.y + v.z * z.z + z.w * at,
	);
}

function both(a: float32, b: float32): float32 {
	return a + b - a * b;
}

function row(v: Vec3): Vec4f {
	return vec4f(v.x, v.y, v.z, 0.0);
}

export function visualRows(
	a: ParticleSystemAsset, world: Mat4, readsMove: boolean, tile: Vec4f, cameraVelocity: Vec3,
): VisualRows {
	const renderer = a.renderer;
	const sheet = a.textureSheetAnimation;
	const place = axisRows(a.main.simulationSpace == SimulationSpace.Local ? world : identity());
	let flags: float32 = 0.0;
	if (!renderer.allowRoll) { flags = flags + 1.0; }
	if (renderer.freeformStretching) { flags = flags + 2.0; }
	if (renderer.rotateWithStretchDirection) { flags = flags + 4.0; }
	return {
		shape: vec4f(
			0.0, 0.0, sheet.enabled ? both(renderer.flip.x, sheet.flipU) : renderer.flip.x,
			sheet.enabled ? both(renderer.flip.y, sheet.flipV) : renderer.flip.y,
		),
		toX: place.x, toY: place.y, toZ: place.z,
		tile,
		sheet: vec4f(
			sheet.enabled ? sheet.numTilesX as float32 : 1.0, sheet.enabled ? sheet.numTilesY as float32 : 1.0,
			flag(sheet.enabled), flag(readsMove),
		),
		anchor: vec4f(-renderer.pivot.x, -renderer.pivot.y, 0.0, 0.0),
		look: vec4f((renderer.renderMode as int32) as float32, (renderer.alignment as int32) as float32, renderer.pivot.z, flags),
		scale: vec4f(renderer.lengthScale, renderer.velocityScale, renderer.minParticleSize, renderer.maxParticleSize),
		pull: row(cameraVelocity.scaled(renderer.cameraVelocityScale)),
		right: row(vec3(1.0, 0.0, 0.0).transformDirection(world).normalized()),
		up: row(vec3(0.0, 1.0, 0.0).transformDirection(world).normalized()),
	};
}
