// The GPU target of the WebGL2 build (src/particles/gpuFeedback.ms) held to the CPU's, particle by particle:
// three assets played on both, every captured slot read back and compared with the CPU particle of its seed,
// as src/test/particlePairs.ms does where there is compute. The ring of slots goes round in each run.

import { gfxSetup } from "../../src/host/gpu";
import { ParticleSystemAsset, NoiseQuality, ShapeType, SimTarget, SimulationSpace, TextureSheetAnimationType, TextureSheetTimeMode } from "../../src/particles/asset";
import { constantCurve, curveOf, key, twoConstants } from "../../src/particles/curve";
import {
	AGE, COLOR_A, COLOR_B, COLOR_G, COLOR_R, FRAME, LIFETIME, POS_X, POS_Y, POS_Z, ROT_X, ROT_Y, ROT_Z, SIZE_X, SIZE_Y, SIZE_Z,
	VEL_X, VEL_Y, VEL_Z,
} from "../../src/particles/columns";
import { ParticleSystem, capturedSlots, playSystem, updateSystem } from "../../src/particles/system";
import { rotationY, translation, vec3 } from "../../src/math/math3d";
import { STEP, looked } from "../../src/test/particlePairs";
import { voidCaptureBackend, voidCaptureExit } from "../capture/capture.h";

@include("../../src/host/bridge.h");
extern function voidRunConfigured(
	w: int32, h: int32, sampleCount: int32, highDpi: int32,
	init: () => void, frame: () => void,
): void;

const STEPS: int32 = 150;
const SLOT: int32 = 32;
// Relative to a vector's length when that is above 1, as particlePairs.ms compareVec holds the other targets.
const NEAR: float64 = 0.001;
// A particle that grazes an edge an ulp from its twin takes another path.
const STRAYS: float64 = 0.01;
// Where a slot keeps each column: SlotOutput's order.
const COLUMNS: int32[19] = [
	POS_X, POS_Y, POS_Z, AGE, VEL_X, VEL_Y, VEL_Z, LIFETIME, SIZE_X, SIZE_Y, SIZE_Z, FRAME, ROT_X, ROT_Y, ROT_Z,
	COLOR_R, COLOR_G, COLOR_B, COLOR_A,
];
const FLOATS: int32[19] = [0, 1, 2, 3, 4, 5, 6, 7, 12, 13, 14, 15, 20, 21, 22, 24, 25, 26, 27];
// The columns that are one vector: place, age, velocity, lifetime, size, frame, turn, colour, alpha.
const VECTORS: int32[10] = [0, 3, 4, 7, 8, 11, 12, 15, 18, 19];
const NAMES: string[] = [
	"x", "y", "z", "age", "vx", "vy", "vz", "lifetime", "width", "height", "depth", "frame", "rx", "ry", "rz", "r", "g", "b", "a",
];

let failed: boolean = false;

function fail(message: string): void {
	console.log(`FAIL particle capture: ${message}`);
	failed = true;
}

function base(target: SimTarget): ParticleSystemAsset {
	let a = looked();
	a.simTarget = target;
	a.main.maxParticles = 2048;
	a.main.simulationSpace = SimulationSpace.World;
	a.main.gravityModifier = constantCurve(0.5);
	a.emission.rateOverTime = constantCurve(1100.0);
	a.emission.bursts = [{ time: 0.1, count: constantCurve(40.0), cycleCount: 3, repeatInterval: 0.05, probability: 1.0 }];
	a.shape.shapeType = ShapeType.Cone;
	return a;
}

function turbulent(target: SimTarget): ParticleSystemAsset {
	let a = base(target);
	a.turbulence.enabled = true;
	a.turbulence.influence = constantCurve(0.2);
	return a;
}

function driven(target: SimTarget): ParticleSystemAsset {
	let a = base(target);
	a.main.simulationSpace = SimulationSpace.Local;
	a.velocityOverLifetime.enabled = true;
	a.velocityOverLifetime.x = twoConstants(-1.0, 2.0);
	a.velocityOverLifetime.y = curveOf(1.5, { keys: [key(0.0, 0.0), key(1.0, 1.0)] });
	a.limitVelocityOverLifetime = {
		...a.limitVelocityOverLifetime, enabled: true, limit: twoConstants(1.0, 3.0), dampen: 0.35, drag: twoConstants(0.2, 1.5),
	};
	a.sizeBySpeed.enabled = true;
	a.sizeBySpeed.range = { min: 0.5, max: 4.0 };
	a.colorBySpeed.enabled = true;
	a.colorBySpeed.color = looked().colorOverLifetime.color;
	return a;
}

function pictured(target: SimTarget): ParticleSystemAsset {
	let a = base(target);
	a.main.startRotationZ = twoConstants(-0.5, 0.5);
	a.main.flipRotation = 0.4;
	a.noise = { ...a.noise, enabled: true, quality: NoiseQuality.High, strengthX: twoConstants(0.4, 1.0), frequency: 0.7, octaveCount: 2 };
	a.rotationOverLifetime = { ...a.rotationOverLifetime, enabled: true, z: twoConstants(-2.0, 3.0) };
	a.textureSheetAnimation = {
		...a.textureSheetAnimation, enabled: true, numTilesX: 3, numTilesY: 4, cycleCount: 2,
		animation: TextureSheetAnimationType.WholeSheet, timeMode: TextureSheetTimeMode.Lifetime,
	};
	return a;
}

function made(a: ParticleSystemAsset): ParticleSystem {
	const r = ParticleSystem.create(a, 77);
	if (!r.ok) { throw new Error(`particle capture: create refused ${r.error}`); }
	return r.value;
}

function held(name: string, make: (target: SimTarget) => ParticleSystemAsset): void {
	let cpu = made(make(SimTarget.Cpu));
	let gpu = made(make(SimTarget.Gpu));
	const start = translation(0.0, 0.0, 0.0);
	playSystem(cpu, start);
	playSystem(gpu, start);
	for (let n = 1; n <= STEPS; n++) {
		const t = (n as float32) * STEP;
		const world = rotationY(t) * translation(t, t * 0.5, 0.0);
		if (!updateSystem(cpu, STEP, world).ok || !updateSystem(gpu, STEP, world).ok) { fail(`${name}: update refused`); return; }
	}
	let bySeed = new Map<uint32, int32>();
	for (let i = 0; i < cpu.count; i++) { bySeed.set(cpu.seeds[i], i); }
	const slots = capturedSlots(gpu);
	let alive = 0;
	let matched = 0;
	let strays = 0;
	let worst: float64 = 0.0;
	let worstOf: Vec<float64> = [];
	for (const _ of COLUMNS) { worstOf.push(0.0); }
	for (let at = 0; at < (slots.length as int32); at += SLOT) {
		if (!(slots[at + 7] > 0.0)) { continue; }
		alive++;
		const seed: uint32 = (slots[at + 19] as uint32) | ((slots[at + 23] as uint32) << 16);
		const i = bySeed.get(seed);
		if (i == null) { continue; }
		matched++;
		let apart: float64 = 0.0;
		for (let v = 0; v + 1 < VECTORS.length; v++) {
			let off: float64 = 0.0;
			let long: float64 = 0.0;
			for (let c = VECTORS[v]; c < VECTORS[v + 1]; c++) {
				const want = cpu.data[COLUMNS[c] * cpu.stride + i] as float64;
				const d = Math.abs((slots[at + FLOATS[c]] as float64) - want);
				off += d * d;
				long += want * want;
				worstOf[c] = Math.max(worstOf[c], d);
			}
			apart = Math.max(apart, Math.sqrt(off) / Math.max(1.0, Math.sqrt(long)));
		}
		if (apart > NEAR) { strays++; }
		if (apart > worst) { worst = apart; }
	}
	console.log(`particle capture ${name}: CPU ${cpu.count}, GPU ${alive}, matched ${matched}, strays ${strays}, worst ${worst}, spawned ${gpu.spawned}`);
	console.log(`particle capture ${name}: ${NAMES.map((n, c) => `${n} ${worstOf[c].toFixed(5)}`).join(" ")}`);
	if (gpu.spawned != cpu.spawned || gpu.spawned <= 2048) { fail(`${name}: spawned ${gpu.spawned} beside ${cpu.spawned}`); }
	if (cpu.count < 500 || matched < cpu.count - 2 || alive > matched + 2) { fail(`${name}: the live particles differ`); }
	if ((strays as float64) > STRAYS * (matched as float64)) { fail(`${name}: ${strays} of ${matched} apart`); }
}

function init(): void {
	if (voidCaptureBackend() == 0) { voidCaptureExit(3); }
	gfxSetup();
}

function frame(): void {
	held("turbulent", turbulent);
	held("driven", driven);
	held("pictured", pictured);
	if (!failed) { console.log("PASS particle capture: every slot holds the CPU's particle"); }
	voidCaptureExit(failed ? 1 : 0);
}

voidRunConfigured(320, 240, 1, 0, init, frame);
