// The GPU target at 1M live particles with turbulence (ledger ~/metascript/.wt/traces/void-particles/
// gpu-executor.md R5): per frame, the executor's step alone, the step drawn from the columns
// (void3d/particleColumns.ms), and the step plus Godot's copy pass into a 36-float instance row
// per particle (particles_copy.glsl @f62fdbde) drawn from that row. Each frame ends in a readback,
// so a frame's time is the GPU's work plus one round trip. Metal only.

import { COUNT_LIST_A, DRAW_RECORD_OFFSET, GpuSimState, SIM_WORKGROUP, stepGpu } from "../../src/particles/gpuExecutor";
import { Column, SimStep, Word } from "../../src/particles/simBlocks";
import { shaderNoiseScale } from "../../src/particles/noise";
import { AGE, LIFETIME, POS_X, POS_Y, POS_Z } from "../../src/particles/system";
import { COLUMNS_QUAD_CORNERS, COLUMNS_QUAD_INDICES, ColumnsParams, columnsProgram } from "../../src/void3d/particleColumns";
import { VertexParams } from "../../src/void3d/shader3d";
import { shaderCompute, shaderModule, shaderProgramRegister } from "../../src/shader/program";
import { Vec2f, Vec3u, Vec4f, access, binding, builtin, mat4x4f, max, vec2i, vec2u, vec3f, vec4f } from "../../src/shader/std";
import { Vec4 } from "../../src/math/math3d";
import { Compare, Face, RenderState } from "../../src/gpu/state";
import { PipelineCache, closePipelines, pipelineFor } from "../../src/gpu/pipeline";
import { NO_DEPTH, RenderTarget, beginPass, layoutOf } from "../../src/gpu/target";
import { endPass, programLayout } from "../../src/gpu/door";
import { DOOR_BINDING_INDEX_BUFFER, DOOR_BINDING_LENGTH, DOOR_BINDING_VERTEX_BUFFER } from "../../src/gpu/doorWords";
import {
	DOOR_BUFFER_INDEX, DOOR_BUFFER_STORAGE, DOOR_BUFFER_VERTEX, DoorLayout, DoorStorageBinding, LoadAction,
	PixelFormat, doorApplyPipeline, doorApplyStorageBindings, doorApplyUniformsOf, doorDrawIndirect,
	doorLayout, doorMakeBufferOf, doorReadBuffer, doorSetup, doorShutdown, doorSubmitFrame,
} from "../../src/gpu/doorGpu";
import {
	applyComputePipeline, applyComputeResources, applyComputeUniformsOf, beginComputePass,
	computeDispatch, computePipelineFor, endComputePass,
} from "../../src/gpu/doorCompute.ms";
import { metalSystemDevice } from "../../src/test/metalDevice.h";
@compile("../../src/test/metalDevice.m");

const CAPACITY: int32 = 1048576;
const SPAWN: uint32 = 16667;
const STEP: float32 = 1.0 / 60.0;
const ROW_FLOATS: int32 = 36;
const WIDTH: int32 = 1920;
const HEIGHT: int32 = 1080;
const WARM: int32 = 90;
const FRAMES: int32 = 120;
const ROUNDS: int32 = 3;

struct CopyParams {
	// x the columns' stride, y the capacity.
	counts: Vec4f;
}

struct CopyInput {
	@builtin(globalInvocationId) id: Vec3u;
}

struct Row {
	v: Vec4f;
}

struct CopyBindings {
	@binding(0) params: CopyParams;
	@binding(0) @access(read) columns: Column[];
	@binding(1) @access(read) alive: Word[];
	@binding(2) @access(read) counters: Word[];
	@binding(3) @access(read_write) rows: Row[];
}

function cell(column: int32, stride: uint32, slot: uint32): uint32 {
	return vec2u(vec2i(column, 0)).x * stride + slot;
}

// Godot's copy: one 36-float row per particle, its first two vec4 the ones the row program reads.
function copyCs(input: CopyInput, b: CopyBindings): void {
	const k = input.id.x;
	if (k >= b.counters[COUNT_LIST_A].v + b.counters[COUNT_LIST_A + 1].v) { return; }
	const slot = b.alive[k].v;
	const stride = vec2u(vec2i(b.params.counts.x as int32, 0)).x;
	const left: float32 = 1.0 - b.columns[cell(AGE, stride, slot)].v / max(b.columns[cell(LIFETIME, stride, slot)].v, 0.000001);
	const at = k * 9;
	b.rows[at].v = vec4f(b.columns[cell(POS_X, stride, slot)].v, b.columns[cell(POS_Y, stride, slot)].v, b.columns[cell(POS_Z, stride, slot)].v, 0.004);
	b.rows[at + 1].v = vec4f(1.0, 0.5, 0.25, max(left, 0.0));
	for (let i: uint32 = 2; i < 9; i++) { b.rows[at + i].v = vec4f(0.0, 0.0, 0.0, 0.0); }
}

shaderCompute(copyProgram, copyCs, [64, 1, 1]);

struct RowInput {
	corner: Vec2f;
	root: Vec4f;
	color: Vec4f;
}

struct RowVaryings {
	particleColor: Vec4f;
	@builtin(position) clip: Vec4f;
}

struct RowFragmentInput {
	particleColor: Vec4f;
}

struct RowBindings {
	@binding(0) vertexParams: VertexParams;
}

function rowVs(input: RowInput, b: RowBindings): RowVaryings {
	const world = input.root.xyz + b.vertexParams.cameraRight.xyz * (input.corner.x * input.root.w) +
		b.vertexParams.cameraUp.xyz * (input.corner.y * input.root.w);
	return { particleColor: input.color, clip: b.vertexParams.viewProj * vec4f(world, 1.0) };
}

function rowFs(input: RowFragmentInput): Vec4f {
	return input.particleColor;
}

shaderModule(rowDraw, rowVs, rowFs);

function rowLayout(): DoorLayout {
	let layout = doorLayout([
		{ location: 0, format: "float32x2", buffer: 0 },
		{ location: 1, format: "float32x4", buffer: 1 },
		{ location: 2, format: "float32x4", buffer: 1 },
	], ["vertex", "instance"]);
	layout.buffers[1].arrayStride = ROW_FLOATS * 4;
	return layout;
}

const rowProgram = shaderProgramRegister(rowDrawModule, rowLayout());

function torch(time: float64): SimStep {
	return {
		gravity: vec3f(0.0, -0.5, 0.0),
		dt: STEP,
		origin: vec3f(0.0, 0.0, 0.0),
		speed: 1.5,
		turbulence: vec4f(1.0, shaderNoiseScale(9.0), 0.6, 0.0),
		turbulenceTime: time,
		turbulenceSpeed: vec4f(0.3, 0.1, 0.2, 0.2),
		lifetimeMin: 1.0,
		lifetimeMax: 1.0,
		firstAge: STEP,
		ageStep: STEP / ((SPAWN + 1) as float32),
		spawnCount: SPAWN,
		systemSeed: 0xC0FFEE,
	};
}

enum Arm { Step, Columns, Copy }

const CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };

function median(values: Vec<float64>): float64 {
	let sorted = values;
	sorted.sort();
	return sorted[Math.floor((sorted.length / 2) as float64) as int32];
}

function main(): void {
	doorSetup(metalSystemDevice(), null, 2, 0, 1);
	let sim = GpuSimState.create(CAPACITY);
	const target = RenderTarget.allocate(WIDTH, HEIGHT, PixelFormat.Rgba8, false);
	const layout = layoutOf([target.asColor(LoadAction.Clear, CLEAR)], NO_DEPTH);
	const cache = PipelineCache.empty();
	const state = RenderState.defaults().withCulling(Face.None).withDepth(false, Compare.Always);
	const columnsPipeline = pipelineFor(cache, columnsProgram(), programLayout(columnsProgram()), true, state, layout);
	const rowPipeline = pipelineFor(cache, rowProgram, programLayout(rowProgram), true, state, layout);
	const corners = doorMakeBufferOf(DOOR_BUFFER_VERTEX, COLUMNS_QUAD_CORNERS[0..8]);
	const indices = doorMakeBufferOf(DOOR_BUFFER_INDEX, COLUMNS_QUAD_INDICES[0..6]);
	let zeros: Vec<float32> = [];
	zeros.length = CAPACITY * ROW_FLOATS;
	const rows = doorMakeBufferOf(DOOR_BUFFER_STORAGE | DOOR_BUFFER_VERTEX, zeros[0..zeros.length]);
	const vertexParams: VertexParams = {
		viewProj: mat4x4f(vec4f(0.3, 0, 0, 0), vec4f(0, 0.53, 0, 0), vec4f(0, 0, 0.1, 0), vec4f(0, 0, 0.5, 1)),
		cameraRight: vec4f(1, 0, 0, 0), cameraUp: vec4f(0, 1, 0, 0), cameraPosition: vec4f(0, 0, 0, 1),
	};
	let counterBytes: Vec<uint8> = new Array(16);
	let time: float64 = 0.0;

	function frame(arm: Arm): void {
		stepGpu(sim, torch(time));
		time = time + (STEP as float64);
		if (arm == Arm.Copy) {
			const params: CopyParams = { counts: vec4f(sim.stride as float32, CAPACITY as float32, 0, 0) };
			beginComputePass();
			applyComputePipeline(computePipelineFor(copyProgram) as uint32);
			applyComputeResources([sim.columnsBuffer(), sim.aliveList(), sim.countersBuffer(), rows][0..4], [], [], []);
			applyComputeUniformsOf(0, [params][0..1]);
			computeDispatch(CAPACITY / SIM_WORKGROUP, 1, 1);
			endComputePass();
		}
		if (arm != Arm.Step) {
			let bindings: Vec<uint32> = new Array(DOOR_BINDING_LENGTH);
			bindings[DOOR_BINDING_VERTEX_BUFFER] = corners;
			bindings[DOOR_BINDING_VERTEX_BUFFER + 1] = arm == Arm.Copy ? rows : sim.aliveList();
			bindings[DOOR_BINDING_INDEX_BUFFER] = indices;
			const storage: Vec<DoorStorageBinding> = arm == Arm.Copy ? [] : [{ buffer: sim.columnsBuffer(), offset: 0, size: 0 }];
			const columnsParams: ColumnsParams = { shape: vec4f(sim.stride as float32, 0.004, 0, 0), color: vec4f(1, 0.5, 0.25, 1) };
			beginPass([target.asColor(LoadAction.Clear, CLEAR)], NO_DEPTH);
			doorApplyPipeline(arm == Arm.Copy ? rowPipeline : columnsPipeline);
			doorApplyStorageBindings(bindings, [0, 0], storage);
			doorApplyUniformsOf(0, [vertexParams][0..1]);
			if (arm == Arm.Columns) { doorApplyUniformsOf(1, [columnsParams][0..1]); }
			doorDrawIndirect(sim.drawRecord(), DRAW_RECORD_OFFSET, 1);
			endPass();
		}
		doorSubmitFrame();
		if (doorReadBuffer(sim.countersBuffer(), counterBytes) != 1) { console.log("readBuffer refused"); unreachable; }
	}

	for (let n = 0; n < WARM; n++) { frame(Arm.Columns); }
	const word = (i: int32): int32 => (counterBytes[i * 4] as int32) | ((counterBytes[i * 4 + 1] as int32) << 8) |
		((counterBytes[i * 4 + 2] as int32) << 16);
	const alive = word(COUNT_LIST_A) + word(COUNT_LIST_A + 1);
	console.log(`particlesGpu.live ${alive}`);
	let times: Vec<Vec<float64>> = [[], [], []];
	for (let round = 0; round < ROUNDS; round++) {
		for (const arm of [Arm.Step, Arm.Columns, Arm.Copy]) {
			for (let n = 0; n < FRAMES; n++) {
				const started = performance.now();
				frame(arm);
				times[arm as int32].push(performance.now() - started);
			}
		}
	}
	console.log(`particlesGpu.step.ms ${median(times[Arm.Step as int32])}`);
	console.log(`particlesGpu.columns.ms ${median(times[Arm.Columns as int32])}`);
	console.log(`particlesGpu.copy.ms ${median(times[Arm.Copy as int32])}`);
	closePipelines(cache);
	target.close();
	sim.destroy();
	doorShutdown();
}

main();
