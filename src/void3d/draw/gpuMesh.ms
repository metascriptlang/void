import { VertexLayout } from "../gpu3d";
import { MeshData } from "../meshData";
import { BILLBOARD_INSTANCE_STRIDE } from "../billboard";
import { IndexType } from "../../gpu/pipeline";
import { BufferId, NO_BUFFER } from "../../gpu/handles";

// GPU side of a mesh: buffer handles plus what sg_draw needs. `instanceBuffer` holds particle
// and billboard instances, 0 when not instanced; a quad layout has no vertex buffer, its
// programs make the corners from the vertex index, and its instances feed vertex buffer slot 0
// (bindItem). `indexBuffer` is 0 for a mesh drawn straight from its vertex buffer, and then
// `indexCount` is unread; when it is set the draw is indexed and takes `indexCount` elements.
// The CPU data a lost context rebuilds this from is the MeshData at the same index of
// `DrawContext.meshData` (addMeshData).
//
// `generation` is the GPU context these handles belong to, 0 for a mesh never uploaded here.
// It is what keeps rebuildMeshes from re-uploading a mesh that is already current — the first
// frame after create() is always a new context to the renderer, and without it every mesh
// would be uploaded twice and the first pair of buffers would leak.
export struct GpuMesh {
	layout: VertexLayout;
	vertexBuffer: BufferId;
	instanceBuffer: BufferId;
	indexBuffer: BufferId;
	index32: boolean;
	// The indexed indirect record a GPU-written stream is drawn with, 0 for every other mesh.
	drawRecord: BufferId;
	vertexCount: int32;
	indexCount: int32;
	instanceCount: int32;
	instanceCapacity: int32;
	generation: int32;
	// sokol's frame of the last write into a stream's buffer, 0 before one (frameIndex).
	writtenFrame: uint32;
}

export function isIndexed(this mesh: GpuMesh): boolean {
	return mesh.indexBuffer != NO_BUFFER;
}

export function indexType(this mesh: GpuMesh): IndexType {
	if (!mesh.isIndexed()) { return IndexType.None; }
	return mesh.index32 ? IndexType.Uint32 : IndexType.Uint16;
}

// What sg_draw counts: index elements when indexed, vertices otherwise.
export function elementCount(this mesh: GpuMesh): int32 {
	return mesh.isIndexed() ? mesh.indexCount : mesh.vertexCount;
}

function layoutOf(this data: MeshData): VertexLayout {
	if (data.hasUvB) {
		if (data.hasSkin) {
			return data.hasTangents
				? VertexLayout.SkinLitTexturedTangentUvB : VertexLayout.SkinLitTexturedUvB;
		}
		return data.hasTangents ? VertexLayout.LitTexturedTangentUvB : VertexLayout.LitTexturedUvB;
	}
	if (data.hasSkin) {
		if (data.hasTangents) { return VertexLayout.SkinLitTexturedTangent; }
		return data.hasUvs ? VertexLayout.SkinLitTextured : VertexLayout.SkinLit;
	}
	if (data.hasTangents) { return VertexLayout.LitTexturedTangent; }
	return data.hasUvs ? VertexLayout.LitTextured : VertexLayout.Lit;
}

// The GpuMesh that `data` describes once its buffers exist. Pure: what the counts and the
// indexed flag are is decided here, so the rebuild path can be checked without a GPU.
export function meshFor(
	this data: MeshData,
	vertexBuffer: BufferId,
	indexBuffer: BufferId,
	generation: int32,
): GpuMesh {
	return {
		layout: data.layoutOf(),
		vertexBuffer: vertexBuffer,
		instanceBuffer: NO_BUFFER,
		indexBuffer: data.isIndexed() ? indexBuffer : NO_BUFFER,
		index32: data.wideIndices !== null,
		vertexCount: data.vertexCount(),
		indexCount: data.indexCount(),
		instanceCount: 1,
		instanceCapacity: 0,
		generation: generation,
		writtenFrame: 0,
	};
}

// A mesh whose buffers the caller made and keeps: `EXTERNAL_GENERATION` says so on the mesh
// itself, which is what keeps `uploadMesh` away from it — an empty MeshData would zero its
// handles. Defaulting the rest here is what keeps the next field added to GpuMesh from being
// silently zero at a hand-written literal (docs/VOID3D.md, Compiler notes).
export const EXTERNAL_GENERATION: int32 = -1;

// The vertices a quad layout draws per instance: PARTICLE_CORNERS in shader3d.ms.
export const QUAD_VERTEX_COUNT: int32 = 6;
// The same corners with the two its triangles share named once, so a GPU shades four vertices a quad.
export const QUAD_INDICES: uint16[QUAD_VERTEX_COUNT] = [0, 1, 2, 0, 2, 5];

export function fullscreen(
	this typeof GpuMesh,
	vertexBuffer: BufferId,
	vertexCount: int32,
): GpuMesh {
	return {
		layout: VertexLayout.Fullscreen,
		vertexBuffer: vertexBuffer,
		instanceBuffer: NO_BUFFER,
		indexBuffer: NO_BUFFER,
		vertexCount: vertexCount,
		indexCount: 0,
		instanceCount: 1,
		instanceCapacity: 0,
		generation: EXTERNAL_GENERATION,
		writtenFrame: 0,
	};
}

function quadMesh(
	layout: VertexLayout,
	instanceBuffer: BufferId,
	instanceCount: int32,
	instanceCapacity: int32,
	generation: int32,
): GpuMesh {
	return {
		layout: layout,
		vertexBuffer: NO_BUFFER,
		instanceBuffer: instanceBuffer,
		indexBuffer: NO_BUFFER,
		vertexCount: QUAD_VERTEX_COUNT,
		indexCount: 0,
		instanceCount: instanceCount,
		instanceCapacity: instanceCapacity,
		generation: generation,
		writtenFrame: 0,
	};
}

export function billboards(
	this typeof GpuMesh,
	instanceBuffer: BufferId,
	instanceCount: int32,
): GpuMesh {
	return quadMesh(VertexLayout.Billboard, instanceBuffer, instanceCount, 0, EXTERNAL_GENERATION);
}

export function isQuadShaped(this mesh: GpuMesh): boolean {
	return mesh.vertexBuffer == NO_BUFFER && mesh.vertexCount == QUAD_VERTEX_COUNT &&
		(mesh.instanceBuffer != NO_BUFFER || mesh.instanceCount == 0);
}

export function hasNothingToDraw(this mesh: GpuMesh): boolean {
	return mesh.elementCount() == 0 || mesh.instanceCount == 0;
}

export function isStale(this mesh: GpuMesh, generation: int32): boolean {
	return mesh.generation != EXTERNAL_GENERATION && mesh.generation != generation;
}

// The same mesh with nothing to draw and no generation, so a refused upload draws nothing and
// stays stale for the next rebuild rather than drawing wrong triangles.
export function drawsNothing(this mesh: GpuMesh): GpuMesh {
	return {
		...mesh,
		vertexBuffer: NO_BUFFER,
		indexBuffer: NO_BUFFER,
		vertexCount: 0,
		indexCount: 0,
		generation: 0,
	};
}

export const STREAM_INSTANCE_STRIDE: int32 = 8;
const VISUAL_INSTANCE_STRIDE: int32 = 36;
// A mesh instance row: the world affine's three rows, then a straight RGBA colour the mesh's
// vertex colour is multiplied by (shader3d.ms instanceWorld).
export const MESH_INSTANCE_STRIDE: int32 = 16;

export function isStream(this mesh: GpuMesh): boolean {
	return mesh.instanceCapacity > 0;
}

export function streamStride(layout: VertexLayout): int32 {
	return match (layout) {
		VertexLayout.Particle => STREAM_INSTANCE_STRIDE,
		VertexLayout.ParticleVisual => VISUAL_INSTANCE_STRIDE,
		VertexLayout.MeshInstances => MESH_INSTANCE_STRIDE,
		VertexLayout.Billboard => BILLBOARD_INSTANCE_STRIDE,
		_ => { stopOnNoStream(layout); },
	};
}

function stopOnNoStream(layout: VertexLayout): never {
	console.error(`void3d: ${layout.toString()} is not a particle stream layout`);
	unreachable;
}

export function streamMesh(
	this typeof GpuMesh,
	capacity: int32,
	instanceBuffer: BufferId,
	generation: int32,
	layout: VertexLayout = VertexLayout.Particle,
): GpuMesh {
	const _stride = streamStride(layout);
	return quadMesh(layout, instanceBuffer, 0, capacity, generation);
}

export const VACANT_MESH: GpuMesh = {
	layout: VertexLayout.Lit,
	vertexBuffer: NO_BUFFER,
	instanceBuffer: NO_BUFFER,
	indexBuffer: NO_BUFFER,
	vertexCount: 0,
	indexCount: 0,
	instanceCount: 0,
	instanceCapacity: 0,
	generation: 0,
	writtenFrame: 0,
};
