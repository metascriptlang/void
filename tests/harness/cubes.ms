import { Vec3, quatBetween, vec3 } from "../../src/math/math3d";
import { MeshData, Rgba, addQuad } from "../../src/void3d/meshData";
import { Transform3D } from "../../src/void3d/scene";
import { accepted } from "./accepted";

const GRID_SIDE: int32 = 3;

export function cubeMesh(half: float32, color: Rgba): MeshData {
	let data: MeshData = MeshData.empty();
	const axes: Vec<Vec3> = [
		vec3(1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0), vec3(0.0, 0.0, 1.0),
		vec3(-1.0, 0.0, 0.0), vec3(0.0, -1.0, 0.0), vec3(0.0, 0.0, -1.0),
	];
	for (const n of axes) {
		const u: Vec3 = n.y != 0.0 ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 1.0, 0.0);
		const v: Vec3 = n.cross(u);
		const c: Vec3 = n.scaled(half);
		const _face = accepted(addQuad(
			data, c - (u + v).scaled(half), c + (u - v).scaled(half),
			c + (u + v).scaled(half), c - (u - v).scaled(half), n, color,
		), "a face");
	}
	return data;
}

export function gridPlace(i: int32, shift: float32): Transform3D {
	const x: float32 = ((i % GRID_SIDE) - 1) as float32 * 1.6 + shift;
	const z: float32 = ((i / GRID_SIDE) - 1) as float32 * 1.6;
	const turn: Vec3 = vec3(1.0, (i as float32) * 0.3, 0.5).normalized();
	const scale: float32 = 0.6 + (i as float32) * 0.05;
	return {
		position: vec3(x, 0.0, z), rotation: quatBetween(vec3(0.0, 1.0, 0.0), turn),
		scale: vec3(scale, scale, scale),
	};
}
