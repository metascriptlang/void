// The block executor on both targets (ledger ~/metascript/.wt/traces/void-particles/
// gpu-executor.md): the CPU target spawns, ages and kills through the blocks, and on Metal and
// D3D12 the GPU target's kernels run the same blocks and hold every particle, found by its seed,
// within a per-step tolerance of the CPU target's, with the dead stack and the alive list
// partitioning the capacity.

import { CpuSimState, loadParticle, stepCpu } from "../particles/cpuExecutor";
import { SimStep } from "../particles/simBlocks";
import { shaderNoiseScale } from "../particles/noise";
import { vec3f, vec4f } from "../shader/std";

const STEP: float32 = 1.0 / 60.0;

function torch(spawnCount: uint32, influence: float32, time: float64): SimStep {
	return {
		gravity: vec3f(0.0, -9.81, 0.0),
		dt: STEP,
		origin: vec3f(0.5, 1.0, -2.0),
		speed: 1.5,
		turbulence: vec4f(1.0, shaderNoiseScale(9.0), influence, 0.0),
		turbulenceTime: time,
		turbulenceSpeed: vec4f(0.3, 0.1, 0.2, 0.2),
		lifetimeMin: 0.4,
		lifetimeMax: 1.2,
		firstAge: STEP,
		ageStep: STEP / ((spawnCount + 1) as float32),
		spawnCount,
		systemSeed: 0xC0FFEE,
	};
}

test "the CPU target spawns into free slots, drops what does not fit and frees the dead" {
	let sim = CpuSimState.create(64);
	stepCpu(sim, torch(40, 0.0, 0.0));
	assert sim.count == 40;
	stepCpu(sim, torch(40, 0.0, 0.0));
	assert sim.count == 64 && sim.spawned == 80;
	for (let n = 0; n < 90; n++) { stepCpu(sim, torch(0, 0.0, 0.0)); }
	assert sim.count == 0;
}

test "a newborn moves only for the part of the step after its birth" {
	let sim = CpuSimState.create(8);
	let step = torch(1, 0.0, 0.0);
	step.firstAge = STEP * 0.25;
	stepCpu(sim, step);
	const p = loadParticle(sim, 0);
	assert p.age == STEP * 0.25 && p.pending == -1.0;
	assert Math.abs(p.position.y - 1.0) < 1.5 * STEP * 0.25 + 0.001;
}

when (!voidDummy && !voidVulkan && !voidGlCore && (macos || windows)) {
	import { GpuSimState, COUNT_DEAD, stepGpu } from "../particles/gpuExecutor";
	import { AGE, LIFETIME, PENDING, POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z } from "../particles/system";
	import { bitcastU32toF32 } from "../shader/std";
	import { doorReadBuffer, doorShutdown, doorSubmitFrame } from "../gpu/doorGpu";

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
			for (const c of [POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z, AGE, LIFETIME, PENDING]) {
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
			const step = torch(n < 60 ? 70 : 0, 0.0, ((n as float32) * STEP) as float64);
			stepGpu(gpu, step);
			stepCpu(cpu, step);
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

	// Turbulence steers by a chaotic field, so two targets an ulp apart part ways over many steps;
	// the contract is one step from the same state (Niagara holds determinism per target only).
	test "with turbulence one GPU step from the CPU target's state stays within the curl's float32 precision" {
		openDoor();
		let gpu = GpuSimState.create(4096);
		for (let n = 0; n < 60; n++) {
			stepGpu(gpu, torch(70, 0.6, ((n as float32) * STEP) as float64));
		}
		doorSubmitFrame();
		let cpu = cpuOf(gpu);
		const step = torch(70, 0.6, (60.0 * STEP) as float64);
		stepGpu(gpu, step);
		stepCpu(cpu, step);
		doorSubmitFrame();
		const alive = holdsCpu(gpu, cpu);
		if (problem != "") { console.log(`particleExecutorCheck: broke ${problem}`); }
		assert problem == "";
		console.log(`particleExecutorCheck one turbulent step: ${alive} alive, relative |gpu - cpu| p50 ${percentile(0.5)} p99 ${percentile(0.99)} worst ${worst}`);
		// The curl is Godot's central difference of noise values 0.002 apart in float32, so a value's
		// last bits move the direction by up to ~3e-3 (measured on Metal, p99 6.4e-4, worst 2.8e-3).
		assert percentile(0.99) < 0.001 && worst < 0.01;
		gpu.destroy();
		doorShutdown();
	}
}
