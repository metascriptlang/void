import { Mat4 } from "../../math/math3d";
import { vertexLayoutOf, readsInstanceRows, VertexLayout } from "../gpu3d";
import { DrawContext } from "../draw/context";
import { MESH_INSTANCE_STRIDE } from "../draw/gpuMesh";
import { MaterialId } from "../draw/handles";
import { InstanceRun } from "../draw/item";
import { pinMesh, unpinMesh } from "../draw/meshHolders";
import { Bounds3D, addBounds, transformed } from "../bounds";
import { NodeKind, NodeId3D } from "./node";
import { Scene3D, kindRow } from "./state";
import { stop } from "../stop";
import { stopOnPinTaken } from "./pins";
import { markItemDirty } from "./changes";
import { placeMorph } from "./morphPath";

export enum InstanceError {
	StaleStream,
	ForeignStream,
	NotAStream,
	PastCapacity,
	RowlessProgram,
}

export function takesInstances(context: DrawContext, material: MaterialId): boolean {
	const key = context.materials[material.index].program;
	return !key.skinned && readsInstanceRows(vertexLayoutOf(key));
}

// MeshBatch's instanced draw: the node draws its mesh once per row of `run`, a MeshInstances
// stream (draw.ms addStreamMesh, writeStream) whose rows hold world matrices, and pins the stream
// until it lets go of the run. `null` draws the node at its own world again. The run's count is
// the caller's to keep within what it wrote to the stream. The node is culled as one, by the
// union of its mesh bounds at each row (Instanced.addInstanceBounds), unless it has a culling
// collider, and pick names the row it hit.
export function setMeshInstances(
	scene: Scene3D, id: NodeId3D, run: InstanceRun | null,
): Result<void, InstanceError> {
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "setMeshInstances");
	const context: DrawContext = scene.context;
	context.requireOpen("setMeshInstances");
	const row: int32 = scene.nodes[node].payload;
	if (run !== null) {
		if (scene.meshes[row].color !== null) {
			stop(`setMeshInstances on node ${node}, which setMeshColor gave a colour; ` +
				"the rows hold their own");
		}
		if (!context.hasMesh(run.stream)) {
			return Result.err(context.issuedMesh(run.stream) ?
				InstanceError.StaleStream : InstanceError.ForeignStream);
		}
		if (context.meshes[run.stream.index].layout != VertexLayout.MeshInstances) {
			return Result.err(InstanceError.NotAStream);
		}
		if (scene.meshes[row].skinGeometry !== null ||
			!takesInstances(context, scene.meshes[row].material)) {
			return Result.err(InstanceError.RowlessProgram);
		}
		const capacity: int32 = context.meshes[run.stream.index].instanceCapacity;
		if (run.first < 0 || run.count < 0 || run.first > capacity ||
			run.count > capacity - run.first) {
			return Result.err(InstanceError.PastCapacity);
		}
		if (!pinMesh(context, run.stream).ok) { unreachable; }
	}
	const shown = scene.meshes[row].instances;
	if (shown !== null && context.hasMesh(shown.stream)) {
		if (context.meshPinned(shown.stream) < 1) { stopOnPinTaken("setMeshInstances"); }
		if (!unpinMesh(context, shown.stream).ok) { unreachable; }
	}
	scene.meshes[row].instances = run;
	scene.meshes[row].instanceRevision = -1;
	const listed: int32 = scene.instancedNodes.indexOf(node) as int32;
	if (run === null && listed >= 0) { scene.instancedNodes.splice(listed, 1); }
	if (run !== null && listed < 0) { scene.instancedNodes.push(node); }
	placeMorph(scene, row);
	if (run !== null) { countInstances(scene, row); }
	scene.markItemDirty(node);
	return Result.ok(null);
}

// The mesh bounds at each row of the run, as Heaps' MeshBatch adds each emitted instance's.
function countInstances(scene: Scene3D, row: int32): void {
	const run = scene.meshes[row].instances;
	if (run === null) { return; }
	const context: DrawContext = scene.context;
	const local: Bounds3D = context.meshData[scene.meshes[row].mesh.index].bounds;
	const rows = context.streamRows[run.stream.index];
	let bounds: Bounds3D = Bounds3D.empty();
	const last: int32 = Math.min(run.first + run.count,
		(rows.length as int32) / MESH_INSTANCE_STRIDE) as int32;
	if (!local.isEmpty()) {
		for (let r = run.first; r < last; r++) {
			addBounds(bounds, local.transformed(rowMatrix(rows, r)));
		}
	}
	scene.meshes[row].instanceBounds = bounds;
	scene.meshes[row].instanceLocal = local;
	scene.meshes[row].instanceRevision = context.streamRevisions[run.stream.index];
}

// A MeshInstances row (draw.ms writeWorldRow) as the world matrix it holds.
export function rowMatrix(rows: Readonly<Span<float32>>, row: int32): Mat4 {
	const b: int32 = row * MESH_INSTANCE_STRIDE;
	return {
		m11: rows[b], m21: rows[b + 1], m31: rows[b + 2], m41: rows[b + 3],
		m12: rows[b + 4], m22: rows[b + 5], m32: rows[b + 6], m42: rows[b + 7],
		m13: rows[b + 8], m23: rows[b + 9], m33: rows[b + 10], m43: rows[b + 11],
		m14: 0.0, m24: 0.0, m34: 0.0, m44: 1.0,
	};
}

// A stream written, or a mesh whose bounds changed, since a node last counted its rows marks the
// node's item for a rewrite.
export function syncInstanceBounds(scene: Scene3D): void {
	for (const node of scene.instancedNodes) {
		const row: int32 = scene.nodes[node].payload;
		const run = scene.meshes[row].instances;
		if (run === null || !scene.context.hasMesh(run.stream)) { continue; }
		const local: Bounds3D = scene.context.meshData[scene.meshes[row].mesh.index].bounds;
		if (scene.context.streamRevisions[run.stream.index] == scene.meshes[row].instanceRevision &&
			local == scene.meshes[row].instanceLocal) {
			continue;
		}
		countInstances(scene, row);
		scene.markItemDirty(node);
	}
}
