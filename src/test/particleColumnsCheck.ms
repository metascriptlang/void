// The GPU target's draw (ledger ~/metascript/.wt/traces/void-particles/gpu-executor.md R5-R6):
// the vertex program places instance k at the columns of slot alive[k], and on Metal and D3D12 the
// finish kernel's indirect record draws exactly the alive list, nothing once every particle died.

import { AGE, LIFETIME, PARTICLE_COLUMNS, POS_X, POS_Y, POS_Z } from "../particles/system";
import { ColumnsBindings, particleColumnsVs } from "../void3d/particleColumns";
import { Column, SimStep } from "../particles/simBlocks";
import { SimCurves, simCurves } from "../particles/simTables";
import { ParticleSystemAsset } from "../particles/asset";
import { compileCurves } from "../particles/compiled";
import { constantCurve } from "../particles/curve";
import { mat4x4f, vec2f, vec3f, vec4f } from "../shader/std";
import { axisRows } from "../particles/spawnRun";
import { identity } from "../math/math3d";
import { pointSpawns } from "./particleSpawns";

const STRIDE: int32 = 2;
const STEP: float32 = 1.0 / 60.0;

function identityBindings(columns: Column[], width: float32): ColumnsBindings {
	return {
		vertexParams: {
			viewProj: mat4x4f(vec4f(1, 0, 0, 0), vec4f(0, 1, 0, 0), vec4f(0, 0, 1, 0), vec4f(0, 0, 0, 1)),
			cameraRight: vec4f(1, 0, 0, 0), cameraUp: vec4f(0, 1, 0, 0), cameraPosition: vec4f(0, 0, 0, 1),
		},
		columnsParams: { shape: vec4f(STRIDE as float32, width, 0, 0), color: vec4f(1, 0.5, 0.25, 0.8) },
		columns,
	};
}

test "an instance is drawn at the columns of its slot, fading over its lifetime" {
	let columns: Column[] = [];
	for (let i = 0; i < PARTICLE_COLUMNS * STRIDE; i++) { columns.push({ v: 0.0 }); }
	columns[POS_X * STRIDE + 1] = { v: 3.0 };
	columns[POS_Y * STRIDE + 1] = { v: -2.0 };
	columns[POS_Z * STRIDE + 1] = { v: 0.5 };
	columns[AGE * STRIDE + 1] = { v: 0.25 };
	columns[LIFETIME * STRIDE + 1] = { v: 1.0 };
	const b = identityBindings(columns, 2.0);
	const first = particleColumnsVs({ corner: vec2f(-0.5, -0.5), slot: 1 }, b);
	assert first.clip.x == 2.0 && first.clip.y == -3.0 && first.clip.z == 0.5 && first.clip.w == 1.0;
	const third = particleColumnsVs({ corner: vec2f(0.5, 0.5), slot: 1 }, b);
	assert third.clip.x == 4.0 && third.clip.y == -1.0;
	assert Math.abs(third.particleColor.w - 0.6) < 0.000001 && third.particleColor.x == 1.0;
}

function stillRows(): SimCurves {
	let a = ParticleSystemAsset.defaults();
	a.main.startLifetime = constantCurve(0.5);
	a.main.startSpeed = constantCurve(0.0);
	const compiled = compileCurves(a);
	if (!compiled.ok) { throw new Error("particleColumnsCheck: curves refused"); }
	const rows = simCurves(a, compiled.value);
	if (!rows.ok) { throw new Error(`particleColumnsCheck: ${rows.error}`); }
	return rows.value;
}

const rows: SimCurves = stillRows();

function still(spawnCount: uint32): SimStep {
	return {
		gravity: vec3f(0.0, 0.0, 0.0),
		dt: STEP,
		turbulence: vec4f(0.0, 1.0, 0.0, 0.0),
		turbulenceTime: 0.0,
		turbulenceSpeed: vec4f(0.0, 0.0, 0.0, 0.0),
		spawns: pointSpawns(vec3f(0.0, 0.0, 0.0), spawnCount, STEP, 0.0),
		systemSeed: 7,
		start: rows.start,
		looks: rows.looks,
		motion: rows.motion,
		speedLooks: rows.speedLooks,
		modules: rows.modules,
		noiseOffset: 0.0,
		noiseScroll: 0.0,
		origin: vec3f(0.0, 0.0, 0.0),
		across: axisRows(identity()),
		back: axisRows(identity()),
	};
}

when (!voidDummy && !voidVulkan && !voidGlCore && (macos || windows)) {
	import { ARGS_WORDS, COUNTERS, COUNT_ALIVE, COUNT_DEAD, DRAW_RECORD_OFFSET, GpuSimState, stepGpu } from "../particles/gpuExecutor";
	import { COLUMNS_QUAD_CORNERS, COLUMNS_QUAD_INDICES, columnsProgram } from "../void3d/particleColumns";
	import { Vec4 } from "../math/math3d";
	import { Face, RenderState, Compare } from "../gpu/state";
	import { PipelineCache, closePipelines, pipelineFor } from "../gpu/pipeline";
	import { NO_DEPTH, RenderTarget, beginPass, layoutOf } from "../gpu/target";
	import { endPass, programLayout } from "../gpu/door";
	import { DOOR_BINDING_LENGTH, DOOR_BINDING_INDEX_BUFFER, DOOR_BINDING_VERTEX_BUFFER } from "../gpu/doorWords";
	import {
		DOOR_BUFFER_INDEX, DOOR_BUFFER_VERTEX, DoorStorageBinding, PixelFormat, LoadAction, doorShutdown, doorMakeBufferOf,
		doorDestroyBuffer, doorApplyPipeline, doorApplyStorageBindings, doorApplyUniformsOf,
		doorDrawIndirect, doorReadBuffer, doorReadTexture,
	} from "../gpu/doorGpu";

	when (macos) {
		import { doorSetup } from "../gpu/doorGpu";
		import { metalSystemDevice } from "./metalDevice.h";
		@compile("./metalDevice.m");
	} else {
		import { doorSetupWith } from "../gpu/doorGpu.ms";
		import { D3D12_DEBUG_LAYER } from "./d3d12DebugLayer";
	}

	const SIZE: int32 = 16;
	const CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };

	function openDoor(): void {
		when (macos) { doorSetup(metalSystemDevice(), null, 2, 0, 1); }
		else {
			doorSetupWith({
				device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1,
				warp: true, debug: D3D12_DEBUG_LAYER,
			});
		}
	}

	function words(buffer: uint32, count: int32): Vec<uint32> {
		let bytes: Vec<uint8> = new Array(count * 4);
		let out: Vec<uint32> = [];
		if (doorReadBuffer(buffer, bytes) != 1) { return out; }
		for (let i = 0; i < count; i++) {
			out.push((bytes[i * 4] as uint32) | ((bytes[i * 4 + 1] as uint32) << 8) |
				((bytes[i * 4 + 2] as uint32) << 16) | ((bytes[i * 4 + 3] as uint32) << 24));
		}
		return out;
	}

	let problem = "";

	function need(holds: boolean, what: string): void {
		if (!holds && problem == "") { problem = what; }
	}

	// Steps the executor, then draws its alive list by the indirect record into a SIZE square;
	// returns the red channel of the centre pixel and of a corner, and the record's instance count.
	function drawAfter(steps: int32, spawnSteps: int32): Vec<uint32> {
		problem = "";
		openDoor();
		defer doorShutdown();
		let sim = GpuSimState.create(256);
		defer sim.destroy();
		for (let n = 0; n < steps; n++) { stepGpu(sim, still(n < spawnSteps ? 8 : 0), rows); }
		const target = RenderTarget.allocate(SIZE, SIZE, PixelFormat.Rgba8, false);
		defer target.close();
		const layout = layoutOf([target.asColor(LoadAction.Clear, CLEAR)], NO_DEPTH);
		const cache = PipelineCache.empty();
		defer closePipelines(cache);
		const state = RenderState.defaults().withCulling(Face.None).withDepth(false, Compare.Always);
		const pipeline = pipelineFor(
			cache, columnsProgram(), programLayout(columnsProgram()), true, state, layout,
		);
		let bindings: Vec<uint32> = new Array(DOOR_BINDING_LENGTH);
		bindings[DOOR_BINDING_VERTEX_BUFFER] = doorMakeBufferOf(DOOR_BUFFER_VERTEX, COLUMNS_QUAD_CORNERS[0..8]);
		bindings[DOOR_BINDING_VERTEX_BUFFER + 1] = sim.aliveList();
		bindings[DOOR_BINDING_INDEX_BUFFER] = doorMakeBufferOf(DOOR_BUFFER_INDEX, COLUMNS_QUAD_INDICES[0..6]);
		const storage: Vec<DoorStorageBinding> = [{ buffer: sim.columnsBuffer(), offset: 0, size: 0 }];
		let b = identityBindings([], 0.5);
		b.columnsParams.shape.x = sim.stride as float32;
		beginPass([target.asColor(LoadAction.Clear, CLEAR)], NO_DEPTH);
		doorApplyPipeline(pipeline);
		doorApplyStorageBindings(bindings, [0, 0], storage);
		doorApplyUniformsOf(0, [b.vertexParams][0..1]);
		doorApplyUniformsOf(1, [b.columnsParams][0..1]);
		doorDrawIndirect(sim.drawRecord(), DRAW_RECORD_OFFSET, 1);
		endPass();
		let pixels: Vec<uint8> = new Array(SIZE * SIZE * 4);
		need(doorReadTexture(target.image, 0, 0, SIZE, SIZE, pixels) == 1, "doorReadTexture");
		const counters = words(sim.countersBuffer(), COUNTERS);
		const record = words(sim.drawRecord(), ARGS_WORDS);
		need(record[4] == 6 && record[5] == counters[COUNT_ALIVE], "record[5] == alive counter");
		need(counters[COUNT_DEAD] + record[5] == 256, "dead + drawn == capacity");
		doorDestroyBuffer(bindings[DOOR_BINDING_VERTEX_BUFFER]);
		doorDestroyBuffer(bindings[DOOR_BINDING_INDEX_BUFFER]);
		const centre = ((SIZE / 2) * SIZE + SIZE / 2) * 4;
		return [pixels[centre] as uint32, pixels[0] as uint32, record[5]];
	}

	test "the indirect record draws exactly the alive list where the columns hold it" {
		const seen = drawAfter(6, 6);
		if (problem != "") { console.log(`particleColumnsCheck: broke ${problem}`); }
		assert problem == "" && seen[2] == 48;
		assert seen[0] > 128 && seen[1] == 0;
	}

	test "once every particle died the record draws nothing" {
		const seen = drawAfter(40, 2);
		if (problem != "") { console.log(`particleColumnsCheck: broke ${problem}`); }
		assert problem == "" && seen[2] == 0;
		assert seen[0] == 0 && seen[1] == 0;
	}
}
