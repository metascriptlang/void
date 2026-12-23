// CPU-side geometry, in the role of h3d.prim.Polygon: the vertex and index arrays a mesh is
// built from, plus the bounds they span. It owns no GPU object and never touches the driver,
// so it is the thing a lost context is rebuilt from (draw.ms, rebuildMeshes) and the thing
// the headless tests can check.
//
// Heaps keeps points, normals, uvs and colors as four parallel arrays and interleaves them in
// `getCPUBuffer` at upload. Here the interleave is the storage: one `Vec<float32>` in the layout
// vertexLayouts.ms describes for it, `Lit` (position 3, normal 3, rgba 4) or, for a mesh that
// carries uvs, `LitTextured` (position 3, normal 3, uv 2, rgba 4: `getBufferFormat`'s order). The
// fixed programs read exactly those two, so four arrays would buy nothing.
//
// MeshData is a value struct holding owned `Vec`s, so **assigning it to a local copies its
// arrays**. Reach one through its table by index (`context.meshData[i].bounds`) or take it by
// `ref`; never `const data: MeshData = table[i]` (CODE-STYLE §5, the copy trap).

export {
	LIT_VERTEX_STRIDE, LIT_TEXTURED_VERTEX_STRIDE, LIT_TEXTURED_TANGENT_VERTEX_STRIDE,
	MAX_MESH_VERTICES, Rgba, Uv, MeshData, MeshError, empty, copy, withUvs, stride, vertexCount,
	validIndexStorage, indexCount, validIndices, indexAt, isIndexed, triangleCount, hasRoomFor,
} from "./meshData/mesh";
export {
	addVertex, addTexturedVertex, addTriangle, addQuad, addTexturedQuad,
} from "./meshData/append";
export { addUvB, addSkinAttributes } from "./meshData/attributes";
export { addTangents, addTangentsWithSources, addGivenTangents } from "./meshData/tangents";
export {
	duplicateVertices, recomputeNormals, recomputeBounds, translate, scaleUniform, scaleUvs,
	transform,
} from "./meshData/edits";
export { MeshRayHit, rayIntersection, rayIntersectionElements } from "./meshData/rayHit";
export {
	BOX_VERTICES, CUBE_VERTICES, Box, addBox, addTexturedCube, addUniformTexturedCube,
} from "./meshData/boxes";
export { addPlane, addGrid, addDisc } from "./meshData/planes";
export { addSphere, addGeoSphere } from "./meshData/spheres";
export { addCylinderTorso, addCylinderSides, addTorus } from "./meshData/cylinders";
export { addCapsuleX, addCapsuleY, addCapsuleZ } from "./meshData/capsules";
