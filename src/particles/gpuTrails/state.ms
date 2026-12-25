import { vec4f } from "../../shader/std";
import {
	DOOR_BUFFER_INDIRECT, DOOR_BUFFER_STORAGE, doorDestroyBuffer, doorMakeBuffer, doorMakeBufferOf,
} from "../../gpu/doorGpu.ms";
import { stop } from "../stop";
import { ParticleSystemAsset, SimulationSpace } from "../asset";
import { CompiledCurves } from "../compiled";
import { evaluate } from "../curve";
import { SimTables, flag } from "../simTables";
import { TRAIL_POINT_FLOATS } from "../trailBlock";
import { TrailShape, trailGap, trailShape, trailTables } from "../trailTables";
import { TrailParams } from "./bindings";
import { BufferId } from "../../gpu/handles";

export const RING_WORDS: int32 = 16;
const LINK_WORDS: int32 = 12;

export const SLOT_COLUMNS: int32 = 0;
export const SLOT_SEEDS: int32 = 1;
export const SLOT_COUNTERS: int32 = 2;
const SLOT_RINGS: int32 = 3;
const SLOT_POINTS: int32 = 4;
const SLOT_TURNS: int32 = 5;
export const SLOT_INSTANCES: int32 = 6;
export const SLOT_RECORD: int32 = 7;
export const SLOT_ORDER: int32 = 8;
const SLOT_LINKS: int32 = 9;
const SLOT_TOTALS: int32 = 10;
export const SLOTS: int32 = 11;

export struct GpuTrails {
	buffers: uint32[SLOTS];
	shape: TrailShape;
	capacity: int32;
	tables: SimTables;
	// The rows no step or view changes.
	params: TrailParams;
	particlesInWorld: boolean;
	pointsInWorld: boolean;
}

function trailBuffers(shape: TrailShape, capacity: int32): uint32[SLOTS] {
	let buffers: uint32[SLOTS] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
	buffers[SLOT_RECORD] = doorMakeBufferOf(
		DOOR_BUFFER_STORAGE | DOOR_BUFFER_INDIRECT, ([6, 0, 0, 0] as uint32[4])[0..4],
	);
	if (shape.ribbons > 0) {
		buffers[SLOT_LINKS] = doorMakeBuffer(
			DOOR_BUFFER_STORAGE, [], (capacity as int64) * LINK_WORDS * 4,
		);
		buffers[SLOT_TOTALS] = doorMakeBuffer(
			DOOR_BUFFER_STORAGE, [], (shape.ribbons as int64) * 8,
		);
	} else {
		const rings: int32 = capacity * shape.ringsEach;
		let zeros: Vec<uint32> = [];
		zeros.length = rings * RING_WORDS;
		buffers[SLOT_RINGS] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, zeros[0..zeros.length]);
		buffers[SLOT_TURNS] = doorMakeBufferOf(DOOR_BUFFER_STORAGE, zeros[0..capacity]);
		buffers[SLOT_POINTS] = doorMakeBuffer(
			DOOR_BUFFER_STORAGE, [], (rings as int64) * shape.pointsEach * TRAIL_POINT_FLOATS * 4,
		);
	}
	return buffers;
}

// The trails with none recorded, in buffers of the running context: a context loss took the others.
export function remade(this trails: GpuTrails): GpuTrails {
	return { ...trails, buffers: trailBuffers(trails.shape, trails.capacity) };
}

// The rings and rows of the asset's trails for a system of `capacity`; trailGap said they fit.
export function create(
	this typeof GpuTrails, a: ParticleSystemAsset, c: CompiledCurves, capacity: int32,
	step: float64,
): GpuTrails {
	const gap = trailGap(a, c, capacity, step);
	const made = trailTables(a, c);
	if (gap != "" || !made.ok) { stop(`the GPU target was given ${gap}`); }
	const shape = trailShape(a, c, step);
	const none = vec4f(0.0, 0.0, 0.0, 0.0);
	const t = a.trails;
	const inWorld: boolean = a.main.simulationSpace == SimulationSpace.World;
	return {
		buffers: trailBuffers(shape, capacity), shape, capacity, tables: made.value.tables,
		params: {
			counts: vec4f(
				0.0, capacity as float32, shape.ringsEach as float32, shape.pointsEach as float32,
			),
			step: vec4f(0.0, t.minVertexDistance, t.ratio, flag(!t.dieWithParticles)),
			seconds: vec4f(
				c.trailLifetime.evaluate(0.0, 0.0), c.trailLifetime.evaluate(0.0, 1.0),
				flag(t.sizeAffectsLifetime), 0.0,
			),
			modes: vec4f(
				(t.textureMode as int32) as float32, t.textureScale.x, flag(t.sizeAffectsWidth),
				flag(t.inheritParticleColor),
			),
			looks: made.value.looks,
			ribbon: vec4f(shape.ribbons as float32, flag(t.attachRibbonsToTransform), 0.0, 0.0),
			emitter: none, headX: none, headY: none, headZ: none, pointX: none, pointY: none,
			pointZ: none, right: none, up: none, tile: none,
		},
		particlesInWorld: inWorld,
		pointsInWorld: inWorld || t.worldSpace,
	};
}

export function destroy(this trails: GpuTrails): void {
	for (let i = 0; i < SLOTS; i++) {
		if (trails.buffers[i] != 0) { doorDestroyBuffer(trails.buffers[i] as BufferId); }
	}
}

export function isRibbon(this trails: GpuTrails): boolean { return trails.shape.ribbons > 0; }

// The Program.ParticleVisual instances writeTrailsGpu may fill: the stream's capacity.
export function segmentCapacity(this trails: GpuTrails): int32 {
	if (trails.isRibbon()) { return trails.capacity; }
	return trails.capacity * trails.shape.ringsEach * trails.shape.pointsEach;
}

// The indirect draw of what writeTrailsGpu wrote: vertex count, instance count, first vertex and
// first instance, from byte 0.
export function drawRecord(this trails: GpuTrails): BufferId {
	return trails.buffers[SLOT_RECORD] as BufferId;
}

// The rings and their points, for a check that reads them back.
export function ringsBuffer(this trails: GpuTrails): BufferId {
	return trails.buffers[SLOT_RINGS] as BufferId;
}
export function pointsBuffer(this trails: GpuTrails): BufferId {
	return trails.buffers[SLOT_POINTS] as BufferId;
}
