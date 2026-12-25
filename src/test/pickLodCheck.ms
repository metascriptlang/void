import { Vec3, vec3 } from "../math/math3d";
import { MeshData, Rgba, addVertex, addTriangle } from "../void3d/meshData";
import { Material, Phase } from "../void3d/material";
import { RenderState, Face } from "../gpu/state";
import { Program } from "../void3d/gpu3d";
import { Ray } from "../void3d/ray";
import {
	Scene3D, NodeId3D, Transform3D, addLodMeshNode, setForcedLod, setPickable,
} from "../void3d/scene";
import { PickHit, PickError, pickNearest } from "../void3d/pick";
import { approx } from "./helpers";
import { added, writeTables } from "./drawHelpers";
import { DrawContext, MeshId, GpuMesh, addMaterial } from "../void3d/draw";
import { MeshLod, MeshLodRanges } from "../void3d/meshLod";
import { NO_BUFFER } from "../gpu/handles";

const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };

function down(x: float32): Ray {
	return { origin: vec3(x, 10.0, 0.0), direction: vec3(0.0, -1.0, 0.0) };
}

function unculled(): Material {
	return Material.plain(
		Program.Lit, RenderState.defaults().withCulling(Face.None), Phase.Opaque,
	);
}

function flatTriangle(ref data: MeshData, left: float32, right: float32, height: float32): void {
	const up: Vec3 = vec3(0.0, 1.0, 0.0);
	const a: int32 = try addVertex(data, vec3(left, height, -1.0), up, WHITE) catch 0;
	const b: int32 = try addVertex(data, vec3(right, height, -1.0), up, WHITE) catch 0;
	const c: int32 = try addVertex(data, vec3(left, height, 1.0), up, WHITE) catch 0;
	const _t: int32 = try addTriangle(data, a, b, c) catch 0;
}

struct LodScene {
	scene: Scene3D;
	node: NodeId3D;
	meshes: Vec<MeshData>;
}

// Level 0 spans x 0..1 at y = 0; level 1 sits above it at y = 0.5 and spans x -2..3.
function coarseLevelAbove(): LodScene {
	const context: DrawContext = DrawContext.withUniformCapacity(0);
	const _mesh: MeshId = added(context, GpuMesh.fullscreen(NO_BUFFER, 6));
	if (!addMaterial(context, unculled()).ok) { unreachable; }
	const scene: Scene3D = Scene3D.create(context);
	const config = MeshLod.create(2, [0.5], 0.1);
	const ranges = MeshLodRanges.fromElementRanges(2, 1, 6,
		[{ base: 0, count: 3 }, { base: 3, count: 3 }]);
	if (!config.ok || !ranges.ok) { unreachable; }
	const node = addLodMeshNode(scene, scene.rootId(), Transform3D.identity(),
		context.meshAt(0), context.materialAt(0), config.value, ranges.value, 0);
	if (!node.ok) { unreachable; }
	setPickable(scene, node.value, true);
	let data: MeshData = MeshData.empty();
	flatTriangle(data, 0.0, 1.0, 0.0);
	flatTriangle(data, -2.0, 3.0, 0.5);
	return { scene: scene, node: node.value, meshes: [data] };
}

function pickIn(
	scene: Scene3D, meshes: Readonly<Span<MeshData>>, ray: Ray,
): Result<PickHit, PickError> {
	writeTables(scene.context, meshes, [unculled()]);
	return pickNearest(scene, ray);
}

function picksLevelZeroOnly(built: LodScene): boolean {
	const own = pickIn(built.scene, built.meshes, down(0.25));
	const outside = pickIn(built.scene, built.meshes, down(-1.5));
	return own.ok && own.value.mesh.index == built.node.index &&
		approx(own.value.distance, 10.0) &&
		!outside.ok && outside.error == PickError.NothingHit;
}

test "a pick of a LOD mesh misses where only a coarser level sticks out past level 0" {
	assert picksLevelZeroOnly(coarseLevelAbove());
}

test "a forced coarser level leaves the pick on level 0" {
	const built = coarseLevelAbove();
	if (!setForcedLod(built.scene, built.node, 1).ok) { unreachable; }
	assert picksLevelZeroOnly(built);
}
