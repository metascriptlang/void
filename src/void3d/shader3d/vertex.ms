import {
	Mat4x4f,
	Vec2f,
	Vec3f,
	Vec4f,
	builtin,
	cross,
	determinant,
	dot,
	feature,
	mat4x4f,
	transpose,
	upperLeft3x3,
	vec4f,
} from "../../shader/std";
import { LitKey, VertexBindings } from "./bindings";
import { VertexWorld } from "./phases";

export struct LitAttributes {
	position: Vec3f;
	normal: Vec3f;
	color: Vec4f;
	@feature(MORPHED) @builtin(vertexIndex) vertexIndex: uint32;
	@feature(SKINNED) skinJoints: Vec4f;
	@feature(SKINNED) skinWeights: Vec4f;
	instanceRow0: Vec4f;
	instanceRow1: Vec4f;
	instanceRow2: Vec4f;
	instanceColor: Vec4f;
}

export struct LitResidentAttributes {
	position: Vec3f;
	normal: Vec3f;
	color: Vec4f;
	rowSlot: uint32;
}

export struct TexturedAttributes {
	position: Vec3f;
	normal: Vec3f;
	uv: Vec2f;
	color: Vec4f;
	@feature(NORMAL_MAP) tangent: Vec4f;
	@feature(OCCLUSION_UV_B) uvB: Vec2f;
	@feature(MORPHED) @builtin(vertexIndex) vertexIndex: uint32;
	@feature(SKINNED) skinJoints: Vec4f;
	@feature(SKINNED) skinWeights: Vec4f;
	instanceRow0: Vec4f;
	instanceRow1: Vec4f;
	instanceRow2: Vec4f;
	instanceColor: Vec4f;
}

function skinRow(b: VertexBindings, joints: Vec4f, weights: Vec4f, column: int32): Vec4f {
	return b.skinParams.skinRows[(joints.x as int32) * 3 + column] * weights.x +
		b.skinParams.skinRows[(joints.y as int32) * 3 + column] * weights.y +
		b.skinParams.skinRows[(joints.z as int32) * 3 + column] * weights.z +
		b.skinParams.skinRows[(joints.w as int32) * 3 + column] * weights.w;
}

function jointStoredRow(
	b: VertexBindings, base: int32, joints: Vec4f, weights: Vec4f, column: int32,
): Vec4f {
	const x = b.jointRows[base + (joints.x as int32)];
	const y = b.jointRows[base + (joints.y as int32)];
	const z = b.jointRows[base + (joints.z as int32)];
	const w = b.jointRows[base + (joints.w as int32)];
	if (column == 0) {
		return x.row0 * weights.x + y.row0 * weights.y + z.row0 * weights.z + w.row0 * weights.w;
	}
	if (column == 1) {
		return x.row1 * weights.x + y.row1 * weights.y + z.row1 * weights.z + w.row1 * weights.w;
	}
	return x.row2 * weights.x + y.row2 * weights.y + z.row2 * weights.z + w.row2 * weights.w;
}

// A joint-storage instance carries its skin's first joint in the x of its row's first vec4, where
// a rigid instance carries its world matrix's first row.
export function skinWorld(
	b: VertexBindings, key: LitKey, row0: Vec4f, joints: Vec4f, weights: Vec4f,
): Mat4x4f {
	if (key.jointStorage) {
		const base = row0.x as int32;
		return transpose(mat4x4f(
			jointStoredRow(b, base, joints, weights, 0),
			jointStoredRow(b, base, joints, weights, 1),
			jointStoredRow(b, base, joints, weights, 2),
			vec4f(0.0, 0.0, 0.0, 1.0),
		));
	}
	return transpose(mat4x4f(
		skinRow(b, joints, weights, 0), skinRow(b, joints, weights, 1),
		skinRow(b, joints, weights, 2), vec4f(0.0, 0.0, 0.0, 1.0),
	));
}

// The vectors of a vertex a morph moves, each target's offset times its weight added before the
// skin (Bevy's mesh.wesl morph_vertex). A morphed instance names its descriptor in the x of its
// row's colour, which is white for every other instance of a node.
export struct MorphedVertex {
	position: Vec3f;
	normal: Vec3f;
	tangent: Vec3f;
}

export function morphVertex(
	b: VertexBindings, descriptor: float32, vertex: uint32, base: MorphedVertex,
): MorphedVertex {
	const named = b.morphDescriptors[descriptor as int32];
	let moved = base;
	let offsetRow: uint32 = named.firstOffset + vertex;
	const end: uint32 = named.firstWeight + named.targetCount;
	for (let at: uint32 = named.firstWeight; at < end; at++) {
		const weight = b.morphWeights[at].weight;
		if (weight != 0.0) {
			const offset = b.morphOffsets[offsetRow];
			moved.position = moved.position + offset.position.xyz * weight;
			moved.normal = moved.normal + offset.normal.xyz * weight;
			moved.tangent = moved.tangent + offset.tangent.xyz * weight;
		}
		offsetRow = offsetRow + named.vertexCount;
	}
	return moved;
}

export function instanceWorld(row0: Vec4f, row1: Vec4f, row2: Vec4f): Mat4x4f {
	return transpose(mat4x4f(
		row0, row1, row2, vec4f(0.0, 0.0, 0.0, 1.0),
	));
}

export function skinNormal(world: Mat4x4f, normal: Vec3f): Vec3f {
	const linear = upperLeft3x3(world);
	const a = cross(linear.columns[1], linear.columns[2]);
	const b = cross(linear.columns[2], linear.columns[0]);
	const c = cross(linear.columns[0], linear.columns[1]);
	const direction: float32 = dot(linear.columns[0], a) < 0.0 ? -1.0 : 1.0;
	return (a * normal.x + b * normal.y + c * normal.z) * direction;
}

export function placedIn(matrix: Mat4x4f, shape: MorphedVertex): VertexWorld {
	return {
		local: shape.position,
		position: (matrix * vec4f(shape.position, 1.0)).xyz,
		normal: skinNormal(matrix, shape.normal),
	};
}

// -1 for a world matrix that mirrors, whose tangent frame flips with it.
export function handednessOf(matrix: Mat4x4f): float32 {
	return determinant(upperLeft3x3(matrix)) < 0.0 ? -1.0 : 1.0;
}
