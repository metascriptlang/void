// The block executor on both targets (ledger ~/metascript/.wt/traces/void-particles/
// gpu-executor.md): the CPU target spawns, ages and kills through the blocks, and on Metal and
// D3D12 the GPU target's kernels run the same blocks and hold every particle, found by its seed,
// within a per-step tolerance of the CPU target's, with the dead stack and the alive list
// partitioning the capacity.

import { CpuSimState, loadParticle, stepCpu } from "../particles/cpuExecutor";
import { SimStep, orbitVelocity } from "../particles/simBlocks";
import { SimCurves } from "../particles/simTables";
import { ParticleSystemAsset, SimulationSpace } from "../particles/asset";
import { CompiledCurves } from "../particles/compiled";
import { constantCurve, curveOf, key, twoConstants, twoCurves } from "../particles/curve";
import { shaderNoiseScale } from "../particles/noise";
import { length, vec3f, vec4f } from "../shader/std";
import { axisRows } from "../particles/spawnRun";
import { identity } from "../math/math3d";
import { STEP, curvesOf, looked, simCurvesOf, started } from "./particlePairs";
import { pointSpawns } from "./particleSpawns";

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
		looks: curves.looks,
		motion: curves.motion,
		speedLooks: curves.speedLooks,
		modules: curves.modules,
		noiseOffset: 0.0,
		noiseScroll: 0.0,
		origin: vec3f(0.0, 0.0, 0.0),
		across: axisRows(identity()),
		back: axisRows(identity()),
	};
}

// Looks off: the start size and colour stay.
const plain: ParticleSystemAsset = started();
const plainCurves: CompiledCurves = curvesOf(plain);
const plainRows: SimCurves = simCurvesOf(plain, plainCurves);

test "the CPU target spawns into free slots, drops what does not fit and frees the dead" {
	let sim = CpuSimState.create(64);
	stepCpu(sim, torch(40, 0.0, 0.0, plainRows), plain, plainCurves);
	assert sim.count == 40;
	stepCpu(sim, torch(40, 0.0, 0.0, plainRows), plain, plainCurves);
	assert sim.count == 64 && sim.spawned == 80;
	for (let n = 0; n < 90; n++) { stepCpu(sim, torch(0, 0.0, 0.0, plainRows), plain, plainCurves); }
	assert sim.count == 0;
}

test "a birth on the step's edge orbits as fast with none of the step left as with an ulp of it" {
	const from = vec3f(0.6, -0.3, 0.2);
	for (const radial of [-1.0, 0.0, 2.0] as float32[3]) {
		const none = orbitVelocity(from, vec3f(0.7, 0.0, 2.5), radial, 0.0);
		const ulp = orbitVelocity(from, vec3f(0.7, 0.0, 2.5), radial, 0.000000001);
		const step = orbitVelocity(from, vec3f(0.7, 0.0, 2.5), radial, 0.0001);
		assert length(none - ulp) == 0.0 && length(none) > 0.5;
		assert length(none - step) < 0.001;
	}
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

when (!voidDummy && (voidVulkan || windows || (macos && !voidGlCore))) {
	import { COUNTERS, COUNT_ALIVE, COUNT_DEAD, COUNT_REACH, GpuSimState, stepGpu } from "../particles/gpuExecutor";
	import { StepBindings } from "../particles/stepBindings";
	import { tableMinMaxCurve, tableMinMaxGradient } from "../particles/moduleValues";
	import {
		AGE, COLOR_A, COLOR_B, COLOR_G, COLOR_R, LIFETIME, PENDING, POS_X, POS_Y, POS_Z, SIZE_X, SIZE_Y, SIZE_Z, START_A,
		START_B, START_G, START_R, START_SIZE_X, START_SIZE_Y, START_SIZE_Z, VEL_X, VEL_Y, VEL_Z,
	} from "../particles/columns";
	import { simParams } from "../particles/simBlocks";
	import {
		ASK_CONSTANTS, ASK_HEADER, SimTables, V_FORCE, V_INFLUENCE, V_LIFETIME, V_SIZE, V_START_SIZE, V_START_SPEED,
	} from "../particles/simTables";
	import { spawnTable } from "../particles/spawnRun";
	import { colliderTable, fieldTable, sdfRows, vectorFieldRows } from "../particles/collision";
	import { noDepth } from "../particles/collisionBlock";
	import { bitcastU32toF32 } from "../shader/std";
	import { doorSubmitFrame } from "../gpu/doorGpu";
	import {
		ParticleSystem, closeGpuTarget, gpuTargetOf, playSystem, stopSystem, updateSystem, writeGpuTargetPoints,
	} from "../particles/system";
	import { AUTO_GPU_BACKEND } from "../particles/simTarget";
	import { onFallbackAdapter } from "../gpu/feature";
	import {
		NoiseQuality, RenderAlignment, RenderMode, ShapeType, SimTarget, TextureSheetAnimationType, TextureSheetRowMode,
		TextureSheetTimeMode, noVolume,
	} from "../particles/asset";
	import { scaling, vec3 } from "../math/math3d";
	import {
		EXACT, allWithin, bothTargets, closeDoor, compare, compareVec, differs, dropped, emitting, nothingAround, openDoor,
		percentile, played, resetDiffs, words, worstDiff, writable,
	} from "./particlePairs";

	// Checks the dead stack and the alive list partition the capacity, that the living lie in the slots the
	// update walks and those end before the capacity, then holds every live GPU
	// particle to the CPU particle of its seed; returns the live count.
	// The first broken expectation of holdsCpu, empty when none broke.
	let problem = "";

	function need(holds: boolean, what: string): void {
		if (!holds && problem == "") { problem = what; }
	}

	function holdsCpu(gpu: GpuSimState, cpu: CpuSimState): int32 {
		resetDiffs();
		problem = "";
		const capacity = gpu.capacity;
		const counters = words(gpu.countersBuffer(), COUNTERS);
		need(counters.length == COUNTERS, `counters.length == COUNTERS`);
		const alive = counters[COUNT_ALIVE] as int32;
		const deadCount = counters[COUNT_DEAD] as int32;
		need(deadCount + alive == capacity, `deadCount + alive == capacity`);
		const reach = counters[COUNT_REACH] as int32;
		need(reach >= alive && reach < capacity, `reach >= alive && reach < capacity`);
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
			need(slot >= 0 && slot < reach && !seen[slot], `slot >= 0 && slot < reach && !seen[slot]`);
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
		const counters = words(gpu.countersBuffer(), COUNTERS);
		const alive = counters[COUNT_ALIVE] as int32;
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
		console.log(`particleExecutorCheck 90 steps: ${alive} alive, worst |gpu - cpu| ${worstDiff()}`);
		assert allWithin();
		gpu.destroy();
	}

	test "one asset spawns and moves the same particles on both targets, whatever its shape" {
		openDoor();
		for (const shapeType of [
			ShapeType.Sphere, ShapeType.Hemisphere, ShapeType.Cone, ShapeType.ConeVolume, ShapeType.Box, ShapeType.BoxShell,
			ShapeType.BoxEdge, ShapeType.Circle, ShapeType.SingleSidedEdge, ShapeType.Donut, ShapeType.Rectangle, ShapeType.GodotSphere,
		]) {
			assert bothTargets(`shape ${shapeType}`, (target: SimTarget) => emitting(shapeType, target), identity()) == "";
		}
	}

	test "a system and its force run in either space on both targets, under a scaled emitter" {
		openDoor();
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
		openDoor();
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

	test "a particle born on the step's edge is turned by turbulence and orbit on both targets alike" {
		openDoor();
		const make = (target: SimTarget): ParticleSystemAsset => {
			let a = emitting(ShapeType.Cone, target);
			a.main.startDelay = constantCurve(0.0);
			a.main.duration = 1.0;
			a.emission.rateOverTime = constantCurve(6400.0);
			a.emission.rateOverDistance = constantCurve(0.0);
			a.emission.bursts = [];
			a.velocityOverLifetime.enabled = true;
			a.velocityOverLifetime.orbitalZ = constantCurve(2.0);
			a.turbulence.enabled = true;
			a.turbulence.influence = constantCurve(0.5);
			return a;
		};
		// The rate and the step are exact in binary, so every step ends on a birth.
		let pair = played("born on the edge", make, identity(), nothingAround(), 12, 1.0 / 64.0);
		let onEdge = 0;
		for (let i = 0; i < pair.cpu.count; i++) { if (pair.cpu.data[AGE * pair.cpu.stride + i] == 0.0) { onEdge++; } }
		assert onEdge == 1;
		assert differs("born on the edge", pair.cpu, pair.gpu, { ...EXACT, near: 0.01 }) == "";
		closeGpuTarget(pair.gpu);
	}

	// Noise, rotation and the texture sheet, each run through another quality, sheet mode and render mode.
	function pictured(target: SimTarget, quality: NoiseQuality): ParticleSystemAsset {
		const high = quality == NoiseQuality.High;
		const low = quality == NoiseQuality.Low;
		let a = emitting(ShapeType.Cone, target);
		a.main.simulationSpace = high ? SimulationSpace.Local : SimulationSpace.World;
		a.main.startRotation3D = !high;
		a.main.startRotationX = twoConstants(-0.5, 0.5);
		a.main.startRotationY = constantCurve(0.3);
		a.main.startRotationZ = twoCurves(1.0, { keys: [key(0.0, -1.0), key(1.0, 0.0)] }, { keys: [key(0.0, 0.5), key(1.0, 1.0)] });
		a.main.flipRotation = 0.4;
		a.noise = {
			...a.noise, enabled: true, quality, separateAxes: high, strengthX: twoConstants(0.4, 1.0), strengthY: constantCurve(0.6),
			strengthZ: curveOf(0.8, { keys: [key(0.0, 1.0), key(1.0, 0.2)] }), frequency: 0.7, scrollSpeed: constantCurve(0.9),
			damping: !low, octaveCount: high ? 3 : 1, remapEnabled: quality == NoiseQuality.Medium,
			remapX: curveOf(1.0, { keys: [key(0.0, -1.0), key(1.0, 1.0)] }), remapY: curveOf(0.5, { keys: [key(0.0, 1.0), key(1.0, -1.0)] }),
			remapZ: constantCurve(0.25), rotationAmount: constantCurve(60.0), sizeAmount: constantCurve(0.5),
		};
		a.rotationOverLifetime = { ...a.rotationOverLifetime, enabled: true, separateAxes: high, x: constantCurve(1.0), z: twoConstants(-2.0, 3.0) };
		a.rotationBySpeed = { ...a.rotationBySpeed, enabled: true, separateAxes: low, y: constantCurve(-1.5), range: { min: 0.5, max: 4.0 } };
		// Three columns, twelve frames: 3 / 3 and 12 / 12 are less than 1 on a Radeon.
		a.textureSheetAnimation = {
			...a.textureSheetAnimation, enabled: true, numTilesX: 3, numTilesY: 4, cycleCount: 2, fps: 11.0,
			animation: high ? TextureSheetAnimationType.WholeSheet : TextureSheetAnimationType.SingleRow,
			rowMode: low ? TextureSheetRowMode.Custom : TextureSheetRowMode.Random, rowIndex: 2,
			timeMode: high ? TextureSheetTimeMode.Lifetime : low ? TextureSheetTimeMode.FPS : TextureSheetTimeMode.Speed,
			startFrame: twoConstants(0.0, 0.6), speedRange: { min: 0.0, max: 5.0 }, flipU: 0.3,
		};
		a.renderer = {
			...a.renderer, renderMode: high ? RenderMode.Billboard : low ? RenderMode.HorizontalBillboard : RenderMode.Stretch,
			alignment: low ? RenderAlignment.Velocity : RenderAlignment.View, pivot: vec3(0.2, -0.4, 0.1),
			flip: vec3(0.2, 0.5, 0.0), lengthScale: 1.7, velocityScale: 0.3, cameraVelocityScale: 0.6,
		};
		return a;
	}

	test "noise, rotation and the texture sheet, and the quads drawn from them, match on both targets" {
		openDoor();
		for (const quality of [NoiseQuality.Low, NoiseQuality.Medium, NoiseQuality.High]) {
			assert bothTargets(`noise quality ${quality}`, (target: SimTarget) => pictured(target, quality), scaling(1.5, 0.75, 2.0)) == "";
		}
	}

	test "a GPU system that does not loop finishes and draws nothing more, and a clearing stop empties it" {
		openDoor();
		let asset = emitting(ShapeType.Sphere, SimTarget.Gpu);
		asset.main.loop = false;
		const made = ParticleSystem.create(asset, 3);
		if (!made.ok) { throw new Error("particleExecutorCheck: refused"); }
		let sys = made.value;
		const aliveNow = (): int32 => {
			const sim = gpuTargetOf(sys);
			return words(sim.countersBuffer(), COUNTERS)[COUNT_ALIVE] as int32;
		};
		const stream = writable(sys.capacity * 8);
		const drawnNow = (): int32 => {
			writeGpuTargetPoints(sys, vec3(0.0, 0.0, 5.0), vec3(0.0, 0.0, -1.0), { instances: stream.instances, record: stream.record });
			doorSubmitFrame();
			return words(stream.record, 5)[1] as int32;
		};
		playSystem(sys, identity());
		for (let n = 0; n < 20; n++) { assert updateSystem(sys, STEP, identity()).ok; }
		doorSubmitFrame();
		assert aliveNow() > 100 && !sys.finished;
		assert drawnNow() == aliveNow();
		stopSystem(sys, true);
		assert aliveNow() == 0;
		playSystem(sys, identity());
		for (let n = 0; n < 60; n++) { assert updateSystem(sys, STEP, identity()).ok; }
		assert !sys.finished;
		for (let n = 0; n < 45; n++) { assert updateSystem(sys, STEP, identity()).ok; }
		doorSubmitFrame();
		assert sys.finished && !sys.playing && aliveNow() == 0;
		assert drawnNow() == 0;
		dropped(stream);
		closeGpuTarget(sys);
	}

	test "Auto takes the GPU on a graphics card and the CPU where the device is a CPU implementation" {
		openDoor();
		const made = ParticleSystem.create(emitting(ShapeType.Sphere, SimTarget.Auto), 9);
		if (!made.ok) { throw new Error("particleExecutorCheck: refused"); }
		const picked = AUTO_GPU_BACKEND && !onFallbackAdapter() ? SimTarget.Gpu : SimTarget.Cpu;
		console.log(`particleExecutorCheck Auto: fallback adapter ${onFallbackAdapter()}, picked ${made.value.simTarget}`);
		assert made.value.simTarget == picked;
		const onCpu: int32 = picked == SimTarget.Gpu ? 0 : made.value.capacity;
		assert (made.value.seeds.length as int32) == onCpu && (made.value.data.length > 0) == (onCpu > 0);
	}

	// Bindings that hold the step's rows and none of its buffers.
	function reading(step: SimStep, tables: SimTables): StepBindings {
		const none = ParticleSystemAsset.defaults();
		const colliders = colliderTable(none, []);
		const fields = fieldTable(none, [], vectorFieldRows(none.vectorField, noVolume()), sdfRows(false, noVolume()));
		if (!colliders.ok || !fields.ok) { throw new Error("particleExecutorCheck: empty tables refused"); }
		return {
			params: simParams(step, 16, 16, 0, 0), table: spawnTable(step.spawns, 0, 0.0), tables,
			columns: [], seeds: [], dead: [], counters: [], alive: [], events: [], births: [], birthSeeds: [],
			childCounters: [], patches: [], colliders: colliders.value, fields: fields.value, view: noDepth(),
			vectorField: noVolume().texture, distanceField: noVolume().texture, sceneDepth: { width: 0, height: 0, texels: [] },
			repeats: { nearest: false }, held: { nearest: false },
		};
	}

	// Value `to` as a kernel gets it: from the row that asks for its curve, else the folded constant.
	function given(b: StepBindings, to: int32, t: float32, r: float32): float32 {
		const asks = b.tables.rows[ASK_HEADER];
		for (let i = asks.x as int32; i < (asks.w as int32); i++) {
			const q = b.tables.rows[i];
			const all = (q.w as int32) % 2 == 1;
			if (to == (q.y as int32) || (all && to > (q.y as int32) && to < (q.y as int32) + 3)) {
				return tableMinMaxCurve(b, q.x as int32, t, r);
			}
		}
		const row = b.tables.rows[ASK_CONSTANTS + to / 4];
		return to % 4 == 0 ? row.x : (to % 4 == 1 ? row.y : (to % 4 == 2 ? row.z : row.w));
	}

	test "the GPU table evaluates T0's curves and gradients to the same bits" {
		let a = looked();
		a.main.startLifetime = twoCurves(1.1, a.sizeOverLifetime.x.minCurve, a.sizeOverLifetime.x.maxCurve);
		a.main.startSpeed = a.turbulence.influence;
		a.main.startColor = a.colorOverLifetime.color;
		const curves = curvesOf(a);
		const looks = simCurvesOf(a, curves);
		const step = torch(0, 0.0, 0.0, looks);
		const starts = reading(step, looks.startTables);
		const b = reading(step, looks.tables);
		let differ = 0;
		for (let i = -4; i <= 68; i++) {
			const t = (i as float32) / 64.0;
			const draws: float32[3] = [0.0, 0.37, 1.0];
			for (const r of draws) {
				if (given(b, V_SIZE, t, r) != curves.sizeX.evaluate(t, r)) { differ++; }
				if (given(b, V_SIZE + 1, t, r) != curves.sizeY.evaluate(t, r)) { differ++; }
				if (given(b, V_SIZE + 2, t, r) != curves.sizeZ.evaluate(t, r)) { differ++; }
				const c = a.colorOverLifetime.color.evaluate(t, r);
				for (const g of [
					tableMinMaxGradient(b, looks.looks.w as int32, t, r), tableMinMaxGradient(starts, looks.start.z as int32, t, r),
				]) {
					if (g.x != c.r || g.y != c.g || g.z != c.b || g.w != c.a) { differ++; }
				}
				if (given(starts, V_LIFETIME, t, r) != curves.startLifetime.evaluate(t, r)) { differ++; }
				if (given(starts, V_START_SPEED, t, r) != curves.startSpeed.evaluate(t, r)) { differ++; }
				if (given(starts, V_START_SIZE, t, r) != curves.startSizeX.evaluate(t, r)) { differ++; }
				if (given(starts, V_START_SIZE + 1, t, r) != curves.startSizeY.evaluate(t, r)) { differ++; }
				if (given(starts, V_START_SIZE + 2, t, r) != curves.startSizeZ.evaluate(t, r)) { differ++; }
				if (given(b, V_INFLUENCE, t, r) != curves.turbulenceInfluence.evaluate(t, r)) { differ++; }
				if (given(b, V_FORCE, t, r) != curves.forceX.evaluate(t, r)) { differ++; }
				if (given(b, V_FORCE + 1, t, r) != curves.forceY.evaluate(t, r)) { differ++; }
				if (given(b, V_FORCE + 2, t, r) != curves.forceZ.evaluate(t, r)) { differ++; }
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
		console.log(`particleExecutorCheck looks 90 steps: ${alive} alive, relative |gpu - cpu| p99 ${percentile(0.99)} worst ${worstDiff()}`);
		assert allWithin();
		gpu.destroy();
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
		console.log(`particleExecutorCheck one turbulent step${what}: ${alive} alive, relative |gpu - cpu| p50 ${percentile(0.5)} p99 ${percentile(0.99)} worst ${worstDiff()}`);
		// The curl is Godot's central difference of noise values 0.002 apart in float32, so a value's
		// last bits move the direction by up to ~3e-3 (measured on Metal, p99 6.4e-4, worst 2.8e-3).
		const held = problem != "" ? problem : percentile(0.99) < 0.001 && worstDiff() < 0.01 ? "" : "the curl's precision";
		gpu.destroy();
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

	test "one device served every test above and closes" {
		assert closeDoor() <= 1;
	}
}
