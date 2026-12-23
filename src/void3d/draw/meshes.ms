import {
	makeVertexBuffer,
	makeIndexBuffer,
	makeIndexBuffer32,
	makeStreamBuffer,
	updateBuffer,
	destroyBuffer,
} from "../gpu3d";
import { contextGeneration, frameIndex } from "../../gpu/door";
import { MeshData } from "../meshData";
import {
	GpuMesh,
	isIndexed,
	elementCount,
	meshFor,
	EXTERNAL_GENERATION,
	isStale,
	drawsNothing,
	isStream,
} from "./gpuMesh";
import { MeshId, issuedMesh, hasMesh } from "./handles";
import { DrawContext, VertexStorage, stopOnClosedContext } from "./context";
import { newMesh, freeMesh } from "./meshHolders";
import { remakeStream, uploadKeptRows } from "./streams";
import { doomBuffersOf } from "./doomed";

export function logicalElementCount(this context: DrawContext, index: int32): int32 {
	if (context.meshData[index].vertexCount() == 0) {
		return context.meshes[index].elementCount();
	}
	return context.meshData[index].isIndexed() ? context.meshData[index].indexCount() :
		context.meshData[index].vertexCount();
}

export enum MeshWriteError {
	StaleMesh,
	ForeignMesh,
	NotDynamic,
	Shape,
	BufferRefused,
	WrittenThisFrame,
}

export enum MeshUploadError {
	EmptyMesh,
	VertexBufferRefused,
	IndexBufferRefused,
	Unrebuildable,
	InvalidIndices,
}

// A mesh with no CPU data here. Whose buffers they are is the mesh's generation:
// EXTERNAL_GENERATION (fullscreen, billboards) keeps them the caller's, never rebuilt and never
// destroyed here; any other makes them the context's, which dooms them when the mesh is freed and
// remakes them after a context loss. Only a stream can be remade from nothing, so any other mesh
// that is not the caller's is refused, and so is one that names buffers made in no context.
export function addMesh(context: DrawContext, mesh: GpuMesh): Result<MeshId, MeshUploadError> {
	if (context.closed) { stopOnClosedContext("addMesh"); }
	if (mesh.generation != EXTERNAL_GENERATION && !mesh.isStream()) {
		return Result.err(MeshUploadError.Unrebuildable);
	}
	const buffers: boolean =
		mesh.vertexBuffer != 0 || mesh.indexBuffer != 0 || mesh.instanceBuffer != 0;
	if (mesh.generation == 0 && buffers) { return Result.err(MeshUploadError.Unrebuildable); }
	return Result.ok(newMesh(context, mesh, MeshData.empty()));
}

// Makes the buffers for mesh `index` from its CPU data and points the GpuMesh at them. The
// buffers it replaces are doomed (doomBuffersOf), so a live mesh uploaded again leaks nothing and
// one whose context was lost drops them at the next beginFrame.
//
// A buffer the driver refuses comes back as handle 0. That must not reach `meshFor`: whether a
// GpuMesh is indexed is read off `indexBuffer`, so an indexed mesh whose index buffer was
// refused would silently become a non-indexed draw over an indexed vertex array — 194 wrong
// triangles instead of 292 right ones, with no diagnostic. The mesh is emptied instead.
function uploadMesh(context: DrawContext, index: int32): Result<int32, MeshUploadError> {
	doomBuffersOf(context, context.meshes[index]);
	if (!context.meshData[index].validIndices()) {
		context.meshes[index] = context.meshes[index].drawsNothing();
		return Result.err(MeshUploadError.InvalidIndices);
	}
	// sokol validates a buffer's size > 0 and panics rather than returning an invalid id, so an
	// empty mesh must never reach the driver.
	if (context.meshData[index].vertexCount() == 0) {
		context.meshes[index] = context.meshes[index].drawsNothing();
		return Result.err(MeshUploadError.EmptyMesh);
	}
	const dynamic: boolean = context.meshStorage[index] != VertexStorage.Immutable;
	const vertexBuffer: uint32 = dynamic
		? makeStreamBuffer(context.meshData[index].vertices.length as int32)
		: makeVertexBuffer(context.meshData[index].vertices);
	if (dynamic) { context.meshStorage[index] = VertexStorage.Pending; }
	let indexBuffer: uint32 = 0;
	if (context.meshData[index].isIndexed()) {
		if (context.meshData[index].wideIndices !== null) {
			indexBuffer = makeIndexBuffer32(context.meshData[index].wideIndices);
		} else {
			indexBuffer = makeIndexBuffer(context.meshData[index].indices);
		}
	}
	if (vertexBuffer == 0) {
		if (indexBuffer != 0) { destroyBuffer(indexBuffer); }
		context.meshes[index] = context.meshes[index].drawsNothing();
		return Result.err(MeshUploadError.VertexBufferRefused);
	}
	if (context.meshData[index].isIndexed() && indexBuffer == 0) {
		destroyBuffer(vertexBuffer);
		context.meshes[index] = context.meshes[index].drawsNothing();
		return Result.err(MeshUploadError.IndexBufferRefused);
	}
	context.meshes[index] = context.meshData[index].meshFor(
		vertexBuffer,
		indexBuffer,
		contextGeneration(),
	);
	return Result.ok(index);
}

// Takes a copy of `data`, since storing a MeshData in the table copies its two Vec (CODE-STYLE
// §5), and uploads it. A refused upload frees the slot: the caller gets no id to release it with.
export function addMeshData(
	context: DrawContext,
	data: MeshData,
): Result<MeshId, MeshUploadError> {
	if (context.closed) { stopOnClosedContext("addMeshData"); }
	if (!data.validIndexStorage()) { return Result.err(MeshUploadError.InvalidIndices); }
	const id: MeshId = newMesh(context, data.meshFor(0, 0, 0), data);
	const uploaded: Result<int32, MeshUploadError> = uploadMesh(context, id.index);
	if (!uploaded.ok) {
		freeMesh(context, id.index);
		return Result.err(uploaded.error);
	}
	return Result.ok(id);
}

// A mesh whose vertices an app rewrites after the upload (morph targets). The buffer is made
// empty and filled by the first `uploadDirtyMeshes`, because a dynamic sokol buffer takes no
// initial data and one update per frame; until then the mesh is Pending and refuses to draw.
// A lost context remakes it the same way, from the current CPU data.
export function addDynamicMeshData(
	context: DrawContext,
	data: MeshData,
): Result<MeshId, MeshUploadError> {
	if (context.closed) { stopOnClosedContext("addDynamicMeshData"); }
	if (!data.validIndexStorage()) { return Result.err(MeshUploadError.InvalidIndices); }
	const id: MeshId = newMesh(context, data.meshFor(0, 0, 0), data);
	context.meshStorage[id.index] = VertexStorage.Pending;
	const uploaded: Result<int32, MeshUploadError> = uploadMesh(context, id.index);
	if (!uploaded.ok) {
		freeMesh(context, id.index);
		return Result.err(uploaded.error);
	}
	return Result.ok(id);
}

// The CPU half of a dynamic mesh's update: the mesh keeps `source`'s vertices and bounds, so
// bounds, picking, culling and a context rebuild all read what the next upload writes. The
// indices and the vertex format cannot change.
export function setMeshVertices(
	context: DrawContext,
	id: MeshId,
	source: Readonly<MeshData>,
): Result<int32, MeshWriteError> {
	if (context.closed) { stopOnClosedContext("setMeshVertices"); }
	if (!context.hasMesh(id)) {
		return Result.err(
			context.issuedMesh(id) ? MeshWriteError.StaleMesh : MeshWriteError.ForeignMesh,
		);
	}
	const index: int32 = id.index;
	if (context.meshStorage[index] == VertexStorage.Immutable) {
		return Result.err(MeshWriteError.NotDynamic);
	}
	if (context.meshData[index].vertices.length != source.vertices.length ||
		context.meshData[index].indexCount() != source.indexCount() ||
		context.meshData[index].hasUvs != source.hasUvs ||
		context.meshData[index].hasTangents != source.hasTangents ||
		context.meshData[index].hasUvB != source.hasUvB ||
		context.meshData[index].hasSkin != source.hasSkin) {
		return Result.err(MeshWriteError.Shape);
	}
	for (let i = 0; i < source.vertices.length; i++) {
		context.meshData[index].vertices[i] = source.vertices[i];
	}
	context.meshData[index].bounds = source.bounds;
	context.meshStorage[index] = VertexStorage.Pending;
	return Result.ok(source.vertexCount());
}

// The GPU half: writes every Pending mesh's vertices into its buffer and answers how many;
// renderer.ms beginFrame calls it after the scene refresh and before the first pass.
export function uploadDirtyMeshes(context: DrawContext): Result<int32, MeshWriteError> {
	if (context.closed) { stopOnClosedContext("uploadDirtyMeshes"); }
	let written: int32 = 0;
	for (let i = 0; i < (context.meshes.length as int32); i++) {
		if (context.meshHolders[i] == 0 || context.meshStorage[i] != VertexStorage.Pending) {
			continue;
		}
		if (context.meshes[i].isStream()) {
			if (context.meshes[i].isStale(contextGeneration()) && !remakeStream(context, i).ok) {
				return Result.err(MeshWriteError.BufferRefused);
			}
			if (!uploadKeptRows(context, i)) { return Result.err(MeshWriteError.BufferRefused); }
			written = written + 1;
			continue;
		}
		if (context.meshes[i].isStale(contextGeneration())) {
			if (!uploadMesh(context, i).ok) { return Result.err(MeshWriteError.BufferRefused); }
		}
		const frame: uint32 = frameIndex();
		if (context.meshes[i].writtenFrame == frame) {
			return Result.err(MeshWriteError.WrittenThisFrame);
		}
		if (!updateBuffer(context.meshes[i].vertexBuffer, context.meshData[i].vertices)) {
			return Result.err(MeshWriteError.BufferRefused);
		}
		context.meshes[i].writtenFrame = frame;
		context.meshStorage[i] = VertexStorage.Dynamic;
		written = written + 1;
	}
	return Result.ok(written);
}

// How many meshes would come back on their own after a context loss.
export function rebuildableMeshes(this context: DrawContext): int32 {
	let count: int32 = 0;
	for (let i = 0; i < (context.meshes.length as int32); i++) {
		if (context.meshData[i].vertexCount() > 0) { count = count + 1; }
	}
	return count;
}

// How many meshes hold handles from an older GPU context, and re-uploading them: one walk,
// because a counting loop and a working loop that must agree is a defect that only bites when
// they drift.
function sweepStaleMeshes(context: DrawContext, generation: int32, upload: boolean): int32 {
	let count: int32 = 0;
	for (let i = 0; i < (context.meshes.length as int32); i++) {
		if (context.meshHolders[i] == 0 || !context.meshes[i].isStale(generation)) { continue; }
		if (!upload) {
			count = count + 1;
			continue;
		}
		if (context.meshes[i].isStream()) {
			if (remakeStream(context, i).ok) { count = count + 1; }
			continue;
		}
		if (uploadMesh(context, i).ok) { count = count + 1; }
	}
	return count;
}

export function staleMeshes(context: DrawContext, generation: int32): int32 {
	return sweepStaleMeshes(context, generation, false);
}

// Re-uploads every mesh whose handles are from an older GPU context, and answers how many came
// back. Called from the core's beginFrame on the frame that sees a new contextGeneration; a
// mesh uploaded on this generation already (addMeshData, the common case) is left alone. A
// mesh the driver refuses is left empty and stale, so it is retried on the next rebuild and is
// not counted here. Nothing on this path allocates: a MeshData parameter is passed by pointer,
// not copied, because the struct is over 24 bytes (CODE-STYLE §5, measured on 0.2.53).
export function rebuildMeshes(context: DrawContext): int32 {
	if (context.closed) { stopOnClosedContext("rebuildMeshes"); }
	return sweepStaleMeshes(context, contextGeneration(), true);
}
