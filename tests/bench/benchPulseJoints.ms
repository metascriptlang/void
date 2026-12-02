// Cost per joint per frame of Pulse against AnimationClock + syncPose, one skinned glTF's clip
// baked at 30 frames a second and played by BENCH_PULSE_INSTANCES copies of its skeleton for
// BENCH_PULSE_TICKS ticks of 1/50 s (docs/TESTING.md "T4"). BENCH_PULSE_GLB names Fox.glb,
// BENCH_PULSE_CLIP the animation (2, Run). BENCH_PULSE_ARM is syncPose, pulse or pose: the two
// timed arms print pulseJoints.<arm>.nsPerJoint, pose prints the worst joint-local deviation
// between the two over BENCH_PULSE_TICKS ticks. CPU only: build with -d:voidDummy.

import { env } from "std/process";
import { readFileBytes } from "std/fs";
import { DrawContext } from "../../src/void3d/draw";
import { Scene3D } from "../../src/void3d/scene";
import { GltfData, GltfDiagnostic, loadGlbDetailed, describe } from "../../src/void3d/gltf";
import { VoidClock } from "../../src/motion/clock";
import { BakedClip, Skeleton, bakeClip, compareRuns, pulseInstances, skeletonOf, syncInstances } from "./pulseJointsRig";

const DT: float64 = 1.0 / 50.0;

function positiveEnv(name: string, fallback: int32): int32 {
	const text: string = env.get(name);
	if (text == "") { return fallback; }
	const value: int32 = parseInt(text) as int32;
	if (value <= 0) { console.log(`benchPulseJoints: ${name} must be positive, got ${text}`); unreachable; }
	return value;
}

function loadFox(): GltfData {
	const path: string = env.get("BENCH_PULSE_GLB");
	if (path == "") { console.log("benchPulseJoints: BENCH_PULSE_GLB must name Fox.glb"); unreachable; }
	const file = readFileBytes(path);
	if (!file.ok) { console.log(`benchPulseJoints: ${path} could not be read`); unreachable; }
	const bytes: Vec<uint8> = [...file.value];
	const data: Result<GltfData, GltfDiagnostic> = loadGlbDetailed(bytes, path);
	if (data.ok) { return data.value; }
	console.log(`benchPulseJoints: ${data.error.describe()}`);
	unreachable;
}

function main(): void {
	const instances: int32 = positiveEnv("BENCH_PULSE_INSTANCES", 500);
	const ticks: int32 = positiveEnv("BENCH_PULSE_TICKS", 200);
	const data: GltfData = loadFox();
	const sk: Skeleton = skeletonOf(data);
	const baked: BakedClip = bakeClip(data, sk, positiveEnv("BENCH_PULSE_CLIP", 3) - 1);
	const joints: int32 = baked.joints.length as int32;
	const arm: string = env.get("BENCH_PULSE_ARM");
	console.log(`pulseJoints.setup instances ${instances} ticks ${ticks} animatedJoints ${joints} frames ${baked.frames}`);
	const scene: Scene3D = Scene3D.create(DrawContext.withUniformCapacity(0));
	if (arm == "pose") {
		console.log(`pulseJoints.pose.deviation ${compareRuns(sk, baked, DT, ticks, 0)}`);
		console.log(`pulseJoints.pose.shiftedDeviation ${compareRuns(sk, baked, DT, ticks, 1)}`);
		return;
	}
	if (arm == "syncPose") {
		const set = syncInstances(scene, sk, baked, instances);
		for (let t = 0; t < ticks; t++) { for (const i of set) { i.step(DT); } }
		const started: float64 = performance.now();
		for (let t = 0; t < ticks; t++) { for (const i of set) { i.step(DT); } }
		const ns: float64 = (performance.now() - started) * 1e6;
		console.log(`pulseJoints.syncPose.nsPerJoint ${ns / ((ticks as float64) * (instances as float64) * (joints as float64))}`);
		return;
	}
	if (arm == "pulse") {
		const clock = new VoidClock();
		const set = pulseInstances(scene, sk, baked, clock, instances);
		for (let t = 0; t < ticks; t++) { clock.tick(DT); }
		const started: float64 = performance.now();
		for (let t = 0; t < ticks; t++) { clock.tick(DT); }
		const ns: float64 = (performance.now() - started) * 1e6;
		console.log(`pulseJoints.pulse.nsPerJoint ${ns / ((ticks as float64) * (instances as float64) * (joints as float64))}`);
		console.log(`pulseJoints.pulse.playersAlive ${set.length}`);
		return;
	}
	console.log(`benchPulseJoints: BENCH_PULSE_ARM must be syncPose, pulse or pose, got "${arm}"`);
	unreachable;
}

main();
