// Polygons over shared points, as OBJ and FBX write a mesh, turned into glTF primitives: cut into
// triangles as ufbx cuts them (ufbx_catch_triangulate_face, ufbx.c:32385-32470 of Godot @e7cfa294,
// with plain ear clipping for ufbx's search tree), and a vertex for each corner that differs.

export {
	ModelShape, ModelUvs, ModelMesh, UvPlace, PrimitiveLook, UV_AS_WRITTEN, modelMesh, faceCount,
} from "./modelMesh/mesh";
export { areaOf, triangulate } from "./modelMesh/triangulate";
export { Smoothing, smoothedNormals, pushUnit } from "./modelMesh/normals";
export { primitiveOf } from "./modelMesh/primitive";
