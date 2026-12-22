// Which target runs a system (src/particles/simTarget.ms): the forced targets are obeyed or
// refused by name, Auto reads compute, the asset's parts and the capacity threshold, and create
// records the choice, the CPU when no device is set up.

import { ParticleSystemAsset, ParticleSortMode, ShapeType, SimTarget, SimulationSpace } from "../particles/asset";
import { AnimationCurve, constantCurve, curveOf, key } from "../particles/curve";
import { ParticleSystem, ParticleSystemError } from "../particles/system";
import {
	GPU_SIM_MIN_CAPACITY, SimTargetError, SimTargetFacts, chooseSimTarget, gpuBlocksGap, gpuSimGap,
} from "../particles/simTarget";

function facts(asked: SimTarget, gap: string, compute: boolean, capacity: int32): SimTargetFacts {
	return { asked, gap, compute, autoGpu: true, capacity };
}

function chosen(f: SimTargetFacts): string {
	const r = chooseSimTarget(f);
	if (!r.ok) { return r.error == SimTargetError.GpuWithoutCompute ? "no compute" : "cannot run"; }
	return r.value == SimTarget.Gpu ? "gpu" : "cpu";
}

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

test "Auto stays on the CPU on a backend whose GPU target is unproven, and a forced Gpu still runs there" {
	const unproven = { ...facts(SimTarget.Auto, "", true, 1 << 20), autoGpu: false };
	assert chosen(unproven) == "cpu";
	assert chosen({ ...unproven, asked: SimTarget.Gpu }) == "gpu";
}

test "the gap names the first part the GPU blocks do not run" {
	let a = torch();
	assert gpuBlocksGap(a) == "" && gpuSimGap(a) == "";
	a.colorBySpeed.enabled = true;
	assert gpuBlocksGap(a) == "colorBySpeed";
	let emitting = torch();
	emitting.main.startDelay = constantCurve(0.5);
	emitting.main.simulationSpeed = 2.0;
	emitting.emission.rateOverDistance = constantCurve(3.0);
	emitting.emission.bursts = [{ time: 0.0, count: constantCurve(8.0), cycleCount: 1, repeatInterval: 0.01, probability: 1.0 }];
	emitting.shape = { ...emitting.shape, enabled: true, shapeType: ShapeType.Cone, radius: 0.5 };
	assert gpuBlocksGap(emitting) == "";
	emitting.shape.arcSpeed = curveOf(1.0, { keys: [key(0.0, 0.0), key(1.0, 1.0)] });
	assert gpuBlocksGap(emitting) == "shape.arcSpeed over a curve";
	let sorted = torch();
	sorted.renderer.sortMode = ParticleSortMode.Distance;
	assert gpuBlocksGap(sorted).startsWith("renderer.sortMode");
	let local = torch();
	local.main.simulationSpace = SimulationSpace.Local;
	assert gpuBlocksGap(local).startsWith("main.simulationSpace");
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
	assert gpuBlocksGap(a) == "";
	a.forceOverLifetime.randomized = true;
	assert gpuBlocksGap(a) == "forceOverLifetime.randomized";
	a.forceOverLifetime.randomized = false;
	a.forceOverLifetime.space = SimulationSpace.Local;
	assert gpuBlocksGap(a) == "forceOverLifetime in local space";
	a.forceOverLifetime.space = SimulationSpace.World;
	a.main.startSizeY = curveOf(1.0, { keys: [key(0.0, 0.0), key(1.0, 1.0)] });
	assert gpuBlocksGap(a) == "main.startSize other than constants";
	a.main.startSizeY = constantCurve(0.5);
	let long: AnimationCurve = { keys: [] };
	for (let k = 0; k < 80; k++) { long.keys.push(key((k as float32) / 79.0, (k % 2) as float32)); }
	a.sizeOverLifetime.x = curveOf(1.0, long);
	assert gpuBlocksGap(a).startsWith("the curves the GPU runs need ");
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
