import { stop } from "../stop";
import { MeshData } from "../meshData";
import { claim, vacate } from "../slots";
import { GpuMesh, VACANT_MESH } from "./gpuMesh";
import { MeshId, HandleError, issuedMesh, hasMesh, meshRefusal } from "./handles";
import { DrawContext, VertexStorage, requireOpen } from "./context";
import { doomBuffersOf } from "./doomed";
import { MeshTargets } from "./meshTargets";
import { MorphData } from "../morphGeometry";
import { offsetBoxes } from "../morphCover";
import { freeOffsets, storeOffsets } from "../morphStore";

// The caller holds the new mesh once.
export function newMesh(context: DrawContext, mesh: GpuMesh, data: MeshData): MeshId {
	const index: int32 = claim(context.meshSlots);
	if (index == (context.meshes.length as int32)) {
		context.meshes.push(mesh);
		context.meshData.push(data);
		context.meshHolders.push(1);
		context.meshPins.push(0);
		context.meshTally.push(0);
		context.meshStorage.push(VertexStorage.Immutable);
		context.meshTargets.push(null);
		context.streamRows.push([]);
		context.streamRevisions.push(0);
		context.streamOnGpu.push(false);
	} else {
		context.meshes[index] = mesh;
		context.meshData[index] = data;
		context.meshHolders[index] = 1;
		context.meshPins[index] = 0;
		context.meshTally[index] = 0;
		context.meshStorage[index] = VertexStorage.Immutable;
		context.streamRows[index] = [];
		context.streamRevisions[index] = 0;
		context.streamOnGpu[index] = false;
	}
	return {
		store: context.serial,
		index: index,
		generation: context.meshSlots.generations[index],
	};
}

// The targets of mesh `index` once stored. Null when no slab holds them, or when the mesh holds
// those of other morph data.
export function targetsOf(
	context: DrawContext, index: int32, data: Readonly<MorphData>, primitive: int32,
): MeshTargets | null {
	const held = context.meshTargets[index];
	if (held !== null) {
		return held.data === data && held.primitive == primitive ? held : null;
	}
	const stored = storeOffsets(context.morphs, data.primitives[primitive]);
	if (stored === null) { return null; }
	const targets: MeshTargets = {
		data, primitive, stored, boxes: offsetBoxes(data.primitives[primitive], data.targetCount),
	};
	context.meshTargets[index] = targets;
	return targets;
}

function dropTargets(context: DrawContext, index: int32): void {
	const held = context.meshTargets[index];
	if (held === null) { return; }
	freeOffsets(context.morphs, held.stored);
	context.meshTargets[index] = null;
}

export function freeMesh(context: DrawContext, index: int32): void {
	dropTargets(context, index);
	doomBuffersOf(context, context.meshes[index]);
	context.meshes[index] = VACANT_MESH;
	context.meshData[index] = MeshData.empty();
	context.meshHolders[index] = 0;
	context.meshStorage[index] = VertexStorage.Immutable;
	context.streamRows[index] = [];
	vacate(context.meshSlots, index);
}

// Another holder of `id`, as Heaps' `Primitive.incref`; answers how many hold it now.
export function retainMesh(context: DrawContext, id: MeshId): Result<int32, HandleError> {
	context.requireOpen("retainMesh");
	if (!context.hasMesh(id)) { return Result.err(context.meshRefusal(id)); }
	context.meshHolders[id.index] = context.meshHolders[id.index] + 1;
	return Result.ok(context.meshHolders[id.index]);
}

function letGoOfMesh(context: DrawContext, index: int32): int32 {
	const left: int32 = context.meshHolders[index] - 1;
	if (left > 0) {
		context.meshHolders[index] = left;
		return left;
	}
	freeMesh(context, index);
	return 0;
}

// One holder lets go, as `Primitive.decref`; at none the mesh is freed and `id` goes stale.
// Answers how many still hold it. A release that would take a pin is a caller releasing once
// too often, and is refused.
export function releaseMesh(context: DrawContext, id: MeshId): Result<int32, HandleError> {
	context.requireOpen("releaseMesh");
	if (!context.hasMesh(id)) { return Result.err(context.meshRefusal(id)); }
	if (context.meshHolders[id.index] == context.meshPins[id.index]) {
		return Result.err(HandleError.OnlyPinned);
	}
	return Result.ok(letGoOfMesh(context, id.index));
}

// A hold only its holder lets go (a mesh node's, a baked animation's), with unpinMesh.
export function pinMesh(context: DrawContext, id: MeshId): Result<int32, HandleError> {
	context.requireOpen("pinMesh");
	if (!context.hasMesh(id)) { return Result.err(context.meshRefusal(id)); }
	context.meshPins[id.index] = context.meshPins[id.index] + 1;
	context.meshHolders[id.index] = context.meshHolders[id.index] + 1;
	return Result.ok(context.meshHolders[id.index]);
}

export function unpinMesh(context: DrawContext, id: MeshId): Result<int32, HandleError> {
	context.requireOpen("unpinMesh");
	if (!context.hasMesh(id)) { return Result.err(context.meshRefusal(id)); }
	if (context.meshPins[id.index] == 0) { return Result.err(HandleError.NotPinned); }
	context.meshPins[id.index] = context.meshPins[id.index] - 1;
	return Result.ok(letGoOfMesh(context, id.index));
}

export function meshPinned(this context: DrawContext, id: MeshId): int32 {
	return context.hasMesh(id) ? context.meshPins[id.index] : 0;
}

// Counts one more holder about to unpin `id`, and answers whether its pins still cover every one
// counted since the last clearMeshTally. A freed id counts nothing: whoever pinned it let go.
// Linear where a pairwise count would be quadratic in the holders checked.
export function tallyMeshPin(context: DrawContext, id: MeshId): boolean {
	context.requireOpen("tallyMeshPin");
	if (!context.issuedMesh(id)) {
		stop("tallyMeshPin through a context that did not issue the mesh");
	}
	if (!context.hasMesh(id)) { return true; }
	context.meshTally[id.index] = context.meshTally[id.index] + 1;
	return context.meshTally[id.index] <= context.meshPins[id.index];
}

export function clearMeshTally(context: DrawContext, id: MeshId): void {
	context.requireOpen("clearMeshTally");
	if (context.hasMesh(id)) { context.meshTally[id.index] = 0; }
}
