import { MAX_SKIN_PALETTE_JOINTS } from "../skinPalette";
import { MAX_MESH_VERTICES, MeshData, MeshError } from "./mesh";

// Appends a second uv set, two floats per vertex, after the tangent and before the skin: the
// `*UvB` layouts in vertexLayouts.ms, the attribute Bevy calls ATTRIBUTE_UV_1.
export function addUvB(
	ref data: MeshData,
	uvs: Readonly<Span<float32>>,
): Result<int32, MeshError> {
	if (data.hasSkin) { return Result.err(MeshError.SkinAdded); }
	if (!data.hasUvs) { return Result.err(MeshError.UvMismatch); }
	if (data.hasUvB) { return Result.err(MeshError.UvBAdded); }
	const count: int32 = data.vertexCount();
	const base: int32 = data.stride();
	if (count > MAX_MESH_VERTICES / (base + 2)) { return Result.err(MeshError.TooManyVertices); }
	if (data.vertices.length != count * base || uvs.length != count * 2) {
		return Result.err(MeshError.UvBCount);
	}
	for (const value of uvs) {
		if (!Number.isFinite(value)) { return Result.err(MeshError.UvRange); }
	}
	let packed: Vec<float32> = [];
	for (let vertex = 0; vertex < count; vertex++) {
		for (let field = 0; field < base; field++) {
			packed.push(data.vertices[vertex * base + field]);
		}
		packed.push(uvs[vertex * 2]);
		packed.push(uvs[vertex * 2 + 1]);
	}
	data.vertices = move packed;
	data.hasUvB = true;
	return Result.ok(count);
}

export function addSkinAttributes(
	ref data: MeshData,
	joints: Readonly<Span<int32>>,
	weights: Readonly<Span<float32>>,
): Result<int32, MeshError> {
	if (data.hasSkin) { return Result.err(MeshError.SkinAdded); }
	const count: int32 = data.vertexCount();
	const base: int32 = data.stride();
	if (count > MAX_MESH_VERTICES / (base + 8)) {
		return Result.err(MeshError.TooManyVertices);
	}
	if (count < 1 || data.vertices.length != count * base ||
		joints.length != count * 4 || weights.length != joints.length) {
		return Result.err(MeshError.SkinCount);
	}
	for (let vertex = 0; vertex < count; vertex++) {
		let total: float64 = 0.0;
		for (let slot = 0; slot < 4; slot++) {
			const at: int32 = vertex * 4 + slot;
			if (joints[at] < 0 || joints[at] >= MAX_SKIN_PALETTE_JOINTS) {
				return Result.err(MeshError.SkinJoint);
			}
			if (!Number.isFinite(weights[at]) || weights[at] < 0.0) {
				return Result.err(MeshError.SkinWeight);
			}
			total += weights[at] as float64;
		}
		if (!Number.isFinite(total) || Math.abs(total - 1.0) > 0.00001) {
			return Result.err(MeshError.SkinWeight);
		}
	}
	let packed: Vec<float32> = [];
	for (let vertex = 0; vertex < count; vertex++) {
		for (let field = 0; field < base; field++) {
			packed.push(data.vertices[vertex * base + field]);
		}
		for (let slot = 0; slot < 4; slot++) { packed.push(joints[vertex * 4 + slot] as float32); }
		for (let slot = 0; slot < 4; slot++) { packed.push(weights[vertex * 4 + slot]); }
	}
	data.vertices = move packed;
	data.hasSkin = true;
	return Result.ok(count);
}
