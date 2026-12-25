import { BufferId } from "../gpu/handles";
// A system of the GPU target on WebGL2: two buffers of slots stepped from one into the other by the
// stages of gpuFeedback.ms, and its curve tables as textures.

when (webgl2 && !js) {
	import {
		CaptureProgram, PointBuffer, beginCaptures, capture, captureBlock, captureProgram,
		capturedName, destroy, dropRowTexture, endCaptures, pointBuffer, readPoints, rowTexture,
	} from "../webgpu/gl/feedback.ms";
	import {
		POINT_VARYINGS, SLOT_VARYINGS, VISUAL_VARYINGS, bornStage, pointStage, stepStage,
		visualStage,
	} from "./gpuFeedback";
	import { SPAWN_TABLE_RUNS, SpawnTable, spawnTable } from "./spawnRun";
	import { SimCurves } from "./simTables";
	import { SimParams, SimStep, simParams } from "./simBlocks";
	import { VisualRows } from "./visual";
	import { contextGeneration } from "../gpu/door";

	const SLOT_VEC4S: int32 = 8;
	const SLOT_BYTES: int32 = 128;
	const VISUAL_BYTES: int32 = 144;
	const POINT_BYTES: int32 = 32;

	export struct FeedbackSim {
		now: PointBuffer;
		next: PointBuffer;
		startRows: uint32;
		lifeRows: uint32;
		capacity: int32;
		spawned: uint32;
	}

	struct Stages {
		born: CaptureProgram;
		step: CaptureProgram;
		visual: CaptureProgram;
		point: CaptureProgram;
		// Where a stage that reads no attribute draws from.
		none: PointBuffer;
	}

	let stages: Vec<Stages> = [];
	let stagesMadeIn: int32 = -1;

	function ready(): void {
		if (stagesMadeIn == contextGeneration()) { return; }
		stages = [{
			born: captureProgram(bornStage(), SLOT_VARYINGS),
			step: captureProgram(stepStage(), SLOT_VARYINGS),
			visual: captureProgram(visualStage(), VISUAL_VARYINGS),
			point: captureProgram(pointStage(), POINT_VARYINGS), none: pointBuffer(16, 0),
		}];
		stagesMadeIn = contextGeneration();
	}

	export function create(
		this typeof FeedbackSim, capacity: int32, curves: SimCurves, spawned: uint32,
	): FeedbackSim {
		ready();
		const bytes: int64 = (capacity as int64) * SLOT_BYTES;
		return {
			now: pointBuffer(bytes, SLOT_VEC4S), next: pointBuffer(bytes, SLOT_VEC4S),
			startRows: rowTexture(curves.startTables.rows[0..curves.startTables.rows.length]),
			lifeRows: rowTexture(curves.tables.rows[0..curves.tables.rows.length]),
			capacity, spawned,
		};
	}

	export function destroy(this sim: FeedbackSim): void {
		sim.now.destroy();
		sim.next.destroy();
		dropRowTexture(sim.startRows);
		dropRowTexture(sim.lifeRows);
	}

	// Spawn n goes to slot n % capacity: a table's spawns lie in one run of slots, or two where
	// they pass the end.
	function bear(sim: FeedbackSim, base: uint32, count: int32): void {
		const skipped: int32 = count > sim.capacity ? count - sim.capacity : 0;
		const first: int32 = ((base + (skipped as uint32)) % (sim.capacity as uint32)) as int32;
		const left: int32 = count - skipped;
		const before: int32 = left < sim.capacity - first ? left : sim.capacity - first;
		capture(sim.now.name, (first as int64) * SLOT_BYTES, SLOT_BYTES, skipped, before);
		capture(sim.now.name, 0, SLOT_BYTES, skipped + before, left - before);
	}

	export function stepped(this ref sim: FeedbackSim, step: SimStep): void {
		ready();
		const slots = sim.capacity as uint32;
		const runs = step.spawns.runs.length as int32;
		let before: uint32 = 0;
		if (runs > 0) { beginCaptures(stages[0].born, stages[0].none, sim.startRows); }
		for (let first = 0; first < runs; first += SPAWN_TABLE_RUNS) {
			const table: SpawnTable[1] = [spawnTable(step.spawns, first, before as float32)];
			const count: uint32 = table[0].batch.y as uint32;
			const born: SimParams[1] = [
				simParams(step, slots, slots, sim.spawned + before, count),
			];
			captureBlock(stages[0].born, 0, born[0..1]);
			captureBlock(stages[0].born, 1, table[0..1]);
			bear(sim, sim.spawned + before, count as int32);
			before = before + count;
		}
		sim.spawned = sim.spawned + before;
		beginCaptures(stages[0].step, sim.now, sim.lifeRows);
		const params: SimParams[1] = [simParams(step, slots, slots, sim.spawned, 0)];
		captureBlock(stages[0].step, 0, params[0..1]);
		capture(sim.next.name, 0, SLOT_BYTES, 0, sim.capacity);
		endCaptures();
		const stale = sim.now;
		sim.now = sim.next;
		sim.next = stale;
	}

	// Every slot's floats as SlotOutput captures them, read back for a check.
	export function slots(this sim: FeedbackSim): Vec<float32> {
		return readPoints(sim.now, sim.capacity * SLOT_VEC4S * 4);
	}

	// Writes every slot into the instances of a stream (makeGpuStreamBuffer) of ParticleVisual, or
	// of Particle.
	export function writeInstances(
		this sim: FeedbackSim, rows: VisualRows, visual: boolean, instances: BufferId,
	): void {
		ready();
		const stage = visual ? stages[0].visual : stages[0].point;
		beginCaptures(stage, sim.now, 0);
		const block: VisualRows[1] = [rows];
		captureBlock(stage, 0, block[0..1]);
		capture(
			capturedName({ id: instances }), 0, visual ? VISUAL_BYTES : POINT_BYTES, 0,
			sim.capacity,
		);
		endCaptures();
	}
}
