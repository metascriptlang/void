import { vec3 } from "../math/math3d";
import { DrawContext, MeshId, MeshUploadError, addMeshData } from "../void3d/draw";
import {
	MeshData, MeshError, Rgba, addBox, addGivenTangents, addQuad, addSkinAttributes,
	addTexturedVertex, addTriangle, addVertex,
} from "../void3d/meshData";

const WHITE: Rgba = { red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0 };

// A unit box standing on the origin: top at y = 1, sides at +-0.5.
export function unitBox(): MeshData {
	let data: MeshData = MeshData.empty();
	const _box: int32 = try addBox(data, {
		base: vec3(0.0, 0.0, 0.0),
		size: vec3(1.0, 1.0, 1.0),
		yaw: 0.0,
		tilt: 0.0,
		color: WHITE,
	}) catch -1;
	return data;
}

export function quad(context: DrawContext): MeshId {
	let data: MeshData = MeshData.empty();
	const built: Result<int32, MeshError> = addQuad(
		data, vec3(-1.0, -1.0, 0.0), vec3(1.0, -1.0, 0.0), vec3(1.0, 1.0, 0.0),
		vec3(-1.0, 1.0, 0.0), vec3(0.0, 0.0, 1.0), WHITE,
	);
	if (!built.ok) { unreachable; }
	const uploaded: Result<MeshId, MeshUploadError> = addMeshData(context, data);
	if (!uploaded.ok) { unreachable; }
	return uploaded.value;
}

// A triangle with no tangents or uvs at layout 0, with uvs at 1, with uvs and tangents at 2, and no
// index at encoding 0, a 16-bit one at 1, a 32-bit one at 2.
export function encodedTriangle(layout: int32, skinned: boolean, encoding: int32): MeshData {
	let data = layout == 0 ? MeshData.empty() : MeshData.withUvs();
	const color: Rgba = { red: 0.25, green: 0.5, blue: 0.75, alpha: 1.0 };
	for (let i = 0; i < 3; i++) {
		const point = vec3(i == 1 ? 1.0 : 0.0, i == 2 ? 1.0 : 0.0, 0.0);
		const added = layout == 0 ? addVertex(data, point, vec3(0, 0, 1), color) :
			addTexturedVertex(data, point, vec3(0, 0, 1), { u: 0.25, v: 0.75 }, color);
		if (!added.ok) { unreachable; }
	}
	if (layout == 2 && !addGivenTangents(data, [1.0, 0.0, 0.0, 1.0, 1.0, 0.0, 0.0, 1.0,
		1.0, 0.0, 0.0, 1.0]).ok) { unreachable; }
	if (skinned && !addSkinAttributes(data, [0, 0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0],
		[1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0]).ok) { unreachable; }
	if (encoding == 2) { data.wideIndices = []; }
	if (encoding > 0 && !addTriangle(data, 0, 1, 2).ok) { unreachable; }
	return move data;
}

export function triangle(): MeshData {
	let mesh = MeshData.empty();
	for (const point of [vec3(0, 0, 0), vec3(1, 0, 0), vec3(0, 1, 0)]) {
		const added = addVertex(
			mesh, point, vec3(0, 0, 1), { red: 1, green: 1, blue: 1, alpha: 1 },
		);
		if (!added.ok) { unreachable; }
	}
	if (!addTriangle(mesh, 0, 1, 2).ok) { unreachable; }
	return move mesh;
}
