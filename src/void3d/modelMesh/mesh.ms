// What a morph adds: xyz per point, and to the normals too when the file says.
export interface ModelShape {
	points: Vec<float32>;
	normals: Vec<float32>;
}

// Per corner with v up.
export interface ModelUvs {
	name: string;
	uvs: Vec<float32>;
}

export interface ModelMesh {
	// xyz per point.
	points: Vec<float32>;
	// The first corner of each face, then how many corners there are.
	faces: Vec<int32>;
	// The point of each corner.
	corners: Vec<int32>;
	// xyz per corner, unit length.
	normals: Vec<float32>;
	uvSets: ModelUvs[];
	// Linear rgba per corner, or none.
	colours: Vec<float32>;
	// Four per point, or none.
	joints: Vec<int32>;
	weights: Vec<float32>;
	shapes: ModelShape[];
}

export function modelMesh(): ModelMesh {
	return {
		points: [], faces: [0], corners: [], normals: [], uvSets: [], colours: [], joints: [],
		weights: [], shapes: [],
	};
}

export function faceCount(this mesh: ModelMesh): int32 { return (mesh.faces.length as int32) - 1; }

// A texture's place on a surface: u' = xx u + xy v + x, v' = yx u + yy v + y, with v up.
export struct UvPlace {
	xx: float64;
	xy: float64;
	yx: float64;
	yy: float64;
	x: float64;
	y: float64;
}

export const UV_AS_WRITTEN: UvPlace = { xx: 1.0, xy: 0.0, yx: 0.0, yy: 1.0, x: 0.0, y: 0.0 };

export struct PrimitiveLook {
	material: int32;
	place: UvPlace;
	secondPlace: UvPlace;
	// The material draws a texture, so a mesh without coordinates samples it at 0, as three.js
	// does.
	textured: boolean;
	// Which of the mesh's sets the first and the second coordinates are, the second -1 for none.
	uvSet: int32;
	secondUvSet: int32;
	tangents: boolean;
	// The mesh is drawn through its own reflection in the origin, so its triangles turn round.
	mirrored: boolean;
}
