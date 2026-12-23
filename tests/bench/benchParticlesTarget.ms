// Where the CPU target stops paying (ledger ~/metascript/.wt/traces/void-particles/sim-target.md):
// one workload, a torch in steady state at N live particles (1 s lifetime, gravity, turbulence),
// run per frame by T0 (update, write of ParticleVisual rows, upload, draw of the rows) and by the
// GPU executor (step, draw from the columns), N from 256 to 1M, and 64 systems of 256. A frame
// ends in a readback; `empty` is that round trip alone. At 1M it also times Godot's copy pass into
// 36-float rows (particles_copy.glsl @f62fdbde) against the draw from the columns. Metal, and D3D12 where `target.adapter` names the device.
// BENCH_BATCH=60 runs that many GPU frames to one wait, on a pixel of the target when they draw, as the VFX Graph
// player it is timed beside does (vfx-graph-speed.md); gpu.frame is then one of them.

import {
	COUNTERS, COUNT_ALIVE, DRAW_RECORD_OFFSET, GpuSimState, GpuStepPlan, endPart, firstPart, planStep, recordPart,
} from "../../src/particles/gpuExecutor";
import { GpuTurns, add, taken } from "../../src/particles/gpuTurns";
import { ParticleSystemAsset, ParticleSortMode, ShapeType, SimTarget, SimulationSpace } from "../../src/particles/asset";
import { constantCurve } from "../../src/particles/curve";
import { ParticleSystem, playSystem, updateSystem } from "../../src/particles/system";
import { PARTICLE_VISUAL_INSTANCE_STRIDE, ParticleWriter3D, sheetTiles, writeParticles } from "../../src/void3d/particleWriter";
import { AtlasTile } from "../../src/void3d/billboard";
import { Vec3, identity, translation, vec3 } from "../../src/math/math3d";
import { env } from "std/process";
import { Column, SimStep, Word } from "../../src/particles/simBlocks";
import { SimCurves, simCurves } from "../../src/particles/simTables";
import { compileCurves } from "../../src/particles/compiled";
import { axisRows } from "../../src/particles/spawnRun";
import { pointSpawns } from "../../src/test/particleSpawns";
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
	PixelFormat, doorApplyPipeline, doorApplyStorageBindings, doorApplyUniformsOf, doorDestroyBuffer, doorDraw,
	doorDrawIndirect, doorLayout, doorMakeBufferOf, doorReadBuffer, doorReadTexture, doorShutdown, doorSubmitFrame,
	doorUpdateBufferOf, doorDevice,
} from "../../src/gpu/doorGpu";
import {
	applyComputePipeline, applyComputeResources, applyComputeUniformsOf, beginComputePass,
	computeDispatch, computePipelineFor, endComputePass,
} from "../../src/gpu/doorCompute.ms";
import { getAdapterInfo } from "../../src/webgpu/device.ms";
import { openTargetDoor } from "../../src/test/targetDoor";

const STEP: float32 = 1.0 / 60.0;
const ROW_FLOATS: int32 = 36;
const WIDTH: int32 = 1920;
const HEIGHT: int32 = 1080;
const WARM: int32 = 90;
const BATCH: int32 = env.get("BENCH_BATCH") == "" ? 1 : parseInt(env.get("BENCH_BATCH")) as int32;
const FRAMES: int32 = BATCH > 1 ? 4 : 60;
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
	if (k >= b.counters[COUNT_ALIVE].v) { return; }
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

// BENCH_TURBULENCE=0 runs the torch without turbulence on both targets.
const TURBULENT: boolean = env.get("BENCH_TURBULENCE") != "0";
// BENCH_MODULES=1 adds velocity, drag, limit, noise, rotation, looks by speed and a texture sheet.
const MODULES: boolean = env.get("BENCH_MODULES") == "1";
// BENCH_SYSTEMS=1 adds the many-systems rows to the counts BENCH_TARGET names.
// BENCH_CPU=0 leaves the CPU arm out, for counts it takes minutes over.
const CPU_ARM: boolean = env.get("BENCH_CPU") != "0";
// BENCH_DRAW=0 leaves the GPU target's draw out, so its frame is the step.
const DRAWS: boolean = env.get("BENCH_DRAW") != "0";

function rowsOf(a: ParticleSystemAsset): SimCurves {
	const compiled = compileCurves(a);
	if (!compiled.ok) { throw new Error("benchParticlesTarget: curves refused"); }
	const rows = simCurves(a, compiled.value);
	if (!rows.ok) { throw new Error(`benchParticlesTarget: ${rows.error}`); }
	return rows.value;
}

const torchRows: SimCurves = rowsOf(torchAsset(256));

function torch(time: float64, spawn: uint32): SimStep {
	return {
		gravity: vec3f(0.0, -0.5, 0.0),
		dt: STEP,
		turbulence: vec4f(1.0, shaderNoiseScale(9.0), (TURBULENT ? 0.6 : 0.0) as float32, 0.0),
		turbulenceTime: time,
		turbulenceSpeed: vec4f(0.3, 0.1, 0.2, 0.2),
		spawns: pointSpawns(vec3f(0.0, 0.0, 0.0), spawn, STEP, STEP / ((spawn + 1) as float32)),
		systemSeed: 0xC0FFEE,
		start: torchRows.start,
		looks: torchRows.looks,
		motion: torchRows.motion,
		speedLooks: torchRows.speedLooks,
		modules: torchRows.modules,
		noiseOffset: 0.0,
		noiseScroll: 0.0,
		origin: vec3f(0.0, 0.0, 0.0),
		across: axisRows(identity()),
		back: axisRows(identity()),
	};
}

// T0's form of the same torch: no module the GPU blocks lack.
function torchAsset(live: int32): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.main.duration = 5.0;
	a.main.loop = true;
	a.main.maxParticles = live + live / 8 + 64;
	a.main.startLifetime = constantCurve(1.0);
	a.main.startSpeed = constantCurve(1.5);
	a.main.startSizeX = constantCurve(0.004);
	a.main.gravityModifier = constantCurve(0.05);
	a.main.simulationSpace = SimulationSpace.World;
	a.emission.rateOverTime = constantCurve(live as float32);
	a.shape.shapeType = ShapeType.Sphere;
	a.shape.radius = 0.0;
	a.turbulence.enabled = TURBULENT;
	a.turbulence.noiseStrength = 1.0;
	a.turbulence.noiseScale = 9.0;
	a.turbulence.noiseSpeed = vec3(0.3, 0.1, 0.2);
	a.turbulence.noiseSpeedRandom = 0.2;
	a.turbulence.influence = constantCurve(0.6);
	a.renderer.sortMode = ParticleSortMode.None;
	a.simTarget = SimTarget.Cpu;
	if (MODULES) {
		a.velocityOverLifetime.enabled = true;
		a.velocityOverLifetime.orbitalY = constantCurve(2.0);
		a.limitVelocityOverLifetime.enabled = true;
		a.limitVelocityOverLifetime.limit = constantCurve(1.0);
		a.limitVelocityOverLifetime.drag = constantCurve(0.3);
		a.noise.enabled = true;
		a.noise.strengthX = constantCurve(0.5);
		a.rotationOverLifetime.enabled = true;
		a.rotationBySpeed.enabled = true;
		a.sizeBySpeed.enabled = true;
		a.colorBySpeed.enabled = true;
		a.textureSheetAnimation.enabled = true;
		a.textureSheetAnimation.numTilesX = 4;
		a.textureSheetAnimation.numTilesY = 4;
	}
	return a;
}

struct CpuArm {
	sys: ParticleSystem;
	writer: ParticleWriter3D;
	out: Vec<float32>;
	rows: uint32;
	written: int32;
}

struct GpuArm {
	sim: GpuSimState;
	spawn: uint32;
	time: float64;
}

const CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const tiles: Vec<AtlasTile> = sheetTiles({ u: 0.0, v: 0.0, u2: 1.0, v2: 1.0 }, MODULES ? 4 : 1, MODULES ? 4 : 1);

function median(values: Vec<float64>): float64 {
	let sorted = values;
	sorted.sort();
	return sorted[Math.floor((sorted.length / 2) as float64) as int32];
}

let targets: Vec<RenderTarget> = [];
let columnsPipeline: uint32 = 0;
let rowPipeline: uint32 = 0;
let corners: uint32 = 0;
let indices: uint32 = 0;
const vertexParams: VertexParams = {
	viewProj: mat4x4f(vec4f(0.3, 0, 0, 0), vec4f(0, 0.53, 0, 0), vec4f(0, 0, 0.1, 0), vec4f(0, 0, 0.5, 1)),
	cameraRight: vec4f(1, 0, 0, 0), cameraUp: vec4f(0, 1, 0, 0), cameraPosition: vec4f(0, 0, 0, 1),
};
const world = translation(0.0, 0.0, 0.0);
const eye: Vec3 = vec3(0.0, 0.0, 10.0);
const forward: Vec3 = vec3(0.0, 0.0, -1.0);

function makeCpu(live: int32): CpuArm {
	const made = ParticleSystem.create(torchAsset(live), 7);
	if (!made.ok) { console.log(`create failed ${made.error}`); unreachable; }
	let sys = made.value;
	sys.clock.fixedStep = STEP as float64;
	playSystem(sys, world);
	let out: Vec<float32> = [];
	out.length = (sys.capacity as int32) * PARTICLE_VISUAL_INSTANCE_STRIDE;
	const rows = doorMakeBufferOf(DOOR_BUFFER_VERTEX, out[0..out.length]);
	return { sys, writer: ParticleWriter3D.create(), out, rows, written: 0 };
}

function makeGpu(live: int32): GpuArm {
	return { sim: GpuSimState.create(live + live / 8 + 64), spawn: Math.ceil((live as float64) / 60.0) as uint32, time: 0.0 };
}

// The CPU part of T0's frame: update, write, upload.
function cpuWork(ref arm: CpuArm): void {
	const d = updateSystem(arm.sys, STEP as float64, world);
	const w = writeParticles(arm.writer, arm.sys, tiles, eye, forward, vec3(0.0, 0.0, 0.0), arm.out);
	if (!w.ok) { console.log(`write failed ${w.error}`); unreachable; }
	arm.written = w.value;
	if (arm.written > 0) { const u = doorUpdateBufferOf(arm.rows, arm.out[0..arm.written * PARTICLE_VISUAL_INSTANCE_STRIDE]); }
}

function cpuWorkAll(ref arms: Vec<CpuArm>): void {
	for (let i = 0; i < arms.length; i++) {
		let arm = arms[i];
		cpuWork(arm);
		arms[i] = arm;
	}
}

function bindingsOf(instances: uint32): Vec<uint32> {
	let bindings: Vec<uint32> = new Array(DOOR_BINDING_LENGTH);
	bindings[DOOR_BINDING_VERTEX_BUFFER] = corners;
	bindings[DOOR_BINDING_VERTEX_BUFFER + 1] = instances;
	bindings[DOOR_BINDING_INDEX_BUFFER] = indices;
	return bindings;
}

function drawCpu(arms: Vec<CpuArm>): void {
	beginPass([targets[0].asColor(LoadAction.Clear, CLEAR)], NO_DEPTH);
	doorApplyPipeline(rowPipeline);
	for (const arm of arms) {
		if (arm.written == 0) { continue; }
		doorApplyStorageBindings(bindingsOf(arm.rows), [0, 0], []);
		doorApplyUniformsOf(0, [vertexParams][0..1]);
		doorDraw(0, 6, arm.written);
	}
	endPass();
}

// The systems' dispatches in turns, as system.ms records a frame's.
function stepAll(ref arms: Vec<GpuArm>): void {
	let turns: GpuTurns<GpuStepPlan> = { works: [], entries: [], last: [], turns: 0 };
	for (let i = 0; i < arms.length; i++) {
		let arm = arms[i];
		const plan = planStep(arm.sim, torch(arm.time, arm.spawn));
		turns.add(plan, plan.endPart() - plan.firstPart(), i as int32);
		arm.time = arm.time + (STEP as float64);
		arms[i] = arm;
	}
	const steps = turns.taken();
	beginComputePass();
	for (const turn of steps.order) {
		recordPart(steps.works[turn.work], steps.works[turn.work].firstPart() + turn.part, torchRows);
	}
	endComputePass();
}

function drawGpu(arms: Vec<GpuArm>): void {
	beginPass([targets[0].asColor(LoadAction.Clear, CLEAR)], NO_DEPTH);
	doorApplyPipeline(columnsPipeline);
	for (const arm of arms) {
		const columnsParams: ColumnsParams = { shape: vec4f(arm.sim.stride as float32, 0.004, 0, 0), color: vec4f(1, 0.5, 0.25, 1) };
		const storage: Vec<DoorStorageBinding> = [{ buffer: arm.sim.columnsBuffer(), offset: 0, size: 0 }];
		doorApplyStorageBindings(bindingsOf(arm.sim.aliveList()), [0, 0], storage);
		doorApplyUniformsOf(0, [vertexParams][0..1]);
		doorApplyUniformsOf(1, [columnsParams][0..1]);
		doorDrawIndirect(arm.sim.drawRecord(), DRAW_RECORD_OFFSET, 1);
	}
	endPass();
}

function finish(buffer: uint32): Vec<uint8> {
	let counterBytes: Vec<uint8> = new Array(COUNTERS * 4);
	doorSubmitFrame();
	if (doorReadBuffer(buffer, counterBytes) != 1) { console.log("readBuffer refused"); unreachable; }
	return counterBytes;
}

// Waits on a pixel, which the draw writes and a readback of the counters does not wait for.
function finishShown(): void {
	let texel: Vec<uint8> = new Array(4);
	doorSubmitFrame();
	if (doorReadTexture(targets[0].image, 0, 0, 1, 1, texel) != 1) { console.log("readTexture refused"); unreachable; }
}

// What the kernels say is alive, without which a fast step proves nothing.
function livingOnGpu(sim: GpuSimState): int32 {
	const bytes = finish(sim.countersBuffer());
	const at = COUNT_ALIVE * 4;
	return (bytes[at] as int32) + (bytes[at + 1] as int32) * 256 + (bytes[at + 2] as int32) * 65536 + (bytes[at + 3] as int32) * 16777216;
}

// One workload of `systems` systems of `live` particles; prints its rows under `name`.
function sweep(name: string, systems: int32, live: int32): void {
	let cpus: Vec<CpuArm> = [];
	let gpus: Vec<GpuArm> = [];
	for (let i = 0; i < systems; i++) {
		if (CPU_ARM) { cpus.push(makeCpu(live)); }
		gpus.push(makeGpu(live));
	}
	const sync = gpus[0].sim.countersBuffer();
	const _done = finish(sync);
	for (let n = 0; n < WARM; n++) {
		cpuWorkAll(cpus);
		stepAll(gpus);
		const _done = finish(sync);
	}
	let cpuMs: Vec<float64> = [];
	let cpuFrame: Vec<float64> = [];
	let gpuEncode: Vec<float64> = [];
	let gpuFrame: Vec<float64> = [];
	let empty: Vec<float64> = [];
	for (let round = 0; round < ROUNDS; round++) {
		for (let n = 0; n < FRAMES; n++) {
			const started = performance.now();
			cpuWorkAll(cpus);
			const worked = performance.now();
			drawCpu(cpus);
			const _done = finish(sync);
			cpuMs.push(worked - started);
			cpuFrame.push(performance.now() - started);
		}
		for (let n = 0; n < FRAMES; n++) {
			const started = performance.now();
			for (let s = 1; s < BATCH; s++) {
				stepAll(gpus);
				if (DRAWS) { drawGpu(gpus); }
				doorSubmitFrame();
			}
			stepAll(gpus);
			if (DRAWS) { drawGpu(gpus); }
			const encoded = performance.now();
			if (BATCH > 1 && DRAWS) { finishShown(); } else { const _done = finish(sync); }
			gpuEncode.push((encoded - started) / BATCH);
			gpuFrame.push((performance.now() - started) / BATCH);
		}
		for (let n = 0; n < FRAMES; n++) {
			const started = performance.now();
			const _done = finish(sync);
			empty.push(performance.now() - started);
		}
	}
	let alive: int32 = 0;
	for (const arm of cpus) { alive += arm.sys.count; }
	let onGpu: int32 = 0;
	for (const arm of gpus) { onGpu += livingOnGpu(arm.sim); }
	console.log(`target.${name}.live ${alive} on the CPU, ${onGpu} of ${systems * live} on the GPU`);
	if (onGpu < systems * live * 9 / 10) { throw new Error("benchParticlesTarget: the GPU's particles are not alive, its times say nothing"); }
	console.log(`target.${name}.cpu.work.ms ${median(cpuMs)}`);
	console.log(`target.${name}.cpu.frame.ms ${median(cpuFrame)}`);
	console.log(`target.${name}.gpu.encode.ms ${median(gpuEncode)}`);
	console.log(`target.${name}.gpu.frame.ms ${median(gpuFrame)}`);
	console.log(`target.${name}.empty.ms ${median(empty)}`);
	for (const arm of gpus) { arm.sim.destroy(); }
	for (const arm of cpus) { doorDestroyBuffer(arm.rows); }
}

function main(): void {
	openTargetDoor(false, false);
	console.log(`target.adapter ${doorDevice().getAdapterInfo().device}`);
	targets.push(RenderTarget.allocate(WIDTH, HEIGHT, PixelFormat.Rgba8, false));
	const layout = layoutOf([targets[0].asColor(LoadAction.Clear, CLEAR)], NO_DEPTH);
	const cache = PipelineCache.empty();
	const state = RenderState.defaults().withCulling(Face.None).withDepth(false, Compare.Always);
	columnsPipeline = pipelineFor(cache, columnsProgram(), programLayout(columnsProgram()), true, state, layout);
	rowPipeline = pipelineFor(cache, rowProgram, programLayout(rowProgram), true, state, layout);
	corners = doorMakeBufferOf(DOOR_BUFFER_VERTEX, COLUMNS_QUAD_CORNERS[0..8]);
	indices = doorMakeBufferOf(DOOR_BUFFER_INDEX, COLUMNS_QUAD_INDICES[0..6]);
	const only = env.get("BENCH_TARGET");
	let counts: Vec<int32> = [16, 64, 256, 1024, 4096, 16384, 65536, 262144, 1048576];
	if (only != "") {
		counts = [];
		for (const part of only.split(",")) { counts.push(parseInt(part) as int32); }
	}
	const tag = TURBULENT ? "turbulent" : "plain";
	for (const live of counts) { sweep(`${tag}.n${live}`, 1, live); }
	if (only == "" || env.get("BENCH_SYSTEMS") == "1") {
		sweep(`${tag}.s64x256`, 64, 256);
		sweep(`${tag}.s16x4096`, 16, 4096);
	}
	closePipelines(cache);
	targets[0].close();
	doorShutdown();
}

main();
