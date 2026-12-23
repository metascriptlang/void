// One asset played by a system on the CPU target and one on the GPU target, and every GPU particle held
// to the CPU particle of its seed: what particleExecutorCheck.ms and particleParityCheck.ms share.

import { ParticleSystemAsset, SimulationSpace } from "../particles/asset";
import { CompiledCurves, compileCurves } from "../particles/compiled";
import {
	CurveKey, GradientKind, GradientMode, MinMaxGradient, ParticleColorSpace, WeightedMode, constantColor, constantCurve,
	curveOf, key, rgbaColor, twoConstants, twoCurves,
} from "../particles/curve";
import { SimCurves, simCurves } from "../particles/simTables";

export const STEP: float32 = 1.0 / 60.0;

export function curvesOf(a: ParticleSystemAsset): CompiledCurves {
	const c = compileCurves(a);
	if (!c.ok) { throw new Error(`particleExecutorCheck: curves ${c.error}`); }
	return c.value;
}

export function simCurvesOf(a: ParticleSystemAsset, c: CompiledCurves): SimCurves {
	const l = simCurves(a, c);
	if (!l.ok) { throw new Error(`particleExecutorCheck: ${l.error}`); }
	return l.value;
}

export function started(): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.main.startLifetime = twoConstants(0.4, 1.2);
	a.main.startSpeed = constantCurve(1.5);
	return a;
}

// Size and colour over lifetime through every kind of segment and gradient the table carries: two
// curves per axis with a step and a weighted key, two gradients blended in linear and Oklab.
export function looked(): ParticleSystemAsset {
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

when (!voidDummy && (voidVulkan || windows || (macos && !voidGlCore))) {
	import { TestMesh } from "./particleVolumes";
	import {
		AGE, COLOR_A, COLOR_B, COLOR_G, COLOR_R, FRAME, LIFETIME, MOVE_X, MOVE_Y, MOVE_Z, PARTICLE_COLUMNS, POS_X, POS_Y,
		POS_Z, ROT_X, ROT_Y, ROT_Z, SIZE_X, SIZE_Y, SIZE_Z, VEL_X, VEL_Y, VEL_Z,
	} from "../particles/columns";
	import { COUNTERS, aliveCounter, aliveList, columnsBuffer, countersBuffer, seedsBuffer } from "../particles/gpuExecutor";
	import {
		ParticleSystem, closeGpuTarget, gpuTargetOf, placeSpawnMesh, playSystem, updateSystem, writeGpuTargetPoints, writeGpuTargetVisuals,
	} from "../particles/system";
	import { SceneDepth, noSceneDepth } from "../particles/sceneDepth";
	import {
		ForceField, ParticleCollider, ParticleVolume, RenderAlignment, RenderMode, ShapeMultiModeValue, ShapeType, SimTarget,
		noVolume,
	} from "../particles/asset";
	import { Mat4, Vec3, rotationY, translation, vec3 } from "../math/math3d";
	import { AtlasTile } from "../void3d/billboard";
	import {
		PARTICLE_VISUAL_INSTANCE_STRIDE, ParticleWriter3D, placed, sheetTiles, writeParticles,
	} from "../void3d/particleWriter";
	import { bitcastU32toF32, vec4f } from "../shader/std";
	import {
		DOOR_BUFFER_INDIRECT, DOOR_BUFFER_STORAGE, doorDestroyBuffer, doorMakeBufferOf, doorReadBuffer, doorShutdown,
		doorSubmitFrame,
	} from "../gpu/doorGpu";
	when (voidVulkan) {
		import { doorSetupWith } from "../gpu/doorGpu";
		import { vulkanAdapterSelect, vulkanDeviceCreate, vulkanError, vulkanInstanceCreate, vulkanLoaderOpen } from "../webgpu/vulkan/vulkan.h";
	} else when (voidGlCore) {
		import { doorSetupWith } from "../gpu/doorGpu";
		import { glWindowError, glWindowOpen } from "./glWindow.h";
	} else when (macos) {
		import { doorSetup } from "../gpu/doorGpu";
		import { metalSystemDevice } from "./metalDevice.h";
		@compile("./metalDevice.m");
	} else {
		import { doorSetupWith } from "../gpu/doorGpu";
		import { D3D12_DEBUG_LAYER } from "./d3d12DebugLayer";
	}

	// D3D12 runs on Windows' software device unless the build asks for the graphics card.
	when (voidHardware) { const HARDWARE: boolean = true; } else { const HARDWARE: boolean = false; }

	let shared: boolean = false;
	let devices: int32 = 0;

	// One device for every test of a file, because a driver builds each kernel's pipeline again on a new
	// one. The file's last test calls closeDoor.
	export function openDoor(): void {
		if (shared) { return; }
		shared = true;
		devices++;
		when (voidVulkan) {
			const HIGH_POWER: int32 = 2;
			if (vulkanLoaderOpen() != 0 || vulkanInstanceCreate() != 0 || vulkanAdapterSelect(HIGH_POWER, 0) != 0 || vulkanDeviceCreate() != 0) {
				throw new Error(`particlePairs: ${vulkanError() as string}`);
			}
			doorSetupWith({ device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1 });
		} else when (voidGlCore) {
			if (glWindowOpen() != 1) { throw new Error(`particlePairs: ${glWindowError() as string}`); }
			doorSetupWith({ device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1 });
		} else when (macos) {
			doorSetup(metalSystemDevice(), null, 2, 0, 1);
		} else {
			doorSetupWith({
				device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1,
				warp: !HARDWARE, debug: D3D12_DEBUG_LAYER,
			});
		}
	}

	// How many devices the file's tests opened.
	export function closeDoor(): int32 {
		const opened: int32 = devices;
		doorShutdown();
		shared = false;
		devices = 0;
		return opened;
	}

	// All of a buffer, which holds `count` words.
	export function words(buffer: uint32, count: int32): Vec<uint32> {
		let out: Vec<uint32> = [];
		if (count == 0) { return out; }
		let bytes: Vec<uint8> = new Array(count * 4);
		if (doorReadBuffer(buffer, bytes) != 1) { throw new Error(`particlePairs: a readback of ${count} words was refused`); }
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
	let tolerance: float64 = 0.001;
	let differences: Vec<float64> = [];

	export function compareVec(gx: float32, gy: float32, gz: float32, cx: float32, cy: float32, cz: float32): void {
		const dx = (gx - cx) as float64;
		const dy = (gy - cy) as float64;
		const dz = (gz - cz) as float64;
		const length = Math.sqrt((cx * cx + cy * cy + cz * cz) as float64);
		const d = Math.sqrt(dx * dx + dy * dy + dz * dz) / Math.max(1.0, length);
		differences.push(d);
		if (d > worst) { worst = d; }
		if (d > tolerance) { allNear = false; }
	}

	export function resetDiffs(): void {
		worst = 0.0;
		allNear = true;
		differences = [];
	}
	export function worstDiff(): float64 { return worst; }
	export function allWithin(): boolean { return allNear; }

	export function compare(gpu: float32, cpu: float32): void {
		compareVec(gpu, 0.0, 0.0, cpu, 0.0, 0.0);
	}

	export function percentile(q: float64): float64 {
		differences.sort();
		return differences.length == 0 ? 0.0 : differences[Math.floor(q * ((differences.length - 1) as float64)) as int32];
	}

	// An emitter with a delay, bursts, a rate and a distance rate, its shape turned and scaled, whose
	// start values run over the cycle and between two curves or gradients.
	export function emitting(shapeType: ShapeType, simTarget: SimTarget): ParticleSystemAsset {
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

	// The Program.ParticleVisual instances the CPU writes for `sys`.
	export function quadsOf(sys: ParticleSystem, tiles: Vec<AtlasTile>, cameraVelocity: Vec3): Vec<float32> {
		let writer = ParticleWriter3D.create();
		let out: Vec<float32> = [];
		out.length = sys.count * PARTICLE_VISUAL_INSTANCE_STRIDE;
		const wrote = writeParticles(writer, sys, tiles, vec3(0.0, 0.0, 5.0), vec3(0.0, 0.0, -1.0), cameraVelocity, out);
		if (!wrote.ok) { throw new Error(`particleExecutorCheck: the CPU writer refused: ${wrote.error}`); }
		return out;
	}

	// What the app places around a system.
	export struct Around {
		colliders: Vec<ParticleCollider>;
		forceFields: Vec<ForceField>;
		vectorField: ParticleVolume;
		distanceField: ParticleVolume;
		sceneDepth: SceneDepth;
		mesh: TestMesh | null;
	}

	export function nothingAround(): Around {
		return {
			colliders: [], forceFields: [], vectorField: noVolume(), distanceField: noVolume(), sceneDepth: noSceneDepth(), mesh: null,
		};
	}

	export function placeAround(sys: ParticleSystem, around: Around): ParticleSystem {
		let placed: ParticleSystem = {
			...sys, colliders: around.colliders, forceFields: around.forceFields, vectorField: around.vectorField,
			distanceField: around.distanceField, sceneDepth: around.sceneDepth,
		};
		const mesh = around.mesh;
		if (mesh !== null && !placeSpawnMesh(placed, mesh.positions, mesh.normals, mesh.indices).ok) {
			throw new Error("particlePairs: the spawn mesh was refused");
		}
		return placed;
	}

	export function worldAt(n: int32, scale: Mat4): Mat4 {
		const t = (n as float32) * STEP;
		return scale * rotationY(t) * translation(t * 3.0, t, 0.0);
	}

	export struct Pair {
		cpu: ParticleSystem;
		gpu: ParticleSystem;
	}

	export function played(
		what: string, make: (target: SimTarget) => ParticleSystemAsset, scale: Mat4, around: Around, steps: int32 = 40,
	): Pair {
		const onCpu = ParticleSystem.create(make(SimTarget.Cpu), 77);
		const onGpu = ParticleSystem.create(make(SimTarget.Gpu), 77);
		if (!onCpu.ok || !onGpu.ok) { throw new Error(`particlePairs: ${what} refused`); }
		let cpu = placeAround(onCpu.value, around);
		let gpu = placeAround(onGpu.value, around);
		playSystem(cpu, scale);
		playSystem(gpu, scale);
		for (let n = 1; n <= steps; n++) {
			const a = updateSystem(cpu, STEP, worldAt(n, scale));
			const b = updateSystem(gpu, STEP, worldAt(n, scale));
			if (!a.ok || !b.ok) { throw new Error(`particlePairs: ${what}'s update refused`); }
		}
		return { cpu, gpu };
	}

	// A buffer of `floats` floats and a draw record beside it, for a kernel to write.
	export struct Written {
		instances: uint32;
		record: uint32;
	}

	export function writable(floats: int32): Written {
		let blank: Vec<float32> = [];
		blank.length = floats;
		return {
			instances: doorMakeBufferOf(DOOR_BUFFER_STORAGE, blank[0..floats]),
			record: doorMakeBufferOf(DOOR_BUFFER_STORAGE | DOOR_BUFFER_INDIRECT, ([0, 0, 0, 0, 0] as uint32[5])[0..5]),
		};
	}

	export function dropped(w: Written): void {
		doorDestroyBuffer(w.instances);
		doorDestroyBuffer(w.record);
	}

	// How a pair may differ. A particle that grazes an edge an ulp from its twin takes another path, so a
	// share of them may stray where paths fork; `least` live particles make the comparison worth reading.
	export struct Allowed {
		strays: float32;
		least: int32;
		// Whether the two write the same quads; false for a renderer that draws none.
		quads: boolean;
		// The difference a particle may show, over a vector's length when that is above 1.
		near: float64;
		// Whether velocities are held too. Off where a hit an ulp early or late falls in another step, so the
		// two part by a bounce for the length of a step while their places stay together.
		velocity: boolean;
	}

	export const EXACT: Allowed = { strays: 0.0, least: 600, quads: true, near: 0.001, velocity: true };

	const EYE: Vec3 = vec3(0.0, 0.0, 5.0);
	const FORWARD: Vec3 = vec3(0.0, 0.0, -1.0);

	// What broke, or "" when every particle of `gpu` held to its twin in `cpu`.
	export function differs(what: string, cpu: ParticleSystem, gpu: ParticleSystem, allowed: Allowed): string {
		const sim = gpuTargetOf(gpu);
		const stride = PARTICLE_VISUAL_INSTANCE_STRIDE;
		const drawn = writable(sim.capacity * 8);
		const pictured = writable(sim.capacity * stride);
		if (allowed.quads) {
			writeGpuTargetPoints(gpu, EYE, FORWARD, { instances: drawn.instances, record: drawn.record });
			writeGpuTargetVisuals(
				gpu, EYE, FORWARD, vec4f(0.25, 0.5, 0.75, 1.0), vec3(0.5, 0.0, -0.25),
				{ instances: pictured.instances, record: pictured.record },
			);
		}
		doorSubmitFrame();
		const visuals = words(pictured.instances, sim.capacity * stride);
		const instances = words(drawn.instances, sim.capacity * 8);
		const record = words(pictured.record, 5);
		const sheet = cpu.asset.textureSheetAnimation;
		const region: AtlasTile = { u: 0.25, v: 0.5, u2: 0.75, v2: 1.0 };
		const tiles: Vec<AtlasTile> = sheet.enabled ? sheetTiles(region, sheet.numTilesX, sheet.numTilesY) : [region];
		const rows: Vec<float32> = allowed.quads ? quadsOf(cpu, tiles, vec3(0.5, 0.0, -0.25)) : [];
		const readsMove = cpu.asset.renderer.renderMode == RenderMode.Stretch ||
			cpu.asset.renderer.alignment == RenderAlignment.Velocity;
		const alive = words(sim.countersBuffer(), COUNTERS)[sim.aliveCounter()] as int32;
		const list = words(sim.aliveList(), sim.capacity);
		const seeds = words(sim.seedsBuffer(), sim.capacity);
		const columns = words(sim.columnsBuffer(), PARTICLE_COLUMNS * sim.stride);
		let bySeed = new Map<uint32, int32>();
		for (let i = 0; i < cpu.count; i++) { bySeed.set(cpu.seeds[i], i); }
		resetDiffs();
		tolerance = allowed.near;
		let matched = 0;
		let strays = 0;
		// A frame index is a ceiling, so two targets an ulp apart at a boundary show adjacent frames.
		let slips = 0;
		for (let k = 0; k < alive; k++) {
			const slot = list[k] as int32;
			const i = bySeed.get(seeds[slot]);
			if (i == null) { continue; }
			matched++;
			allNear = true;
			const at = (c: int32): float32 => bitcastU32toF32(columns[c * sim.stride + slot]);
			const want = (c: int32): float32 => cpu.data[c * cpu.stride + i];
			compare(at(AGE), want(AGE));
			compare(at(LIFETIME), want(LIFETIME));
			compareVec(at(POS_X), at(POS_Y), at(POS_Z), want(POS_X), want(POS_Y), want(POS_Z));
			if (allowed.velocity) { compareVec(at(VEL_X), at(VEL_Y), at(VEL_Z), want(VEL_X), want(VEL_Y), want(VEL_Z)); }
			compareVec(at(SIZE_X), at(SIZE_Y), at(SIZE_Z), want(SIZE_X), want(SIZE_Y), want(SIZE_Z));
			compareVec(at(COLOR_R), at(COLOR_G), at(COLOR_B), want(COLOR_R), want(COLOR_G), want(COLOR_B));
			compare(at(COLOR_A), want(COLOR_A));
			compareVec(at(ROT_X), at(ROT_Y), at(ROT_Z), want(ROT_X), want(ROT_Y), want(ROT_Z));
			if (allowed.quads) {
				// Unsorted, the k-th instance is the k-th of the alive list.
				const shown = (c: int32): float32 => bitcastU32toF32(instances[k * 8 + c]);
				const p = placed(cpu, i);
				compareVec(shown(0), shown(1), shown(2), p.x, p.y, p.z);
				compare(shown(3), want(SIZE_X));
				const row = (c: int32): float32 => bitcastU32toF32(visuals[k * stride + c]);
				const wanted = (c: int32): float32 => rows[i * stride + c];
				compareVec(row(0), row(1), row(2), wanted(0), wanted(1), wanted(2));
				if (readsMove) {
					compareVec(at(MOVE_X), at(MOVE_Y), at(MOVE_Z), want(MOVE_X), want(MOVE_Y), want(MOVE_Z));
					compareVec(row(16), row(17), row(18), wanted(16), wanted(17), wanted(18));
				}
				const sameFrame = at(FRAME) == want(FRAME);
				if (!sameFrame) { slips++; }
				for (let c = 3; c < stride; c++) {
					if ((c >= 8 && c < 12 && !sameFrame) || (c >= 16 && c < 19)) { continue; }
					compare(row(c), wanted(c));
				}
			}
			if (!allNear) { strays++; }
		}
		console.log(`particlePairs ${what}: T0 ${cpu.count} GPU ${alive} matched ${matched}, strays ${strays}, frame slips ${slips}, p50 ${percentile(0.5)} p99 ${percentile(0.99)} worst ${worst}`);
		const lost = (allowed.strays * (cpu.count as float32)) as int32 + 1;
		const held = cpu.count < allowed.least || matched < cpu.count - lost || alive > matched + lost ? "the live particles" :
			allowed.quads && record[1] as int32 != alive ? "the drawn count" :
			slips > matched / 500 + 1 ? "the sheet frames" :
			(strays as float32) <= allowed.strays * (matched as float32) ? "" : "the tolerance";
		tolerance = 0.001;
		dropped(drawn);
		dropped(pictured);
		if (held != "") { console.log(`particlePairs: ${what} broke ${held}`); }
		return held;
	}

	// played, differs, and the GPU system closed.
	export function bothTargets(
		what: string, make: (target: SimTarget) => ParticleSystemAsset, scale: Mat4, around: Around = nothingAround(),
		allowed: Allowed = EXACT,
	): string {
		let pair = played(what, make, scale, around);
		const held = differs(what, pair.cpu, pair.gpu, allowed);
		const spawned = pair.cpu.spawned == pair.gpu.spawned ? "" : "the spawn counts";
		closeGpuTarget(pair.gpu);
		return held != "" ? held : spawned;
	}
}
