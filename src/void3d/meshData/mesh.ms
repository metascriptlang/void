import { Bounds3D } from "../bounds";

// position(3) + normal(3) + rgba(4), the `Lit` vertex layout in vertexLayouts.ms.
export const LIT_VERTEX_STRIDE: int32 = 10;
export const LIT_TEXTURED_VERTEX_STRIDE: int32 = 12;
// LitTextured, then glTF's TANGENT: xyz, and in w the sign the bitangent cross(normal, tangent)
// takes; the `LitTexturedTangent` layout a normal-mapped key reads.
export const LIT_TEXTURED_TANGENT_VERTEX_STRIDE: int32 = 16;

export const MAX_MESH_VERTICES: int32 = 0x7fffffff;

export struct Rgba {
	red: float32;
	green: float32;
	blue: float32;
	alpha: float32;
}

// h3d.prim.UV.
export struct Uv {
	u: float32;
	v: float32;
}

export struct MeshData {
	vertices: Vec<float32>;
	indices: Vec<uint16>;
	wideIndices: Vec<uint32> | null;
	bounds: Bounds3D;
	hasUvs: boolean;
	hasTangents: boolean;
	hasUvB: boolean;
	hasSkin: boolean;
}

export enum MeshError {
	TooManyVertices,
	IndexOutOfRange,
	UvMismatch,
	TangentsAdded,
	TangentCount,
	SkinAdded,
	SkinCount,
	SkinJoint,
	SkinWeight,
	DrawRange,
	IndexStorage,
	SphereParameters,
	UnindexedAppend,
	CylinderParameters,
	DiscParameters,
	CapsuleParameters,
	GridParameters,
	GeoSphereParameters,
	VertexStorage,
	TranslationOffset,
	PositionRange,
	UvScaleParameters,
	UvRange,
	ScaleParameters,
	UvBAdded,
	UvBCount,
	TransformParameters,
	TorusParameters,
	SimplifyParameters,
}

export function empty(this typeof MeshData): MeshData {
	return {
		vertices: [],
		indices: [],
		bounds: Bounds3D.empty(),
		hasUvs: false,
		hasTangents: false,
		hasUvB: false,
		hasSkin: false,
	};
}

export function copy(this data: Readonly<MeshData>): MeshData {
	const wide = data.wideIndices;
	return {
		...data,
		vertices: [...data.vertices],
		indices: [...data.indices],
		wideIndices: wide === null ? null : [...wide],
	};
}

export function withUvs(this typeof MeshData): MeshData {
	return { ...MeshData.empty(), hasUvs: true };
}

@inline export function stride(this data: Readonly<MeshData>): int32 {
	const base: int32 = data.hasTangents ? LIT_TEXTURED_TANGENT_VERTEX_STRIDE :
		(data.hasUvs ? LIT_TEXTURED_VERTEX_STRIDE : LIT_VERTEX_STRIDE);
	return base + (data.hasUvB ? 2 : 0) + (data.hasSkin ? 8 : 0);
}

@inline export function vertexCount(this data: Readonly<MeshData>): int32 {
	return (data.vertices.length as int32) / data.stride();
}

@inline export function validIndexStorage(this data: Readonly<MeshData>): boolean {
	return data.indices.length <= 0x7fffffff &&
		(data.wideIndices === null ||
			(data.indices.length == 0 && data.wideIndices.length <= 0x7fffffff));
}

@inline export function indexCount(this data: Readonly<MeshData>): int32 {
	if (!data.validIndexStorage()) {
		console.log("void3d: MeshData has mixed or oversized index storage");
		unreachable;
	}
	if (data.wideIndices !== null) { return data.wideIndices.length as int32; }
	return data.indices.length as int32;
}

@inline export function validVertexStorage(this data: Readonly<MeshData>): boolean {
	return data.vertices.length <= MAX_MESH_VERTICES && data.vertices.length % data.stride() == 0;
}

export function validIndices(this data: Readonly<MeshData>): boolean {
	if (!data.validIndexStorage() || !data.validVertexStorage()) { return false; }
	const count: uint32 = data.vertexCount() as uint32;
	for (let i = 0; i < data.indexCount(); i++) {
		const index: uint32 = data.indexAt(i);
		if (index >= count || (data.wideIndices === null && index == 65535)) { return false; }
	}
	return true;
}

@inline export function indexAt(this data: Readonly<MeshData>, index: int32): uint32 {
	if (data.wideIndices !== null) { return data.wideIndices[index]; }
	return data.indices[index] as uint32;
}

@inline export function cornerVertex(
	this data: Readonly<MeshData>,
	corner: int32,
	indexed: boolean,
): int32 {
	return indexed ? data.indexAt(corner) as int32 : corner;
}

@inline export function isIndexed(this data: Readonly<MeshData>): boolean {
	return data.indexCount() > 0;
}

// h3d.prim.Primitive.triCount: the index count when indexed, the vertex count otherwise.
@inline export function triangleCount(this data: Readonly<MeshData>): int32 {
	if (data.isIndexed()) { return data.indexCount() / 3; }
	return data.vertexCount() / 3;
}

@inline export function hasRoomFor(this data: Readonly<MeshData>, count: int32): boolean {
	const width: int32 = data.stride();
	return count >= 0 && data.vertices.length <= MAX_MESH_VERTICES &&
		count <= (MAX_MESH_VERTICES - data.vertices.length) / width;
}
