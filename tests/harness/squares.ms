import { Vec3, vec3 } from "../../src/math/math3d";
import { MeshData, Rgba, addQuad, addTexturedQuad } from "../../src/void3d/meshData";
import { accepted } from "./accepted";

function addSquare(
	ref data: MeshData, a: Vec3, b: Vec3, c: Vec3, d: Vec3, normal: Vec3, color: Rgba,
): void {
	const _first = accepted(
		data.hasUvs ? addTexturedQuad(data, a, b, c, d, normal, color) :
			addQuad(data, a, b, c, d, normal, color),
		"a square",
	);
}

export function addFacingSquare(ref data: MeshData, half: float32, color: Rgba): void {
	addSquare(
		data, vec3(-half, -half, 0.0), vec3(half, -half, 0.0), vec3(half, half, 0.0),
		vec3(-half, half, 0.0), vec3(0.0, 0.0, 1.0), color,
	);
}

export function addFloorSquare(
	ref data: MeshData, half: float32, y: float32, color: Rgba,
): void {
	addSquare(
		data, vec3(-half, y, half), vec3(half, y, half), vec3(half, y, -half),
		vec3(-half, y, -half), vec3(0.0, 1.0, 0.0), color,
	);
}
