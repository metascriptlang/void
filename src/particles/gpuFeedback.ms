// The GPU target on WebGL2, which has neither compute nor storage: vertex stages whose outputs are captured
// (transform feedback), as Godot's GLES3 renderer steps its particles (particles_storage.cpp:791-797
// @e7cfa29; ledger webgl2-gpu-path.md). A slot is a point of eight vec4. Spawn n takes slot n % capacity, so
// no free list is kept and seeds are T0's.

import { ModuleValues, modulesOf, movesOf, sheetFrameOf, speedValuesOf, startOf, tintOf } from "./moduleValues";
import { StepBindings } from "./stepBindings";
import {
	SimParams, SimParticle, ageParticle, emitted, inheriting, isDead, moveParticle, particleStep, rotationSign, spawnPlace,
	spawnSeed, turned,
} from "./simBlocks";
import { EmitterRows, SPAWN_TABLE_RUNS, SpawnRun, runInstant } from "./spawnRun";
import { ShapeRows, scaled, shapeSpot } from "./shapeBlock";
import { VisualRows, throughRows, visualUv } from "./visual";
import { shaderModule } from "../shader/program";
import { GPUShaderModuleDescriptor } from "../webgpu/types.ms";
import {
	Vec4f, binding, builtin, saturate, sqrt, vec2i, vec2u, vec3f, vec4f,
} from "../shader/std";

export const SLOT_FLOATS: int32 = 32;
export const SLOT_VARYINGS: string = "hasMotion hasSpeed hasMoved hasSize hasStart hasTurn hasColor hasBirth";

// A slot's state. A slot with no particle has a lifetime below 0.
struct SlotState {
	// The position, and the age.
	motion: Vec4f;
	// The velocity, and the lifetime.
	speed: Vec4f;
	// The last move, and the seconds a newborn still has to simulate or -1.
	moved: Vec4f;
	// The size, and the sheet frame.
	size: Vec4f;
	// The size at birth, and the seed's low half.
	start: Vec4f;
	// The rotation, and the seed's high half.
	turn: Vec4f;
	color: Vec4f;
	birth: Vec4f;
}

// The same as vertex attributes, then as what the stage captures.
export struct SlotInput {
	hadMotion: Vec4f;
	hadSpeed: Vec4f;
	hadMoved: Vec4f;
	hadSize: Vec4f;
	hadStart: Vec4f;
	hadTurn: Vec4f;
	hadColor: Vec4f;
	hadBirth: Vec4f;
}

export struct SlotOutput {
	hasMotion: Vec4f;
	hasSpeed: Vec4f;
	hasMoved: Vec4f;
	hasSize: Vec4f;
	hasStart: Vec4f;
	hasTurn: Vec4f;
	hasColor: Vec4f;
	hasBirth: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct BornInput {
	@builtin(vertexIndex) index: uint32;
}

export struct NoFragment {
	hasMotion: Vec4f;
	hasSpeed: Vec4f;
	hasMoved: Vec4f;
	hasSize: Vec4f;
	hasStart: Vec4f;
	hasTurn: Vec4f;
	hasColor: Vec4f;
	hasBirth: Vec4f;
}

// WebGL2 links no program without a fragment stage; the rasterizer is off, so it never runs.
export function undrawnFs(input: NoFragment): Vec4f { return input.hasColor; }

function paramsOf(b: StepBindings): SimParams {
	return {
		gravity: b.params.gravity, turbulence: b.params.turbulence,
		driftCell: b.params.driftCell, driftFraction: b.params.driftFraction,
		noiseCell: b.params.noiseCell, noiseFraction: b.params.noiseFraction,
		counts: b.params.counts, words: b.params.words, start: b.params.start, looks: b.params.looks,
		motion: b.params.motion, speedLooks: b.params.speedLooks, modules: b.params.modules, origin: b.params.origin,
		emitter: b.params.emitter,
		acrossX: b.params.acrossX, acrossY: b.params.acrossY, acrossZ: b.params.acrossZ,
		backX: b.params.backX, backY: b.params.backY, backZ: b.params.backZ,
	};
}

function seedOf(start: Vec4f, turn: Vec4f): uint32 {
	const halves = vec2u(vec2i(start.w as int32, turn.w as int32));
	return halves.x | (halves.y << 16);
}

// Spawn `index` of the table, as gpuExecutor.ms bear makes it.
export function slotBornVs(input: BornInput, b: StepBindings): SlotOutput {
	const s = paramsOf(b);
	const k = input.index;
	const place = k as float32;
	let at: int32 = 0;
	for (let i = 1; i < SPAWN_TABLE_RUNS; i++) {
		if ((i as float32) < b.table.batch.x && place >= b.table.runs[i * 3 + 2].z) { at = i; }
	}
	const run: SpawnRun = {
		due: b.table.runs[at * 3], cycle: b.table.runs[at * 3 + 1], place: b.table.runs[at * 3 + 2],
	};
	const shape: ShapeRows = {
		kind: b.table.kind, cone: b.table.cone, modes: b.table.modes, blend: b.table.blend,
		toX: b.table.shapeX, toY: b.table.shapeY, toZ: b.table.shapeZ,
	};
	const seed = spawnSeed(s, k);
	const born = runInstant(run, place - run.place.z);
	const timers = b.table.timers;
	const start = startOf(b, s, seed, born.cycleN);
	const emitter: EmitterRows = {
		toX: b.table.toX, toY: b.table.toY, toZ: b.table.toZ, velocity: b.table.velocity,
		timers: vec4f(timers.x, start.arcSpeed, timers.z, start.radiusSpeed),
	};
	const spot = shapeSpot(shape, seed, spawnPlace(emitter, run, born, place - run.place.z));
	const p = inheriting(emitted(emitter, spot, born, start), s.emitter.xyz, start.inherit);
	return {
		hasMotion: vec4f(p.position, p.age),
		hasSpeed: vec4f(p.velocity, p.lifetime),
		hasMoved: vec4f(0.0, 0.0, 0.0, p.pending),
		hasSize: vec4f(start.size, 0.0),
		hasStart: vec4f(start.size, (seed & 0xFFFF) as float32),
		hasTurn: vec4f(start.rotation, (seed >> 16) as float32),
		hasColor: start.color,
		hasBirth: start.color,
		clip: vec4f(0.0, 0.0, 0.0, 1.0),
	};
}

// One step of a slot, as gpuExecutor.ms simUpdateCs and kept take it.
function stepped(b: StepBindings, now: SlotState): SlotState {
	const s = paramsOf(b);
	const loaded: SimParticle = {
		position: now.motion.xyz, velocity: now.speed.xyz, move: vec3f(0.0, 0.0, 0.0), age: now.motion.w,
		lifetime: now.speed.w, pending: now.moved.w,
	};
	const aged = ageParticle(loaded, s);
	let next: SlotState = {
		motion: now.motion, speed: vec4f(0.0, 0.0, 0.0, -1.0), moved: vec4f(0.0, 0.0, 0.0, -1.0), size: now.size,
		start: now.start, turn: now.turn, color: now.color, birth: now.birth,
	};
	if (isDead(aged)) { return next; }
	const seed = seedOf(now.start, now.turn);
	const dt = particleStep(aged, s);
	const tN = saturate(aged.age / aged.lifetime);
	const values: ModuleValues = modulesOf(b, s, seed, aged, tN);
	const p = moveParticle(aged, s, movesOf(b, s, aged, values, now.size.x, dt));
	const speed = sqrt(p.move.x * p.move.x + p.move.y * p.move.y + p.move.z * p.move.z);
	const fast = speedValuesOf(b, s, seed, speed);
	const noise = values.noise;
	next.motion = vec4f(p.position, p.age);
	next.speed = vec4f(p.velocity, p.lifetime);
	next.moved = vec4f(p.move, p.pending);
	if (s.modules.x >= 0.0 || s.modules.y >= 0.0 || s.modules.z >= 0.0) {
		const spin = vec3f(values.spin.x + fast.spin.x, values.spin.y + fast.spin.y, noise.spin + values.spin.z + fast.spin.z);
		next.turn = vec4f(turned(now.turn.xyz, spin, rotationSign(seed, s.speedLooks.w), dt), now.turn.w);
	}
	if (s.modules.w >= 0.0) { next.size.w = sheetFrameOf(b, s, seed, values, p.age, speed); }
	if (s.looks.x >= 0.0 || s.speedLooks.x >= 0.0 || s.modules.x >= 0.0) {
		next.size.x = now.start.x * values.size.x * fast.size.x * noise.size;
		next.size.y = now.start.y * values.size.y * fast.size.y * noise.size;
		next.size.z = now.start.z * values.size.z * fast.size.z * noise.size;
	}
	if (s.looks.w >= 0.0 || s.speedLooks.y >= 0.0) { next.color = now.birth * tintOf(b, s, seed, tN, speed); }
	return next;
}

export function slotStepVs(input: SlotInput, b: StepBindings): SlotOutput {
	const next = stepped(b, {
		motion: input.hadMotion, speed: input.hadSpeed, moved: input.hadMoved, size: input.hadSize,
		start: input.hadStart, turn: input.hadTurn, color: input.hadColor, birth: input.hadBirth,
	});
	return {
		hasMotion: next.motion, hasSpeed: next.speed, hasMoved: next.moved, hasSize: next.size,
		hasStart: next.start, hasTurn: next.turn, hasColor: next.color, hasBirth: next.birth,
		clip: vec4f(0.0, 0.0, 0.0, 1.0),
	};
}

shaderModule(slotBorn, slotBornVs, undrawnFs);
shaderModule(slotStep, slotStepVs, undrawnFs);

// ---- the draw's instances ----

export struct VisualSlotBindings {
	@binding(0) rows: VisualRows;
}

// One Program.ParticleVisual instance, as gpuDraw.ms simVisualsCs writes it; a slot with no particle is a quad
// of no size, as Godot's particles_copy.glsl leaves an inactive one.
export struct VisualOutput {
	i0: Vec4f;
	i1: Vec4f;
	i2: Vec4f;
	i3: Vec4f;
	i4: Vec4f;
	i5: Vec4f;
	i6: Vec4f;
	i7: Vec4f;
	i8: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct NoVisualFragment {
	i0: Vec4f;
	i1: Vec4f;
	i2: Vec4f;
	i3: Vec4f;
	i4: Vec4f;
	i5: Vec4f;
	i6: Vec4f;
	i7: Vec4f;
	i8: Vec4f;
}

export const VISUAL_VARYINGS: string = "i0 i1 i2 i3 i4 i5 i6 i7 i8";

export function undrawnVisualFs(input: NoVisualFragment): Vec4f { return input.i0; }

export function slotVisualVs(input: SlotInput, b: VisualSlotBindings): VisualOutput {
	const shown: float32 = input.hadSpeed.w >= 0.0 ? 1.0 : 0.0;
	const at = throughRows(input.hadMotion.xyz, 1.0, b.rows.toX, b.rows.toY, b.rows.toZ);
	const move = throughRows(scaled(input.hadMoved.xyz, b.rows.sheet.w), 0.0, b.rows.toX, b.rows.toY, b.rows.toZ);
	return {
		i0: vec4f(at, input.hadSize.x * shown),
		i1: vec4f(input.hadSize.y * shown, b.rows.anchor.x, b.rows.anchor.y, input.hadTurn.z),
		i2: visualUv(b.rows.shape, b.rows.tile, b.rows.sheet, seedOf(input.hadStart, input.hadTurn), input.hadSize.w),
		i3: input.hadColor,
		i4: vec4f(move, b.rows.look.x),
		i5: vec4f(b.rows.look.y, b.rows.look.z, b.rows.look.w, b.rows.scale.x),
		i6: vec4f(b.rows.scale.y, b.rows.scale.z, b.rows.scale.w, b.rows.pull.x),
		i7: vec4f(b.rows.pull.y, b.rows.pull.z, b.rows.right.x, b.rows.right.y),
		i8: vec4f(b.rows.right.z, b.rows.up.x, b.rows.up.y, b.rows.up.z),
		clip: vec4f(0.0, 0.0, 0.0, 1.0),
	};
}

// One Program.Particle instance, as gpuDraw.ms simPointsCs writes it.
export struct PointOutput {
	i0: Vec4f;
	i1: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct NoPointFragment {
	i0: Vec4f;
	i1: Vec4f;
}

export const POINT_VARYINGS: string = "i0 i1";

export function undrawnPointFs(input: NoPointFragment): Vec4f { return input.i0; }

export function slotPointVs(input: SlotInput, b: VisualSlotBindings): PointOutput {
	const shown: float32 = input.hadSpeed.w >= 0.0 ? 1.0 : 0.0;
	return {
		i0: vec4f(throughRows(input.hadMotion.xyz, 1.0, b.rows.toX, b.rows.toY, b.rows.toZ), input.hadSize.x * shown),
		i1: input.hadColor,
		clip: vec4f(0.0, 0.0, 0.0, 1.0),
	};
}

shaderModule(slotVisual, slotVisualVs, undrawnVisualFs);
shaderModule(slotPoint, slotPointVs, undrawnPointFs);

export function bornStage(): GPUShaderModuleDescriptor { return slotBornModule; }
export function stepStage(): GPUShaderModuleDescriptor { return slotStepModule; }
export function pointStage(): GPUShaderModuleDescriptor { return slotPointModule; }
export function visualStage(): GPUShaderModuleDescriptor { return slotVisualModule; }
