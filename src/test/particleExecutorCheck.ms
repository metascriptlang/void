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

function torch(spawnCount: uint32, influence: float32, time: float32): SimStep {
	return {
		gravity: vec3f(0.0, -9.81, 0.0),
		dt: STEP,
		origin: vec3f(0.5, 1.0, -2.0),
		speed: 1.5,
		turbulence: vec4f(1.0, shaderNoiseScale(9.0), influence, time),
		turbulenceSpeed: vec4f(0.0, 0.0, 0.0, 0.2),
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
	import { AGE, LIFETIME, POS_X, POS_Y, POS_Z, VEL_X, VEL_Y, VEL_Z } from "../particles/system";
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

	// The largest difference seen, and whether every one stayed within 1e-3 relative.
	let worst: float32 = 0.0;
	let allNear = true;

	function compare(gpu: float32, cpu: float32): void {
		const d: float32 = gpu > cpu ? gpu - cpu : cpu - gpu;
		if (d > worst) { worst = d; }
		const scale: float32 = cpu > 1.0 ? cpu : (cpu < -1.0 ? -cpu : 1.0);
		if (d > 0.001 * scale) { allNear = false; }
	}

	test "the GPU target holds every particle of the CPU target, found by its seed, within a step's tolerance" {
		const capacity: int32 = 4096;
		openDoor();
		let gpu = GpuSimState.create(capacity);
		let cpu = CpuSimState.create(capacity);
		for (let n = 0; n < 90; n++) {
			const step = torch(n < 60 ? 70 : 0, 0.0, (n as float32) * STEP);
			stepGpu(gpu, step);
			stepCpu(cpu, step);
		}
		doorSubmitFrame();
		const counters = words(gpu.countersBuffer(), 4);
		assert counters.length == 4;
		const alive = counters[gpu.aliveCounter()] as int32;
		const deadCount = counters[COUNT_DEAD] as int32;
		assert deadCount + alive == capacity;
		const list = words(gpu.aliveList(), capacity);
		const dead = words(gpu.deadBuffer(), capacity);
		const seeds = words(gpu.seedsBuffer(), capacity);
		const columns = words(gpu.columnsBuffer(), (cpu.columns.length as int32));
		let seen: Vec<boolean> = [];
		seen.length = capacity;
		for (let k = 0; k < deadCount; k++) {
			const slot = dead[k] as int32;
			assert slot >= 0 && slot < capacity && !seen[slot];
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
			assert slot >= 0 && slot < capacity && !seen[slot];
			seen[slot] = true;
			const at = (c: int32): float32 => bitcastU32toF32(columns[c * gpu.stride + slot]);
			onGpu.add(seeds[slot]);
			const i = bySeed.get(seeds[slot]);
			if (i == null) {
				assert at(LIFETIME) - at(AGE) < 0.0001;
				continue;
			}
			matched++;
			const want = loadParticle(cpu, i);
			compare(at(AGE), want.age);
			compare(at(POS_X), want.position.x);
			compare(at(POS_Y), want.position.y);
			compare(at(POS_Z), want.position.z);
			compare(at(VEL_X), want.velocity.x);
			compare(at(VEL_Y), want.velocity.y);
			compare(at(VEL_Z), want.velocity.z);
		}
		for (let i = 0; i < cpu.count; i++) {
			const p = loadParticle(cpu, i);
			if (p.lifetime - p.age >= 0.0001) { assert onGpu.has(cpu.seeds[i]); }
		}
		assert matched > 1000 && cpu.count - matched <= cpu.count / 1000 + 1;
		console.log(`particleExecutorCheck: ${alive} alive, worst |gpu - cpu| ${worst}`);
		assert allNear;
		gpu.destroy();
		doorShutdown();
	}
}
