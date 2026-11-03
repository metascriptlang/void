// The cost of one pickNearest over a scene of many separate mesh nodes, with no window and no
// GPU: BENCH_PICK_COUNT boxes on a grid (default 10000), each its own pickable mesh node, a ray
// straight down onto one of them, BENCH_PICK_RUNS picks timed one by one and the median printed.

import { vec3 } from "../../src/math/math3d";
import { MeshData, Rgba, addBox } from "../../src/void3d/meshData";
import { Material, Phase } from "../../src/void3d/material";
import { RenderState } from "../../src/gpu/state";
import { Program } from "../../src/void3d/gpu3d";
import { Ray } from "../../src/void3d/ray";
import { Scene3D, Transform3D, addMeshNode, setPickable } from "../../src/void3d/scene";
import { pickNearest } from "../../src/void3d/pick";
import { DrawContext, GpuMesh, addMaterial } from "../../src/void3d/draw";
import { added, writeTables } from "../../src/test/drawHelpers";
import { positiveEnv } from "./frameTimeLog";

const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };
const SPACING: float32 = 3.0;

function median(ref samples: Vec<float64>): float64 {
	samples.sortBy((a: float64, b: float64): number => a - b);
	return samples[(samples.length as int32) / 2];
}

function main(): void {
	const count: int32 = positiveEnv("BENCH_PICK_COUNT", 10000);
	const runs: int32 = positiveEnv("BENCH_PICK_RUNS", 200);
	const context: DrawContext = DrawContext.withUniformCapacity(0);
	let box: MeshData = MeshData.empty();
	const _box: int32 = try addBox(box, {
		base: vec3(-0.5, -0.5, -0.5), size: vec3(1.0, 1.0, 1.0), yaw: 0.0, tilt: 0.0, color: WHITE,
	}) catch 0;
	const mesh = added(context, GpuMesh.fullscreen(0, box.indexCount()));
	const material = Material.plain(Program.Lit, RenderState.defaults(), Phase.Opaque);
	if (!addMaterial(context, material).ok) { unreachable; }
	writeTables(context, [box], [material]);
	const scene: Scene3D = Scene3D.create(context);
	setPickable(scene, scene.rootId(), true);
	const side: int32 = Math.ceil(Math.sqrt(count as float64)) as int32;
	for (let i = 0; i < count; i++) {
		const local: Transform3D = {
			...Transform3D.identity(),
			position: vec3(((i % side) as float32) * SPACING, 0.0, ((i / side) as int32 as float32) * SPACING),
		};
		const node = addMeshNode(scene, scene.rootId(), local, mesh, context.materialAt(0));
		if (!node.ok) { unreachable; }
	}
	const ray: Ray = { origin: vec3(SPACING, 10.0, SPACING), direction: vec3(0.0, -1.0, 0.0) };
	if (!pickNearest(scene, ray).ok) {
		console.log("benchPick: the ray hit nothing");
		unreachable;
	}
	let samples: Vec<float64> = [];
	for (let run = 0; run < runs; run++) {
		const t0: float64 = performance.now();
		const hit = pickNearest(scene, ray);
		const t1: float64 = performance.now();
		if (!hit.ok) { unreachable; }
		samples.push(t1 - t0);
	}
	console.log(`pick.nearest ${count} ${median(samples)} ms`);
}

main();
