// Which target runs a system (src/particles/simTarget.ms): the forced targets are obeyed or
// refused by name, Auto reads compute, the asset's parts and the capacity threshold, and create
// records the choice, the CPU when no device is set up.

import { ParticleSystemAsset, ParticleSortMode, RenderAlignment, RenderMode, ShapeType, RingBufferMode, SimTarget, SimulationSpace, SubEmitter, SubEmitterProperty, SubEmitterType, TriggerAction } from "../particles/asset";
import { vec3 } from "../math/math3d";
import { AnimationCurve, GradientKind, constantCurve, curveOf, key, twoConstants, twoCurves } from "../particles/curve";
import { CompiledCurves, compileCurves } from "../particles/compiled";
import { ParticleSystem, ParticleSystemError } from "../particles/system";
import {
	GPU_SIM_MIN_CAPACITY, SimTargetError, SimTargetFacts, bufferGap, chooseSimTarget, gpuBlocksGap, gpuSimGap,
} from "../particles/simTarget";

function facts(asked: SimTarget, gap: string, compute: boolean, capacity: int32): SimTargetFacts {
	return { asked, gap, cpuGap: "", compute, autoGpu: true, capacity };
}

function chosen(f: SimTargetFacts): string {
	const r = chooseSimTarget(f);
	if (!r.ok) {
		return match (r.error) {
			SimTargetError.GpuWithoutCompute => "no compute",
			SimTargetError.GpuCannotRun => "cannot run",
			SimTargetError.CpuCannotRun => "cpu cannot run",
		};
	}
	return r.value == SimTarget.Gpu ? "gpu" : "cpu";
}

function curvesOf(a: ParticleSystemAsset): CompiledCurves {
	const c = compileCurves(a);
	if (!c.ok) { throw new Error(`particleSimTargetCheck: curves ${c.error}`); }
	return c.value;
}

function gapOf(a: ParticleSystemAsset): string { return gpuBlocksGap(a, curvesOf(a)); }

// A torch made only of what the GPU blocks run.
function torch(): ParticleSystemAsset {
	let a = ParticleSystemAsset.defaults();
	a.main.maxParticles = 4096;
	a.main.startLifetime = constantCurve(1.0);
	a.main.startSpeed = constantCurve(1.5);
	a.main.simulationSpace = SimulationSpace.World;
	a.emission.rateOverTime = constantCurve(4000.0);
	a.shape.shapeType = ShapeType.Sphere;
	a.shape.radius = 0.0;
	a.turbulence.enabled = true;
	a.turbulence.noiseStrength = 1.0;
	return a;
}

test "a forced target is obeyed, and Gpu that cannot run is refused by its reason" {
	assert chosen(facts(SimTarget.Cpu, "noise", false, 1)) == "cpu";
	assert chosen(facts(SimTarget.Gpu, "", true, 1)) == "gpu";
	assert chosen(facts(SimTarget.Gpu, "", false, 1 << 20)) == "no compute";
	assert chosen(facts(SimTarget.Gpu, "noise", true, 1 << 20)) == "cannot run";
}

test "Auto takes the GPU only with compute, nothing the GPU lacks and the capacity threshold" {
	assert chosen(facts(SimTarget.Auto, "", true, GPU_SIM_MIN_CAPACITY)) == "gpu";
	assert chosen(facts(SimTarget.Auto, "", true, GPU_SIM_MIN_CAPACITY - 1)) == "cpu";
	assert chosen(facts(SimTarget.Auto, "", false, 1 << 20)) == "cpu";
	assert chosen(facts(SimTarget.Auto, "trails", true, 1 << 20)) == "cpu";
}

test "an asset only the GPU runs goes there under Auto at any capacity, and is refused where it cannot" {
	const deep = { ...facts(SimTarget.Auto, "", true, 1), cpuGap: "collision.depth", autoGpu: false };
	assert chosen(deep) == "gpu";
	assert chosen({ ...deep, asked: SimTarget.Cpu }) == "cpu cannot run";
	assert chosen({ ...deep, compute: false }) == "no compute";
	assert chosen({ ...deep, gap: "lights" }) == "cannot run";
	let a = torch();
	a.collision.enabled = true;
	a.collision.depth = true;
	const made = ParticleSystem.create({ ...a, simTarget: SimTarget.Cpu }, 1);
	assert !made.ok && made.error == ParticleSystemError.CpuTargetCannotRun;
}

test "Auto stays on the CPU on a backend whose GPU target is unproven, and a forced Gpu still runs there" {
	const unproven = { ...facts(SimTarget.Auto, "", true, 1 << 20), autoGpu: false };
	assert chosen(unproven) == "cpu";
	assert chosen({ ...unproven, asked: SimTarget.Gpu }) == "gpu";
}

test "a capacity whose buffer no shader can bind is a gap, by its columns or by the kinds of events it records" {
	const webgpu: float64 = 134217728.0;
	const d3d12: float64 = 2147483648.0;
	let a = torch();
	a.main.maxParticles = 800000;
	assert bufferGap(a, webgpu) == "";
	a.main.maxParticles = 1 << 20;
	assert bufferGap(a, webgpu).startsWith("main.maxParticles 1048576");
	assert bufferGap(a, d3d12) == "";
	a.main.maxParticles = 500000;
	const once = (subEmitterType: SubEmitterType): SubEmitter => ({
		system: 1, subEmitterType, properties: 0 as BitSet<SubEmitterProperty>, emitProbability: 1.0,
	});
	a.subEmitters = { enabled: true, subEmitters: [once(SubEmitterType.Birth), once(SubEmitterType.Death), once(SubEmitterType.Death)] };
	assert bufferGap(a, webgpu) == "";
	a.subEmitters.subEmitters.push(once(SubEmitterType.Collision));
	assert bufferGap(a, webgpu) != "";
	a.subEmitters.enabled = false;
	assert bufferGap(a, webgpu) == "";
}

test "the gap names the first part the GPU blocks do not run" {
	let a = torch();
	assert gapOf(a) == "" && gpuSimGap(a, curvesOf(a)) == "";
	a.colorBySpeed.enabled = true;
	a.sizeBySpeed.enabled = true;
	a.velocityOverLifetime.enabled = true;
	a.limitVelocityOverLifetime.enabled = true;
	assert gapOf(a) == "";
	a.limitVelocityOverLifetime.separateAxes = true;
	a.limitVelocityOverLifetime.space = SimulationSpace.World;
	assert gapOf(a) == "";
	a.limitVelocityOverLifetime.space = SimulationSpace.Local;
	assert gapOf(a) == "";
	a.noise.enabled = true;
	a.rotationOverLifetime.enabled = true;
	a.rotationBySpeed.enabled = true;
	a.textureSheetAnimation.enabled = true;
	for (const mode of [RenderMode.Stretch, RenderMode.HorizontalBillboard, RenderMode.VerticalBillboard, RenderMode.None]) {
		a.renderer.renderMode = mode;
		assert gapOf(a) == "";
	}
	a.renderer.alignment = RenderAlignment.Velocity;
	assert gapOf(a) == "";
	a.renderer.renderMode = RenderMode.Mesh;
	a.trails.enabled = true;
	assert gapOf(a) == "";
	a.main.maxParticles = 1 << 20;
	assert gapOf(a).startsWith("trails of up to ");
	let emitting = torch();
	emitting.main.startDelay = constantCurve(0.5);
	emitting.main.simulationSpeed = 2.0;
	emitting.emission.rateOverDistance = constantCurve(3.0);
	emitting.emission.bursts = [{ time: 0.0, count: constantCurve(8.0), cycleCount: 1, repeatInterval: 0.01, probability: 1.0 }];
	emitting.shape = { ...emitting.shape, enabled: true, shapeType: ShapeType.Cone, radius: 0.5 };
	assert gapOf(emitting) == "";
	emitting.shape.arcSpeed = curveOf(1.0, { keys: [key(0.0, 0.0), key(1.0, 1.0)] });
	assert gapOf(emitting) == "";
	let sorted = torch();
	sorted.renderer.sortMode = ParticleSortMode.Distance;
	assert gapOf(sorted) == "";
	let local = torch();
	local.main.simulationSpace = SimulationSpace.Local;
	local.forceOverLifetime.enabled = true;
	for (const space of [SimulationSpace.Local, SimulationSpace.World]) {
		local.forceOverLifetime.space = space;
		assert gapOf(local) == "";
	}
}

test "fields, surfaces and triggers run on the GPU, and what the app reads or lists on the CPU does not" {
	let a = torch();
	a.externalForces.enabled = true;
	a.accelerations.enabled = true;
	a.vectorField.enabled = true;
	a.conformToSphere.enabled = true;
	a.conformToSdf.enabled = true;
	a.inheritVelocity.enabled = true;
	a.lifetimeByEmitterSpeed.enabled = true;
	a.collision.enabled = true;
	a.trigger.enabled = true;
	assert gapOf(a) == "";
	let called = a;
	called.trigger.exit = TriggerAction.Callback;
	assert gapOf(called).startsWith("a trigger's Callback");
	let told = a;
	told.collision.sendCollisionMessages = true;
	assert gapOf(told).startsWith("collision.sendCollisionMessages");
	let walled = a;
	for (let k = 0; k < 33; k++) { walled.collision.planes.push({ point: vec3(0.0, 0.0, 0.0), normal: vec3(0.0, 1.0, 0.0) }); }
	assert gapOf(walled) == "collision and trigger have 33 surfaces, past the GPU table's 32";
	let ring = a;
	ring.main.ringBufferMode = RingBufferMode.LoopUntilReplaced;
	assert gapOf(ring).startsWith("main.ringBufferMode");
	let lit = a;
	lit.lights.enabled = true;
	assert gapOf(lit).startsWith("lights");
}

test "size, colour and turbulence's influence over lifetime run on the GPU while their curves fit the GPU table" {
	let a = torch();
	a.turbulence.influence = curveOf(0.1, { keys: [key(0.25, 0.0), key(1.0, 1.0)] });
	a.colorOverLifetime.enabled = true;
	a.sizeOverLifetime.enabled = true;
	a.sizeOverLifetime.x = curveOf(1.0, { keys: [key(0.0, 0.0), key(0.5, 1.0), key(1.0, 0.0)] });
	a.main.startSize3D = true;
	a.forceOverLifetime.enabled = true;
	a.forceOverLifetime.space = SimulationSpace.World;
	a.forceOverLifetime.y = constantCurve(2.4);
	assert gapOf(a) == "";
	a.forceOverLifetime.randomized = true;
	assert gapOf(a) == "";
	let long: AnimationCurve = { keys: [] };
	for (let k = 0; k < 80; k++) { long.keys.push(key((k as float32) / 79.0, (k % 2) as float32)); }
	a.sizeOverLifetime.x = curveOf(1.0, long);
	assert gapOf(a).startsWith("the curves the GPU runs need ");
}

test "start values over the cycle run on the GPU while they fit its table" {
	let a = torch();
	const ramp: AnimationCurve = { keys: [key(0.0, 0.2), key(1.0, 1.0)] };
	a.main.startLifetime = twoCurves(2.0, ramp, ramp);
	a.main.startSpeed = twoConstants(0.5, 3.0);
	a.main.startSize3D = true;
	a.main.startSizeY = curveOf(1.0, ramp);
	a.main.startColor = { ...a.main.startColor, mode: GradientKind.TwoColors };
	assert gapOf(a) == "";
	a.main.startRotationZ = twoConstants(0.0, 3.0);
	a.main.startRotation3D = true;
	assert gapOf(a) == "";
	let long: AnimationCurve = { keys: [] };
	for (let k = 0; k < 80; k++) { long.keys.push(key((k as float32) / 79.0, 1.0)); }
	a.main.startSpeed = curveOf(1.0, long);
	assert gapOf(a).startsWith("the curves the GPU runs need ");
}

test "create records the choice: the CPU under Auto with no device, Gpu refused without compute" {
	let a = torch();
	const auto = ParticleSystem.create(a, 1);
	assert auto.ok && auto.value.simTarget == SimTarget.Cpu;
	a.simTarget = SimTarget.Gpu;
	const gpu = ParticleSystem.create(a, 1);
	assert !gpu.ok && gpu.error == ParticleSystemError.GpuTargetWithoutCompute;
	a.simTarget = SimTarget.Cpu;
	const cpu = ParticleSystem.create(a, 1);
	assert cpu.ok && cpu.value.simTarget == SimTarget.Cpu;
}
