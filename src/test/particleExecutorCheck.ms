// The block executor on both targets (ledger ~/metascript/.wt/traces/void-particles/
// gpu-executor.md): the CPU target spawns, ages and kills through the blocks, and on Metal and
// D3D12 the GPU target's kernels run the same blocks and hold every particle, found by its seed,
// within a per-step tolerance of the CPU target's, with the dead stack and the alive list
// partitioning the capacity.

import { CpuSimState, loadParticle, stepCpu } from "../particles/cpuExecutor";
import { SimStep, orbitVelocity } from "../particles/simBlocks";
import { SimCurves, simCurves } from "../particles/simTables";
import { ParticleSystemAsset, SimulationSpace } from "../particles/asset";
import { CompiledCurves, compileCurves } from "../particles/compiled";
import {
	CurveKey, GradientKind, constantColor, constantCurve, GradientMode, MinMaxGradient, ParticleColorSpace, WeightedMode, curveOf,
	key, rgbaColor, twoConstants, twoCurves,
} from "../particles/curve";
import { shaderNoiseScale } from "../particles/noise";
import { vec3f, vec4f } from "../shader/std";
import { axisRows } from "../particles/spawnRun";
import { identity } from "../math/math3d";
import { pointSpawns } from "./particleSpawns";

const STEP: float32 = 1.0 / 60.0;

function torch(spawnCount: uint32, influence: float32, time: float64, curves: SimCurves): SimStep {
	return {
		gravity: vec3f(0.0, -9.81, 0.0),
		dt: STEP,
		turbulence: vec4f(1.0, shaderNoiseScale(9.0), influence, 0.0),
		turbulenceTime: time,
		turbulenceSpeed: vec4f(0.3, 0.1, 0.2, 0.2),
		spawns: pointSpawns(vec3f(0.5, 1.0, -2.0), spawnCount, STEP, STEP / ((spawnCount + 1) as float32)),
		systemSeed: 0xC0FFEE,
		start: curves.start,
		startSize: curves.startSize,
		looks: curves.looks,
		motion: curves.motion,
		speedLooks: curves.speedLooks,
		origin: vec3f(0.0, 0.0, 0.0),
		across: axisRows(identity()),
	};
}

function curvesOf(a: ParticleSystemAsset): CompiledCurves {
	const c = compileCurves(a);
	if (!c.ok) { throw new Error(`particleExecutorCheck: curves ${c.error}`); }
	return c.value;
}

function simCurvesOf(a: ParticleSystemAsset, c: CompiledCurves): SimCurves {
	const l = simCurves(a, c);
	if (!l.ok) { throw new Error(`particleExecutorCheck: ${l.error}`); }
	return l.value;
}

function started(): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.main.startLifetime = twoConstants(0.4, 1.2);
	a.main.startSpeed = constantCurve(1.5);
	return a;
}

// Looks off: the start size and colour stay.
const plain: ParticleSystemAsset = started();
const plainCurves: CompiledCurves = curvesOf(plain);
const plainRows: SimCurves = simCurvesOf(plain, plainCurves);

// Size and colour over lifetime through every kind of segment and gradient the table carries: two
// curves per axis with a step and a weighted key, two gradients blended in linear and Oklab.
function looked(): ParticleSystemAsset {
	let a = started();
	a.main.startSize3D = true;
	a.main.startSizeX = constantCurve(0.5);
	a.main.startSizeY = twoConstants(-0.2, 0.75);
	a.main.startSizeZ = constantCurve(1.25);
	a.main.startColor = constantColor(rgbaColor(0.9, 0.8, 0.7, 0.6));
	const weighted: CurveKey = {
		...key(0.6, 0.4), inSlope: -1.5, outSlope: -1.5, weightedMode: WeightedMode.Both, inWeight: 0.7, outWeight: 0.2,
	};
	const stepped: CurveKey = { ...key(0.3, 1.2), outSlope: Number.POSITIVE_INFINITY as float32 };
	a.sizeOverLifetime.enabled = true;
	a.sizeOverLifetime.separateAxes = true;
	a.sizeOverLifetime.x = twoCurves(1.5, { keys: [key(0.0, 0.2), stepped, key(0.8, 0.5)] }, { keys: [key(0.0, 1.0), weighted, key(1.0, 0.1)] });
	a.sizeOverLifetime.y = curveOf(2.0, { keys: [key(0.1, 0.0), weighted, key(0.9, 1.0)] });
	a.sizeOverLifetime.z = curveOf(1.0, { keys: [key(0.5, 0.25)] });
	let color: MinMaxGradient = a.colorOverLifetime.color;
	color.mode = GradientKind.TwoGradients;
	color.maxGradient = {
		colorKeys: [{ color: rgbaColor(1.0, 0.8, 0.1, 1.0), time: 0.0 }, { color: rgbaColor(0.6, 0.1, 0.0, 1.0), time: 0.7 }],
		alphaKeys: [{ alpha: 1.0, time: 0.2 }, { alpha: 0.0, time: 1.0 }],
		mode: GradientMode.Blend, colorSpace: ParticleColorSpace.Linear,
	};
	color.minGradient = {
		colorKeys: [{ color: rgbaColor(0.1, 0.2, 0.9, 1.0), time: 0.1 }, { color: rgbaColor(0.9, 0.9, 0.2, 1.0), time: 0.5 }, { color: rgbaColor(0.0, 0.5, 0.3, 1.0), time: 0.9 }],
		alphaKeys: [{ alpha: 0.5, time: 0.0 }, { alpha: 1.0, time: 0.6 }],
		mode: GradientMode.PerceptualBlend, colorSpace: ParticleColorSpace.Gamma,
	};
	a.colorOverLifetime.enabled = true;
	a.colorOverLifetime.color = color;
	a.forceOverLifetime.enabled = true;
	a.forceOverLifetime.space = SimulationSpace.World;
	a.forceOverLifetime.x = twoCurves(2.0, { keys: [key(0.0, -1.0), key(1.0, 1.0)] }, { keys: [key(0.0, 0.5), weighted] });
	a.forceOverLifetime.y = curveOf(2.4, { keys: [key(0.0, 1.0), stepped, key(1.0, 0.25)] });
	a.forceOverLifetime.z = constantCurve(-0.7);
	a.turbulence.enabled = true;
	a.turbulence.influence = twoCurves(0.9, { keys: [key(0.0, 0.0), key(1.0, 1.0)] }, { keys: [key(0.0, 0.2), stepped, weighted, key(1.0, 1.3)] });
	return a;
}

test "the CPU target spawns into free slots, drops what does not fit and frees the dead" {
	let sim = CpuSimState.create(64);
	stepCpu(sim, torch(40, 0.0, 0.0, plainRows), plain, plainCurves);
	assert sim.count == 40;
	stepCpu(sim, torch(40, 0.0, 0.0, plainRows), plain, plainCurves);
	assert sim.count == 64 && sim.spawned == 80;
	for (let n = 0; n < 90; n++) { stepCpu(sim, torch(0, 0.0, 0.0, plainRows), plain, plainCurves); }
	assert sim.count == 0;
}

test "an orbit's velocity keeps its precision over the short step of a newborn" {
	const from = vec3f(0.7, -0.4, 1.3);
	for (const dt of [1e-2, 1e-4, 1e-6]) {
		const v = orbitVelocity(from, vec3f(0.0, 0.0, 3.0), 0.0, dt as float32);
		assert Math.abs(v.x - 1.2) < 4.0 * dt + 1e-5 && Math.abs(v.y - 2.1) < 4.0 * dt + 1e-5;
	}
}

test "a newborn moves only for the part of the step after its birth" {
	let sim = CpuSimState.create(8);
	let step = torch(1, 0.0, 0.0, plainRows);
	step.spawns = pointSpawns(vec3f(0.5, 1.0, -2.0), 1, STEP * 0.25, 0.0);
	stepCpu(sim, step, plain, plainCurves);
	const p = loadParticle(sim, 0);
	assert p.age == STEP * 0.25 && p.pending == -1.0;
	assert Math.abs(p.position.y - 1.0) < 1.5 * STEP * 0.25 + 0.001;
}

when (!voidDummy && !voidVulkan && !voidGlCore && (macos || windows)) {
	import {
		GpuSimState, COUNT_DEAD, StepBindings, stepGpu, tableMinMaxCurve, tableMinMaxGradient,
	} from "../particles/gpuExecutor";
	import {
		AGE, COLOR_A, COLOR_B, COLOR_G, COLOR_R, LIFETIME, PENDING, POS_X, POS_Y, POS_Z, SIZE_X, SIZE_Y, SIZE_Z, START_A,
		START_B, START_G, START_R, START_SIZE_X, START_SIZE_Y, START_SIZE_Z, VEL_X, VEL_Y, VEL_Z,
	} from "../particles/columns";
	import { simParams } from "../particles/simBlocks";
	import { spawnTable } from "../particles/spawnRun";
	import { bitcastU32toF32 } from "../shader/std";
	import {
		DOOR_BUFFER_STORAGE, doorDestroyBuffer, doorMakeBufferOf, doorReadBuffer, doorShutdown, doorSubmitFrame,
	} from "../gpu/doorGpu";
	import { PARTICLE_COLUMNS } from "../particles/columns";
	import {
		ParticleSystem, closeGpuTarget, gpuTargetOf, playSystem, stopSystem, updateSystem, writeGpuTargetPoints,
	} from "../particles/system";
	import { EffectInstance, playEffect, updateEffect } from "../particles/effect";
	import { AUTO_GPU_BACKEND } from "../particles/simTarget";
	import { onFallbackAdapter } from "../gpu/feature";
	import { ShapeMultiModeValue, ShapeType, SimTarget } from "../particles/asset";
	import { Mat4, rotationY, scaling, translation, vec3 } from "../math/math3d";
	import { placed } from "../void3d/particleWriter";

	when (macos) {
		import { doorSetup } from "../gpu/doorGpu";
		import { metalSystemDevice } from "./metalDevice.h";
		@compile("./metalDevice.m");
	} else {
		import { doorSetupWith } from "../gpu/doorGpu.ms";
		import { D3D12_DEBUG_LAYER } from "./d3d12DebugLayer";
	}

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

	// The largest difference seen, relative to the vector's length (at least 1), and whether every
	// one stayed within 1e-3.
	let worst: float64 = 0.0;
	let allNear = true;
	let differences: Vec<float64> = [];

	function compareVec(gx: float32, gy: float32, gz: float32, cx: float32, cy: float32, cz: float32): void {
		const dx = (gx - cx) as float64;
		const dy = (gy - cy) as float64;
		const dz = (gz - cz) as float64;
		const length = Math.sqrt((cx * cx + cy * cy + cz * cz) as float64);
		const d = Math.sqrt(dx * dx + dy * dy + dz * dz) / Math.max(1.0, length);
		differences.push(d);
		if (d > worst) { worst = d; }
		if (d > 0.001) { allNear = false; }
	}

	function compare(gpu: float32, cpu: float32): void {
		compareVec(gpu, 0.0, 0.0, cpu, 0.0, 0.0);
	}

	function percentile(q: float64): float64 {
		differences.sort();
		return differences.length == 0 ? 0.0 : differences[Math.floor(q * ((differences.length - 1) as float64)) as int32];
	}

	// Checks the dead stack and the alive list partition the capacity, then holds every live GPU
	// particle to the CPU particle of its seed; returns the live count.
	// The first broken expectation of holdsCpu, empty when none broke.
	let problem = "";

	function need(holds: boolean, what: string): void {
		if (!holds && problem == "") { problem = what; }
	}

	function holdsCpu(gpu: GpuSimState, cpu: CpuSimState): int32 {
		worst = 0.0;
		allNear = true;
		differences = [];
		problem = "";
		const capacity = gpu.capacity;
		const counters = words(gpu.countersBuffer(), 4);
		need(counters.length == 4, `counters.length == 4`);
		const alive = counters[gpu.aliveCounter()] as int32;
		const deadCount = counters[COUNT_DEAD] as int32;
		need(deadCount + alive == capacity, `deadCount + alive == capacity`);
		const list = words(gpu.aliveList(), capacity);
		const dead = words(gpu.deadBuffer(), capacity);
		const seeds = words(gpu.seedsBuffer(), capacity);
		const columns = words(gpu.columnsBuffer(), (cpu.columns.length as int32));
		let seen: Vec<boolean> = [];
		seen.length = capacity;
		for (let k = 0; k < deadCount; k++) {
			const slot = dead[k] as int32;
			need(slot >= 0 && slot < capacity && !seen[slot], `slot >= 0 && slot < capacity && !seen[slot]`);
			seen[slot] = true;
		}
		let bySeed = new Map<uint32, int32>();
		for (let i = 0; i < cpu.count; i++) { bySeed.set(cpu.seeds[i], i); }
		// A particle within a rounding of its death may die on one target and not the other: FMA
		// contraction moves its age by an ulp.
		let matched: int32 = 0;
		let onGpu = new Set<uint32>();
		for (let k = 0; k < alive; k++) {
			const slot = list[k] as int32;
			need(slot >= 0 && slot < capacity && !seen[slot], `slot >= 0 && slot < capacity && !seen[slot]`);
			seen[slot] = true;
			const at = (c: int32): float32 => bitcastU32toF32(columns[c * gpu.stride + slot]);
			onGpu.add(seeds[slot]);
			const i = bySeed.get(seeds[slot]);
			if (i == null) {
				need(at(LIFETIME) - at(AGE) < 0.0001, `at(LIFETIME) - at(AGE) < 0.0001`);
				continue;
			}
			matched++;
			const want = loadParticle(cpu, i);
			compare(at(AGE), want.age);
			compareVec(at(POS_X), at(POS_Y), at(POS_Z), want.position.x, want.position.y, want.position.z);
			compareVec(at(VEL_X), at(VEL_Y), at(VEL_Z), want.velocity.x, want.velocity.y, want.velocity.z);
			const cell = (c: int32): float32 => cpu.columns[c * cpu.stride + i];
			compareVec(at(SIZE_X), at(SIZE_Y), at(SIZE_Z), cell(SIZE_X), cell(SIZE_Y), cell(SIZE_Z));
			compareVec(at(COLOR_R), at(COLOR_G), at(COLOR_B), cell(COLOR_R), cell(COLOR_G), cell(COLOR_B));
			compare(at(COLOR_A), cell(COLOR_A));
		}
		for (let i = 0; i < cpu.count; i++) {
			const p = loadParticle(cpu, i);
			if (p.lifetime - p.age >= 0.0001) { need(onGpu.has(cpu.seeds[i]), `onGpu.has(cpu.seeds[i])`); }
		}
		need(matched > 1000 && cpu.count - matched <= cpu.count / 1000 + 1, `matched > 1000 && cpu.count - matched <= cpu.count / 1000 + 1`);
		return alive;
	}

	// The CPU target holding the GPU target's live particles, packed in alive-list order.
	function cpuOf(gpu: GpuSimState): CpuSimState {
		let cpu = CpuSimState.create(gpu.capacity);
		const counters = words(gpu.countersBuffer(), 4);
		const alive = counters[gpu.aliveCounter()] as int32;
		const list = words(gpu.aliveList(), gpu.capacity);
		const seeds = words(gpu.seedsBuffer(), gpu.capacity);
		const columns = words(gpu.columnsBuffer(), (cpu.columns.length as int32));
		for (let k = 0; k < alive; k++) {
			const slot = list[k] as int32;
			cpu.seeds[k] = seeds[slot];
			for (const c of [POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z, AGE, LIFETIME, PENDING, SIZE_X, SIZE_Y, SIZE_Z, COLOR_R, COLOR_G, COLOR_B, COLOR_A,
				START_SIZE_X, START_SIZE_Y, START_SIZE_Z, START_R, START_G, START_B, START_A]) {
				cpu.columns[c * cpu.stride + k] = bitcastU32toF32(columns[c * gpu.stride + slot]);
			}
		}
		cpu.count = alive;
		cpu.spawned = gpu.spawned;
		return cpu;
	}

	test "without turbulence the GPU target follows the CPU target's every particle for 90 steps" {
		openDoor();
		let gpu = GpuSimState.create(4096);
		let cpu = CpuSimState.create(4096);
		for (let n = 0; n < 90; n++) {
			const step = torch(n < 60 ? 70 : 0, 0.0, ((n as float32) * STEP) as float64, plainRows);
			stepGpu(gpu, step, plainRows);
			stepCpu(cpu, step, plain, plainCurves);
		}
		doorSubmitFrame();
		const alive = holdsCpu(gpu, cpu);
		if (problem != "") { console.log(`particleExecutorCheck: broke ${problem}`); }
		assert problem == "";
		console.log(`particleExecutorCheck 90 steps: ${alive} alive, worst |gpu - cpu| ${worst}`);
		assert allNear;
		gpu.destroy();
		doorShutdown();
	}

	// An emitter with a delay, bursts, a rate and a distance rate, its shape turned and scaled, whose
	// start values run over the cycle and between two curves or gradients.
	function emitting(shapeType: ShapeType, simTarget: SimTarget): ParticleSystemAsset {
		let a = ParticleSystemAsset.defaults();
		a.simTarget = simTarget;
		a.main.maxParticles = 4096;
		a.main.duration = 0.4;
		a.main.startDelay = constantCurve(0.03);
		a.main.startSpeed = twoCurves(2.0, { keys: [key(0.0, 0.5), key(1.0, 0.9)] }, { keys: [key(0.0, 1.0), key(1.0, 1.4)] });
		a.main.startLifetime = twoCurves(1.1, { keys: [key(0.0, 0.5), key(1.0, 0.7)] }, { keys: [key(0.2, 0.8), key(0.8, 1.0)] });
		a.main.startSize3D = true;
		a.main.startSizeX = curveOf(0.5, { keys: [key(0.0, 0.2), key(0.6, 1.0), key(1.0, 0.4)] });
		a.main.startSizeY = twoConstants(0.3, 0.9);
		a.main.startSizeZ = twoConstants(-0.4, 0.6);
		a.main.startColor = looked().colorOverLifetime.color;
		a.sizeOverLifetime.enabled = true;
		a.sizeOverLifetime.x = curveOf(1.0, { keys: [key(0.0, 0.3), key(1.0, 1.0)] });
		a.colorOverLifetime.enabled = true;
		a.colorOverLifetime.color = a.main.startColor;
		a.main.gravityModifier = constantCurve(1.0);
		a.main.simulationSpace = SimulationSpace.World;
		a.emission.rateOverTime = constantCurve(1500.0);
		a.emission.rateOverDistance = constantCurve(40.0);
		a.emission.bursts = [
			{ time: 0.0, count: constantCurve(90.0), cycleCount: 1, repeatInterval: 0.01, probability: 1.0 },
			{ time: 0.1, count: constantCurve(30.0), cycleCount: 4, repeatInterval: 0.02, probability: 0.8 },
		];
		a.shape = {
			...a.shape, enabled: true, shapeType, radius: 0.7, radiusThickness: 0.4, angle: 25.0, length: 1.5, arc: 270.0,
			donutRadius: 0.2, arcMode: ShapeMultiModeValue.PingPong, arcSpeed: constantCurve(1.3),
			position: vec3(0.1, 0.2, -0.3), rotation: vec3(20.0, 35.0, -10.0), scale: vec3(1.0, 1.5, 0.8),
			randomDirectionAmount: 0.2, sphericalDirectionAmount: 0.3, randomPositionAmount: 0.05,
		};
		return a;
	}

	// What broke, or "" when every particle held.
	function bothTargets(what: string, make: (target: SimTarget) => ParticleSystemAsset, scale: Mat4): string {
		openDoor();
		const onCpu = ParticleSystem.create(make(SimTarget.Cpu), 77);
		const onGpu = ParticleSystem.create(make(SimTarget.Gpu), 77);
		if (!onCpu.ok || !onGpu.ok) { throw new Error(`particleExecutorCheck: ${what} refused`); }
		let cpu = onCpu.value;
		let gpu = onGpu.value;
		playSystem(cpu, scale);
		playSystem(gpu, scale);
		for (let n = 1; n <= 40; n++) {
			const t = (n as float32) * STEP;
			const world = scale * rotationY(t) * translation(t * 3.0, t, 0.0);
			const a = updateSystem(cpu, STEP, world);
			const b = updateSystem(gpu, STEP, world);
			if (!a.ok || !b.ok) { throw new Error("particleExecutorCheck: update refused"); }
		}
		const sim = gpuTargetOf(gpu);
		let blank: Vec<float32> = [];
		blank.length = sim.capacity * 8;
		const drawn = doorMakeBufferOf(DOOR_BUFFER_STORAGE, blank[0..blank.length]);
		writeGpuTargetPoints(gpu, drawn);
		doorSubmitFrame();
		const instances = words(drawn, sim.capacity * 8);
		const alive = words(sim.countersBuffer(), 4)[sim.aliveCounter()] as int32;
		const list = words(sim.aliveList(), sim.capacity);
		const seeds = words(sim.seedsBuffer(), sim.capacity);
		const columns = words(sim.columnsBuffer(), PARTICLE_COLUMNS * sim.stride);
		let bySeed = new Map<uint32, int32>();
		for (let i = 0; i < cpu.count; i++) { bySeed.set(cpu.seeds[i], i); }
		worst = 0.0;
		allNear = true;
		let matched = 0;
		for (let k = 0; k < alive; k++) {
			const slot = list[k] as int32;
			const i = bySeed.get(seeds[slot]);
			if (i == null) { continue; }
			matched++;
			const at = (c: int32): float32 => bitcastU32toF32(columns[c * sim.stride + slot]);
			const want = (c: int32): float32 => cpu.data[c * cpu.stride + i];
			compare(at(AGE), want(AGE));
			compare(at(LIFETIME), want(LIFETIME));
			compareVec(at(POS_X), at(POS_Y), at(POS_Z), want(POS_X), want(POS_Y), want(POS_Z));
			compareVec(at(VEL_X), at(VEL_Y), at(VEL_Z), want(VEL_X), want(VEL_Y), want(VEL_Z));
			compareVec(at(SIZE_X), at(SIZE_Y), at(SIZE_Z), want(SIZE_X), want(SIZE_Y), want(SIZE_Z));
			compareVec(at(COLOR_R), at(COLOR_G), at(COLOR_B), want(COLOR_R), want(COLOR_G), want(COLOR_B));
			compare(at(COLOR_A), want(COLOR_A));
			const shown = (c: int32): float32 => bitcastU32toF32(instances[slot * 8 + c]);
			const p = placed(cpu, i);
			compareVec(shown(0), shown(1), shown(2), p.x, p.y, p.z);
			compare(shown(3), want(SIZE_X));
		}
		console.log(`particleExecutorCheck ${what}: T0 ${cpu.count} GPU ${alive} matched ${matched}, worst ${worst}`);
		const held = cpu.spawned != gpu.spawned ? "the spawn counts" :
			cpu.count <= 600 || matched < cpu.count - 1 || alive > matched + 1 ? "the live particles" :
			allNear ? "" : "the tolerance";
		doorDestroyBuffer(drawn);
		closeGpuTarget(gpu);
		doorShutdown();
		if (held != "") { console.log(`particleExecutorCheck: ${what} broke ${held}`); }
		return held;
	}

	test "one asset spawns and moves the same particles on both targets, whatever its shape" {
		for (const shapeType of [
			ShapeType.Sphere, ShapeType.Hemisphere, ShapeType.Cone, ShapeType.ConeVolume, ShapeType.Box, ShapeType.BoxShell,
			ShapeType.BoxEdge, ShapeType.Circle, ShapeType.SingleSidedEdge, ShapeType.Donut, ShapeType.Rectangle, ShapeType.GodotSphere,
		]) {
			assert bothTargets(`shape ${shapeType}`, (target: SimTarget) => emitting(shapeType, target), identity()) == "";
		}
	}

	test "a system and its force run in either space on both targets, under a scaled emitter" {
		for (const space of [SimulationSpace.Local, SimulationSpace.World]) {
			for (const forceSpace of [SimulationSpace.Local, SimulationSpace.World]) {
				const held = bothTargets(`simulated in ${space}, force in ${forceSpace}`, (target: SimTarget) => {
					let a = emitting(ShapeType.Cone, target);
					a.main.simulationSpace = space;
					a.forceOverLifetime = { ...looked().forceOverLifetime, space: forceSpace };
					return a;
				}, scaling(1.5, 0.75, 2.0));
				assert held == "";
			}
		}
	}

	// Velocity, drag and limit over lifetime, and size and colour by speed, over curves and draws.
	function driven(target: SimTarget, space: SimulationSpace, moduleSpace: SimulationSpace, perAxis: boolean): ParticleSystemAsset {
		let a = emitting(ShapeType.Cone, target);
		a.main.simulationSpace = space;
		a.velocityOverLifetime.enabled = true;
		a.velocityOverLifetime.space = moduleSpace;
		a.velocityOverLifetime.x = twoConstants(-1.0, 2.0);
		a.velocityOverLifetime.y = curveOf(1.5, { keys: [key(0.0, 0.0), key(1.0, 1.0)] });
		a.velocityOverLifetime.orbitalX = constantCurve(0.7);
		a.velocityOverLifetime.orbitalZ = twoConstants(1.0, 4.0);
		a.velocityOverLifetime.orbitalOffsetY = constantCurve(0.4);
		a.velocityOverLifetime.radial = twoConstants(-3.0, 1.0);
		a.velocityOverLifetime.speedModifier = curveOf(1.0, { keys: [key(0.0, 1.0), key(1.0, 0.5)] });
		a.limitVelocityOverLifetime = {
			...a.limitVelocityOverLifetime, enabled: true, separateAxes: perAxis, space,
			limit: twoConstants(1.0, 3.0), limitX: constantCurve(0.8), limitY: constantCurve(1.2), limitZ: twoConstants(0.5, 2.0),
			dampen: 0.35, drag: twoConstants(0.2, 1.5), multiplyDragByParticleSize: perAxis, multiplyDragByParticleVelocity: !perAxis,
		};
		a.sizeBySpeed.enabled = true;
		a.sizeBySpeed.separateAxes = perAxis;
		a.sizeBySpeed.range = { min: 0.5, max: 4.0 };
		a.sizeBySpeed.x = curveOf(1.0, { keys: [key(0.0, 0.4), key(1.0, 1.6)] });
		a.sizeBySpeed.y = twoConstants(0.5, 1.5);
		a.colorBySpeed.enabled = true;
		a.colorBySpeed.range = { min: 0.0, max: 5.0 };
		a.colorBySpeed.color = looked().colorOverLifetime.color;
		return a;
	}

	test "velocity, drag and limit over lifetime, and looks by speed, match on both targets in either space" {
		for (const space of [SimulationSpace.Local, SimulationSpace.World]) {
			for (const moduleSpace of [SimulationSpace.Local, SimulationSpace.World]) {
				const perAxis = space != moduleSpace;
				assert bothTargets(
					`driven in ${space}, velocity in ${moduleSpace}, ${perAxis ? "axis" : "speed"} limits`,
					(target: SimTarget) => driven(target, space, moduleSpace, perAxis), identity(),
				) == "";
			}
		}
	}

	test "a GPU system that does not loop finishes, and a clearing stop empties it" {
		openDoor();
		let asset = emitting(ShapeType.Sphere, SimTarget.Gpu);
		asset.main.loop = false;
		const made = ParticleSystem.create(asset, 3);
		if (!made.ok) { throw new Error("particleExecutorCheck: refused"); }
		let sys = made.value;
		const aliveNow = (): int32 => {
			const sim = gpuTargetOf(sys);
			return words(sim.countersBuffer(), 4)[sim.aliveCounter()] as int32;
		};
		playSystem(sys, identity());
		for (let n = 0; n < 20; n++) { assert updateSystem(sys, STEP, identity()).ok; }
		doorSubmitFrame();
		assert aliveNow() > 100 && !sys.finished;
		stopSystem(sys, true);
		assert aliveNow() == 0;
		playSystem(sys, identity());
		for (let n = 0; n < 60; n++) { assert updateSystem(sys, STEP, identity()).ok; }
		assert !sys.finished;
		for (let n = 0; n < 45; n++) { assert updateSystem(sys, STEP, identity()).ok; }
		doorSubmitFrame();
		assert sys.finished && !sys.playing && aliveNow() == 0;
		closeGpuTarget(sys);
		doorShutdown();
	}

	test "Auto takes the GPU on a graphics card and the CPU where the device is a CPU implementation" {
		openDoor();
		const made = ParticleSystem.create(emitting(ShapeType.Sphere, SimTarget.Auto), 9);
		if (!made.ok) { throw new Error("particleExecutorCheck: refused"); }
		const picked = AUTO_GPU_BACKEND && !onFallbackAdapter() ? SimTarget.Gpu : SimTarget.Cpu;
		console.log(`particleExecutorCheck Auto: fallback adapter ${onFallbackAdapter()}, picked ${made.value.simTarget}`);
		assert made.value.simTarget == picked;
		doorShutdown();
	}

	test "an effect steps its systems on the CPU in a build that has the GPU target" {
		openDoor();
		const asset = emitting(ShapeType.Sphere, SimTarget.Auto);
		const made = EffectInstance.create({ systems: [asset, asset] }, 5);
		if (!made.ok) { throw new Error(`particleExecutorCheck: effect ${made.error.kind}`); }
		let fx = made.value;
		playEffect(fx, identity());
		for (let n = 0; n < 20; n++) { assert updateEffect(fx, STEP, identity()).ok; }
		for (const sys of fx.systems) { assert sys.simTarget == SimTarget.Cpu && sys.count > 300; }
		doorShutdown();
	}

	test "the GPU table evaluates T0's curves and gradients to the same bits" {
		let a = looked();
		a.main.startLifetime = twoCurves(1.1, a.sizeOverLifetime.x.minCurve, a.sizeOverLifetime.x.maxCurve);
		a.main.startSpeed = a.turbulence.influence;
		a.main.startColor = a.colorOverLifetime.color;
		const curves = curvesOf(a);
		const looks = simCurvesOf(a, curves);
		const step = torch(0, 0.0, 0.0, looks);
		const starts: StepBindings = {
			params: simParams(step, 16, 16, 0, 0, 1), table: spawnTable(step.spawns, 0, 0.0), tables: looks.startTables,
			columns: [], seeds: [], dead: [], counters: [], readList: [], writeList: [],
		};
		const b: StepBindings = {
			params: starts.params, table: starts.table, tables: looks.tables,
			columns: [], seeds: [], dead: [], counters: [], readList: [], writeList: [],
		};
		let differ = 0;
		for (let i = -4; i <= 68; i++) {
			const t = (i as float32) / 64.0;
			const draws: float32[3] = [0.0, 0.37, 1.0];
			for (const r of draws) {
				if (tableMinMaxCurve(b, looks.looks.x as int32, t, r) != curves.sizeX.evaluate(t, r)) { differ++; }
				if (tableMinMaxCurve(b, looks.looks.y as int32, t, r) != curves.sizeY.evaluate(t, r)) { differ++; }
				if (tableMinMaxCurve(b, looks.looks.z as int32, t, r) != curves.sizeZ.evaluate(t, r)) { differ++; }
				const c = a.colorOverLifetime.color.evaluate(t, r);
				for (const g of [
					tableMinMaxGradient(b, looks.looks.w as int32, t, r), tableMinMaxGradient(starts, looks.start.z as int32, t, r),
				]) {
					if (g.x != c.r || g.y != c.g || g.z != c.b || g.w != c.a) { differ++; }
				}
				if (tableMinMaxCurve(starts, looks.start.x as int32, t, r) != curves.startLifetime.evaluate(t, r)) { differ++; }
				if (tableMinMaxCurve(starts, looks.start.y as int32, t, r) != curves.startSpeed.evaluate(t, r)) { differ++; }
				if (tableMinMaxCurve(starts, looks.startSize.x as int32, t, r) != curves.startSizeX.evaluate(t, r)) { differ++; }
				if (tableMinMaxCurve(starts, looks.startSize.y as int32, t, r) != curves.startSizeY.evaluate(t, r)) { differ++; }
				if (tableMinMaxCurve(starts, looks.startSize.z as int32, t, r) != curves.startSizeZ.evaluate(t, r)) { differ++; }
				if (tableMinMaxCurve(b, looks.motion.x as int32, t, r) != curves.turbulenceInfluence.evaluate(t, r)) { differ++; }
				const force = looks.tables.rows[looks.motion.y as int32];
				if (tableMinMaxCurve(b, force.x as int32, t, r) != curves.forceX.evaluate(t, r)) { differ++; }
				if (tableMinMaxCurve(b, force.y as int32, t, r) != curves.forceY.evaluate(t, r)) { differ++; }
				if (tableMinMaxCurve(b, force.z as int32, t, r) != curves.forceZ.evaluate(t, r)) { differ++; }
			}
		}
		if (differ != 0) { console.log(`particleExecutorCheck: ${differ} table values differ from T0's`); }
		assert differ == 0;
	}

	test "size, colour and force over lifetime on the GPU follow the CPU target's every particle for 90 steps" {
		openDoor();
		const a = looked();
		const curves = curvesOf(a);
		const looks = simCurvesOf(a, curves);
		let gpu = GpuSimState.create(4096);
		let cpu = CpuSimState.create(4096);
		for (let n = 0; n < 90; n++) {
			let step = torch(n < 60 ? 70 : 0, 0.0, ((n as float32) * STEP) as float64, looks);
			step.motion = vec4f(-1.0, looks.motion.y, looks.motion.z, looks.motion.w);
			stepGpu(gpu, step, looks);
			stepCpu(cpu, step, a, curves);
		}
		doorSubmitFrame();
		const alive = holdsCpu(gpu, cpu);
		if (problem != "") { console.log(`particleExecutorCheck: broke ${problem}`); }
		assert problem == "";
		console.log(`particleExecutorCheck looks 90 steps: ${alive} alive, relative |gpu - cpu| p99 ${percentile(0.99)} worst ${worst}`);
		assert allNear;
		gpu.destroy();
		doorShutdown();
	}

	// Turbulence steers by a chaotic field, so two targets an ulp apart part ways over many steps;
	// the contract is one step from the same state (Niagara holds determinism per target only).
	// What broke, or "" when every particle held.
	function turbulentStep(a: ParticleSystemAsset, curves: CompiledCurves, sc: SimCurves, what: string): string {
		openDoor();
		let gpu = GpuSimState.create(4096);
		const at = (n: float32): SimStep => torch(70, 0.6, (n * STEP) as float64, sc);
		for (let n = 0; n < 60; n++) { stepGpu(gpu, at(n as float32), sc); }
		doorSubmitFrame();
		let cpu = cpuOf(gpu);
		const step = at(60.0);
		stepGpu(gpu, step, sc);
		stepCpu(cpu, step, a, curves);
		doorSubmitFrame();
		const alive = holdsCpu(gpu, cpu);
		console.log(`particleExecutorCheck one turbulent step${what}: ${alive} alive, relative |gpu - cpu| p50 ${percentile(0.5)} p99 ${percentile(0.99)} worst ${worst}`);
		// The curl is Godot's central difference of noise values 0.002 apart in float32, so a value's
		// last bits move the direction by up to ~3e-3 (measured on Metal, p99 6.4e-4, worst 2.8e-3).
		const held = problem != "" ? problem : percentile(0.99) < 0.001 && worst < 0.01 ? "" : "the curl's precision";
		gpu.destroy();
		doorShutdown();
		if (held != "") { console.log(`particleExecutorCheck: broke ${held}`); }
		return held;
	}

	test "with turbulence one GPU step from the CPU target's state stays within the curl's float32 precision" {
		assert turbulentStep(plain, plainCurves, plainRows, "") == "";
	}

	test "turbulence's influence over a curve steers each particle on the GPU as on the CPU" {
		const a = looked();
		const curves = curvesOf(a);
		assert turbulentStep(a, curves, simCurvesOf(a, curves), " with an influence curve") == "";
	}
}
