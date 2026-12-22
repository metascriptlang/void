// Uniform-upload cost through the door (docs/VOID2D.md "Uniform snapshot checkpoint" and the
// measurement paragraph after it). BENCH_UNIFORMS_DRAWS draws (default 1024, one 8x8 scissor cell
// each) for BENCH_UNIFORMS_FRAMES frames (default 300) per scenario, offscreen: no window and no
// present, so a plain `run-remote` run on Windows needs no desk session, but the real adapter
// needs one (BENCH_UNIFORMS_WARP=1 selects WARP, whose GPU time means nothing).
//
// Per scenario it prints, with the door's calls only inside the timed region:
//   uniforms.<scenario>.encodeUs    median per-draw microseconds of beginPass..endPass
//   uniforms.<scenario>.frameMs     median, p90, first frame (ring growth) of that region
//   uniforms.<scenario>.submitMs    median doorSubmitFrame
//   uniforms.<scenario>.gpuMs       median GPU time of the pass when the device times it
//   uniforms.<scenario>.applies / ringBytes / ringGrowths / ringId changes
// A fast wrong path cannot pass: on frames 0, 1, the middle and the last the target (or the
// compute result buffer) is read back and every cell is compared with the value the CPU applied
// for it, in that frame's own values, so a stale ring offset, a lost block or a slot swap fails.

import { env, exit } from "std/process";
import { computeModule, programSource } from "../../src/shader/descriptor";
import { glslComputeIr } from "../../src/shader/emit";
import { ShaderTarget } from "../../src/shader/layout";
import { shaderProgram } from "../../src/shader/program";
import {
	AtomicU32, Vec2f, Vec3u, Vec4f, access, atomicStore, binding, bitcastF32toU32, builtin, vec4f,
} from "../../src/shader/std";
import { GPUShaderModuleDescriptor } from "../../src/webgpu/types.ms";
import { Vec4 } from "../../src/math/math3d";
import { Face, RenderState, Compare } from "../../src/gpu/state";
import { PipelineCache, closePipelines, pipelineFor } from "../../src/gpu/pipeline";
import { NO_DEPTH, RenderTarget, beginPass, layoutOf } from "../../src/gpu/target";
import { endPass, programLayout } from "../../src/gpu/door";
import { DOOR_BINDING_LENGTH } from "../../src/gpu/doorWords";
import {
	DOOR_BUFFER_VERTEX, DOOR_STAT_UNIFORM_APPLIES, DOOR_STAT_UNIFORM_RING_BYTES,
	PixelFormat, LoadAction, doorSetup, doorShutdown, doorMakeBufferOf, doorApplyPipeline,
	doorApplyBindings, doorApplyUniformsOf, doorApplyScissor, doorDraw, doorReadTexture,
	doorReadBuffer, doorSubmitFrame, doorFrameStat, doorUniformRingId, doorEnableGpuTimer,
	doorGpuTimerFrame, doorGpuTimerState, doorGpuTimerPassCount, doorGpuTimerPassMs,
} from "../../src/gpu/doorGpu";
import { GPU_TIMER_ON } from "../../src/gpu/gpuTimer";
import {
	applyComputeBindings, applyComputePipeline, applyComputeUniformsOf, beginComputePass,
	computeDispatch, computePipelineFor, endComputePass, makeStorageBuffer, registerComputePrograms,
} from "../../src/gpu/doorCompute";

when (macos) {
	import { metalSystemDevice } from "../../src/test/metalDevice.h";
	@compile("../../src/test/metalDevice.m");
} else {
	import { doorSetupWith } from "../../src/gpu/doorGpu.ms";
	import { D3D12_DEBUG_LAYER } from "../../src/test/d3d12DebugLayer";
}

struct BlockA { va: Vec4f; }
struct BlockB { vb: Vec4f; }
struct BlockC { vc: Vec4f; }

struct VertexInput { position: Vec2f; }
struct VertexOutput { @builtin(position) position: Vec4f; }
struct FragmentInput { @builtin(position) position: Vec4f; }
struct OneBlock { @binding(0) a: BlockA; }
struct TwoBlocks { @binding(0) a: BlockA; @binding(1) b: BlockB; }
struct ThreeBlocks {
	@binding(0) a: BlockA;
	@binding(1) b: BlockB;
	@binding(2) c: BlockC;
}

function benchVs(input: VertexInput): VertexOutput {
	return { position: vec4f(input.position.x, input.position.y, 0.0, 1.0) };
}

function noneFs(input: FragmentInput): Vec4f { return vec4f(0.25, 0.5, 0.75, 1.0); }
function oneFs(b: OneBlock): Vec4f { return vec4f(b.a.va.x, b.a.va.y, b.a.va.z, 1.0); }
function twoFs(b: TwoBlocks): Vec4f { return vec4f(b.a.va.x, b.b.vb.y, b.a.va.z, 1.0); }
function threeFs(b: ThreeBlocks): Vec4f { return vec4f(b.a.va.x, b.b.vb.y, b.c.vc.z, 1.0); }

shaderProgram(benchNone, benchVs, noneFs);
shaderProgram(benchOne, benchVs, oneFs);
shaderProgram(benchTwo, benchVs, twoFs);
shaderProgram(benchThree, benchVs, threeFs);

export struct KernelInput { @builtin(globalInvocationId) id: Vec3u; }
export struct Cell { value: uint32; }
export struct Slot { value: AtomicU32; }
export struct Dispatch { factor: float32; bias: float32; base: float32; pad: float32; }
export struct KernelBindings {
	@binding(0) block: Dispatch;
	@binding(0) @access(read) source: Cell[];
	@binding(1) @access(read_write) result: Slot[];
}

// Block fields are float32 because a uniform block is float-only on GL; the CPU hands them over as
// uint32 bits, and a uint32 index is what the HLSL printer indexes a storage array with. An int32
// index into `result` wrote only element 0 on d3d12 and worked on Metal; its cause is not isolated.
export function benchKernel(input: KernelInput, b: KernelBindings): void {
	const i = input.id.x;
	const at = i + bitcastF32toU32(b.block.base);
	const v = b.source[i].value * bitcastF32toU32(b.block.factor) + bitcastF32toU32(b.block.bias);
	atomicStore(b.result[at].value, v);
}

const SIZE: int32 = 256;
const CELL: int32 = 8;
const CELLS_PER_ROW: int32 = SIZE / CELL;
const KERNEL_WIDTH: int32 = 8;
const CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
const TOLERANCE: int32 = 1;

const NONE: int32 = 0;
const ONE: int32 = 1;
const TWO: int32 = 2;
const THREE: int32 = 3;
const DISTINCT: int32 = 0;
const REPEATED: int32 = 1;
const ONLY_FIRST: int32 = 2;

when (macos) { const BACKEND: string = "metal"; } else { const BACKEND: string = "d3d12"; }

let draws: int32 = 1024;
let frames: int32 = 300;
let failed = false;

function envInt(name: string, fallback: int32): int32 {
	const given = env.get(name);
	if (given == "") { return fallback; }
	const parsed = parseInt(given) as int32;
	if (parsed <= 0) { console.log(`${name} must be positive, got ${given}`); unreachable; }
	return parsed;
}

function fail(scenario: string, message: string): void {
	console.log(`FAIL uniforms.${BACKEND}.${scenario}: ${message}`);
	failed = true;
}

function channel(seed: int32, which: int32): int32 {
	const k = seed & 0xFFFFF;
	if (which == 0) { return (k * 7 + 1) & 255; }
	if (which == 1) { return (k * 13 + 5) & 255; }
	return (k * 29 + 11) & 255;
}

function fill(ref block: Vec<float32>, seed: int32): void {
	block[0] = (channel(seed, 0) as float32) / 255.0;
	block[1] = (channel(seed, 1) as float32) / 255.0;
	block[2] = (channel(seed, 2) as float32) / 255.0;
	block[3] = 1.0;
}

function slotSeed(variation: int32, slot: int32, cell: int32, frame: int32): int32 {
	const base = slot * 100003 + frame * 3;
	if (variation == REPEATED) { return base + 77; }
	if (variation == ONLY_FIRST && slot != 0) { return base + 1000; }
	return base + cell + slot * 1000;
}

function openDoor(): void {
	when (macos) { doorSetup(metalSystemDevice(), null, 2, 0, 1); }
	else {
		doorSetupWith({
			device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1,
			warp: env.get("BENCH_UNIFORMS_WARP") != "", debug: D3D12_DEBUG_LAYER,
		});
	}
}

function timerOn(): boolean {
	if (doorGpuTimerState() == GPU_TIMER_ON) { return true; }
	return doorEnableGpuTimer(2) == GPU_TIMER_ON;
}

function sorted(values: Vec<float64>): Vec<float64> {
	let out: Vec<float64> = [];
	for (let i = 0; i < values.length; i++) { out.push(values[i]); }
	for (let i = 1; i < out.length; i++) {
		const held = out[i];
		let j = i - 1;
		while (j >= 0 && out[j] > held) { out[j + 1] = out[j]; j--; }
		out[j + 1] = held;
	}
	return out;
}

function percentile(values: Vec<float64>, p: float64): float64 {
	if (values.length == 0) { return 0.0; }
	const s = sorted(values);
	let at = ((s.length as float64) * p) as int32;
	if (at >= s.length) { at = s.length - 1; }
	return s[at];
}

function checkedFrame(frame: int32): boolean {
	return frame == 0 || frame == 1 || frame == frames / 2 || frame == frames - 1;
}

function pixelAt(bytes: Readonly<Span<uint8>>, x: int32, y: int32, which: int32): int32 {
	return bytes[(y * SIZE + x) * 4 + which] as int32;
}

function within(got: int32, want: int32): boolean {
	return got >= want - TOLERANCE && got <= want + TOLERANCE;
}

function verifyCells(scenario: string, kind: int32, variation: int32, frame: int32, bytes: Readonly<Span<uint8>>): void {
	let bad = 0;
	for (let cell = 0; cell < draws; cell++) {
		const x = (cell % CELLS_PER_ROW) * CELL + CELL / 2;
		const y = (cell / CELLS_PER_ROW) * CELL + CELL / 2;
		const a = slotSeed(variation, 0, cell, frame);
		const b = slotSeed(variation, 1, cell, frame);
		const c = slotSeed(variation, 2, cell, frame);
		let r = 64;
		let g = 128;
		let bl = 191;
		if (kind == ONE) { r = channel(a, 0); g = channel(a, 1); bl = channel(a, 2); }
		if (kind == TWO) { r = channel(a, 0); g = channel(b, 1); bl = channel(a, 2); }
		if (kind == THREE) { r = channel(a, 0); g = channel(b, 1); bl = channel(c, 2); }
		if (!within(pixelAt(bytes, x, y, 0), r) || !within(pixelAt(bytes, x, y, 1), g) ||
			!within(pixelAt(bytes, x, y, 2), bl)) {
			if (bad == 0) {
				fail(scenario, `frame ${frame} cell ${cell} read ${pixelAt(bytes, x, y, 0)},` +
					`${pixelAt(bytes, x, y, 1)},${pixelAt(bytes, x, y, 2)} want ${r},${g},${bl}`);
			}
			bad++;
		}
	}
	if (bad > 0) { console.log(`uniforms.${BACKEND}.${scenario}.badCells ${bad}`); }
}

function applyBlocks(kind: int32, variation: int32, cell: int32, frame: int32, ref block: Vec<float32>): void {
	for (let slot = 0; slot < kind; slot++) {
		if (variation == ONLY_FIRST && slot != 0) { continue; }
		fill(block, slotSeed(variation, slot, cell, frame));
		doorApplyUniformsOf(slot, block);
	}
}

function programOf(kind: int32): int32 {
	if (kind == ONE) { return benchOne; }
	if (kind == TWO) { return benchTwo; }
	if (kind == THREE) { return benchThree; }
	return benchNone;
}

function scenario(name: string, kind: int32, variation: int32): void {
	openDoor();
	defer doorShutdown();
	const gpuTimed = timerOn();
	const target = RenderTarget.allocate(SIZE, SIZE, PixelFormat.Rgba8, false);
	defer target.close();
	const layout = layoutOf([target.asColor(LoadAction.Clear, CLEAR)], NO_DEPTH);
	const cache = PipelineCache.empty();
	defer closePipelines(cache);
	const state = RenderState.defaults().withCulling(Face.None).withDepth(false, Compare.Always);
	const program = programOf(kind);
	const pipeline = pipelineFor(cache, program, programLayout(program), false, state, layout);
	const vertices: Vec<float32> = [-1, -1, 1, -1, 1, 1, -1, -1, 1, 1, -1, 1];
	let words: Vec<uint32> = new Array(DOOR_BINDING_LENGTH);
	words[0] = doorMakeBufferOf(DOOR_BUFFER_VERTEX, vertices);
	let block: Vec<float32> = [0.0, 0.0, 0.0, 1.0];
	let frameMs: Vec<float64> = [];
	let submitMs: Vec<float64> = [];
	let cycleMs: Vec<float64> = [];
	let gpuMs: Vec<float64> = [];
	let firstFrameMs = 0.0;
	let growths = 0;
	let lastRing = doorUniformRingId();
	let lastTimerFrame: int64 = -1;
	for (let frame = 0; frame < frames; frame++) {
		const t0 = performance.now();
		beginPass([target.asColor(LoadAction.Clear, CLEAR)], NO_DEPTH);
		doorApplyPipeline(pipeline);
		doorApplyBindings(words, [0]);
		if (variation == ONLY_FIRST) {
			for (let slot = 1; slot < kind; slot++) {
				fill(block, slotSeed(variation, slot, 0, frame));
				doorApplyUniformsOf(slot, block);
			}
		}
		for (let cell = 0; cell < draws; cell++) {
			applyBlocks(kind, variation, cell, frame, block);
			doorApplyScissor((cell % CELLS_PER_ROW) * CELL, (cell / CELLS_PER_ROW) * CELL, CELL, CELL);
			doorDraw(0, 6, 1);
		}
		endPass();
		const t1 = performance.now();
		if (checkedFrame(frame)) {
			let bytes: Vec<uint8> = new Array(SIZE * SIZE * 4);
			if (doorReadTexture(target.image, 0, 0, SIZE, SIZE, bytes) != 1) { console.log("readTexture failed"); unreachable; }
			verifyCells(name, kind, variation, frame, bytes);
		}
		const t2 = performance.now();
		doorSubmitFrame();
		const t3 = performance.now();
		if (frame == 0) { firstFrameMs = t1 - t0; } else if (frame >= 20) { frameMs.push(t1 - t0); }
		if (frame >= 20 && !checkedFrame(frame)) { submitMs.push(t3 - t2); cycleMs.push(t3 - t0); }
		const ring = doorUniformRingId();
		if (ring != lastRing) { growths++; lastRing = ring; }
		if (gpuTimed && doorGpuTimerFrame() != lastTimerFrame) {
			lastTimerFrame = doorGpuTimerFrame();
			if (doorGpuTimerPassCount() > 0 && frame >= 20) { gpuMs.push(doorGpuTimerPassMs(0)); }
		}
	}
	const median = percentile(frameMs, 0.5);
	const row = `uniforms.${BACKEND}.${name}`;
	console.log(`${row}.encodeUs ${(median * 1000.0) / (draws as float64)}`);
	console.log(`${row}.frameMs median ${median} p90 ${percentile(frameMs, 0.9)} first ${firstFrameMs}`);
	console.log(`${row}.submitMs ${percentile(submitMs, 0.5)} cycleMs ${percentile(cycleMs, 0.5)}`);
	console.log(`${row}.gpuMs ${gpuTimed ? String(percentile(gpuMs, 0.5)) : "unsupported"}`);
	console.log(`${row}.applies ${doorFrameStat(DOOR_STAT_UNIFORM_APPLIES)} ringBytes ` +
		`${doorFrameStat(DOOR_STAT_UNIFORM_RING_BYTES)} ringGrowths ${growths} frames ${frames}`);
}

function kernelDescriptor(index: int32): GPUShaderModuleDescriptor {
	const module = computeModule(glslComputeIr(benchKernel, [8, 1, 1]), []);
	if (!module.ok) { console.log(`benchKernel: ${module.error}`); unreachable; }
	when (macos) { const target = ShaderTarget.Msl; } else { const target = ShaderTarget.Hlsl5; }
	const source = programSource(module.value, target);
	if (!source.ok) { console.log(`benchKernel: ${source.error}`); unreachable; }
	if (source.value.refusal != "") { console.log(`benchKernel: ${source.value.refusal}`); unreachable; }
	let descriptor: GPUShaderModuleDescriptor = {
		label: "benchKernel",
		computeCode: source.value.computeCode,
		computeEntryPoint: source.value.entryPoint,
	};
	descriptor.workgroupSize = [
		source.value.reflection.workgroupSize[0],
		source.value.reflection.workgroupSize[1],
		source.value.reflection.workgroupSize[2],
	];
	for (let i = 0; i < source.value.reflection.bindings.length; i++) {
		descriptor.bindings.push(source.value.reflection.bindings[i]);
	}
	return descriptor;
}

function wordAt(bytes: Readonly<Span<uint8>>, index: int32): int32 {
	const at = index * 4;
	return (bytes[at] as int32) | ((bytes[at + 1] as int32) << 8) |
		((bytes[at + 2] as int32) << 16) | ((bytes[at + 3] as int32) << 24);
}

function computeScenario(name: string, repeated: boolean): void {
	openDoor();
	defer doorShutdown();
	const gpuTimed = timerOn();
	const base = registerComputePrograms(kernelDescriptor, 1);
	const pipeline = computePipelineFor(base);
	let values: Vec<uint32> = [];
	for (let i = 0; i < KERNEL_WIDTH; i++) { values.push((i + 1) as uint32); }
	let zeros: Vec<uint32> = [];
	for (let i = 0; i < draws * KERNEL_WIDTH; i++) { zeros.push(0); }
	const source = makeStorageBuffer(values);
	const result = makeStorageBuffer(zeros);
	let block: Vec<uint32> = [1, 0, 0, 0];
	let frameMs: Vec<float64> = [];
	let submitMs: Vec<float64> = [];
	let cycleMs: Vec<float64> = [];
	let gpuMs: Vec<float64> = [];
	let growths = 0;
	let firstFrameMs = 0.0;
	let lastRing = doorUniformRingId();
	let lastTimerFrame: int64 = -1;
	for (let frame = 0; frame < frames; frame++) {
		const t0 = performance.now();
		beginComputePass();
		applyComputePipeline(pipeline);
		applyComputeBindings([source, result]);
		for (let j = 0; j < draws; j++) {
			block[0] = repeated ? 3 : ((1 + j % 5) as uint32);
			block[1] = repeated ? 7 : ((j + (frame % 100) * 1000) as uint32);
			block[2] = (j * KERNEL_WIDTH) as uint32;
			applyComputeUniformsOf(0, block);
			computeDispatch(1, 1, 1);
		}
		endComputePass();
		const t1 = performance.now();
		if (checkedFrame(frame)) {
			let bytes: Vec<uint8> = new Array(draws * KERNEL_WIDTH * 4);
			if (doorReadBuffer(result, bytes) != 1) { console.log("readBuffer failed"); unreachable; }
			let bad = 0;
			for (let j = 0; j < draws; j++) {
				const factor = repeated ? 3 : 1 + j % 5;
				const bias = repeated ? 7 : j + (frame % 100) * 1000;
				for (let i = 0; i < KERNEL_WIDTH; i++) {
					if (wordAt(bytes, j * KERNEL_WIDTH + i) != (values[i] as int32) * factor + bias) {
						if (bad == 0) {
							let dump = "";
							for (let w = 0; w < 24 && w < draws * KERNEL_WIDTH; w++) { dump = dump + String(wordAt(bytes, w)) + " "; }
							console.log(`uniforms.${BACKEND}.${name}.firstWords ${dump}`);
						}
						if (bad == 0) { fail(name, `frame ${frame} dispatch ${j} lane ${i} read ${wordAt(bytes, j * KERNEL_WIDTH + i)} want ${(values[i] as int32) * factor + bias}`); }
						bad++;
					}
				}
			}
			if (bad > 0) { console.log(`uniforms.${BACKEND}.${name}.badCells ${bad}`); }
		}
		const t2 = performance.now();
		doorSubmitFrame();
		const t3 = performance.now();
		if (frame == 0) { firstFrameMs = t1 - t0; } else if (frame >= 20) { frameMs.push(t1 - t0); }
		if (frame >= 20 && !checkedFrame(frame)) { submitMs.push(t3 - t2); cycleMs.push(t3 - t0); }
		const ring = doorUniformRingId();
		if (ring != lastRing) { growths++; lastRing = ring; }
		if (gpuTimed && doorGpuTimerFrame() != lastTimerFrame) {
			lastTimerFrame = doorGpuTimerFrame();
			if (doorGpuTimerPassCount() > 0 && frame >= 20) { gpuMs.push(doorGpuTimerPassMs(0)); }
		}
	}
	const median = percentile(frameMs, 0.5);
	const row = `uniforms.${BACKEND}.${name}`;
	console.log(`${row}.encodeUs ${(median * 1000.0) / (draws as float64)}`);
	console.log(`${row}.frameMs median ${median} p90 ${percentile(frameMs, 0.9)} first ${firstFrameMs}`);
	console.log(`${row}.submitMs ${percentile(submitMs, 0.5)} cycleMs ${percentile(cycleMs, 0.5)}`);
	console.log(`${row}.gpuMs ${gpuTimed ? String(percentile(gpuMs, 0.5)) : "unsupported"}`);
	console.log(`${row}.applies ${doorFrameStat(DOOR_STAT_UNIFORM_APPLIES)} ringBytes ` +
		`${doorFrameStat(DOOR_STAT_UNIFORM_RING_BYTES)} ringGrowths ${growths} frames ${frames}`);
}

function drawScenarios(): void {
	scenario("none", NONE, DISTINCT);
	scenario("one", ONE, DISTINCT);
	scenario("oneRepeated", ONE, REPEATED);
	scenario("two", TWO, DISTINCT);
	scenario("three", THREE, DISTINCT);
	scenario("threeRepeated", THREE, REPEATED);
	scenario("threeOnlyFirst", THREE, ONLY_FIRST);
}

function main(): void {
	draws = envInt("BENCH_UNIFORMS_DRAWS", 1024);
	frames = envInt("BENCH_UNIFORMS_FRAMES", 300);
	if (draws > CELLS_PER_ROW * CELLS_PER_ROW) {
		console.log(`BENCH_UNIFORMS_DRAWS is at most ${CELLS_PER_ROW * CELLS_PER_ROW}`);
		unreachable;
	}
	console.log(`uniforms.${BACKEND}.draws ${draws} frames ${frames}`);
	const computeOnly = env.get("BENCH_UNIFORMS_COMPUTE_ONLY") != "";
	if (!computeOnly) { drawScenarios(); }
	when (!voidDummy) {
		computeScenario("computeOne", false);
		computeScenario("computeRepeated", true);
	}
	console.log(failed ? "uniforms: FAILED" : "uniforms: all cells and lanes read what was applied");
	exit(failed ? 1 : 0);
}
main();
