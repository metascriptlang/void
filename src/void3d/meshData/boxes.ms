import { Vec3, vec3 } from "../../math/math3d";
import { cosf, sinf } from "../../math/scalar";
import { addQuad, addSpannedQuad } from "./append";
import { MeshData, MeshError, Rgba, Uv } from "./mesh";

// A box standing on its base, turned by `yaw` about Y and leaned by `tilt` about X, in the role
// of h3d.prim.Cube with the placement baked into the vertices. Keep the term order and
// `sinf`/`cosf`: `meshDataCheck.ms` pins the vertex floats to literals.
export const BOX_VERTICES: int32 = 20;

export struct Box {
	base: Vec3;
	size: Vec3;
	yaw: float32;
	tilt: float32;
	color: Rgba;
}

struct BoxFrame {
	base: Vec3;
	yawSin: float32;
	yawCos: float32;
	tiltSin: float32;
	tiltCos: float32;
}

function toWorld(this frame: BoxFrame, local: Vec3): Vec3 {
	const tiltedY: float32 = local.y * frame.tiltCos - local.z * frame.tiltSin;
	const tiltedZ: float32 = local.y * frame.tiltSin + local.z * frame.tiltCos;
	return {
		x: frame.base.x + local.x * frame.yawCos + tiltedZ * frame.yawSin,
		y: frame.base.y + tiltedY,
		z: frame.base.z - local.x * frame.yawSin + tiltedZ * frame.yawCos,
	};
}

function rotate(this frame: BoxFrame, direction: Vec3): Vec3 {
	const origin: Vec3 = vec3(0.0, 0.0, 0.0);
	const unplaced: BoxFrame = { ...frame, base: origin };
	return unplaced.toWorld(direction);
}

// Five quads: the top and the four sides. The underside is never seen from above the ground
// plane, and leaving it out is what the spike did — 20 vertices and 30 indices per box.
export function addBox(ref data: MeshData, box: Box): Result<int32, MeshError> {
	if (!data.hasRoomFor(BOX_VERTICES)) { return Result.err(MeshError.TooManyVertices); }
	const frame: BoxFrame = {
		base: box.base,
		yawSin: sinf(box.yaw),
		yawCos: cosf(box.yaw),
		tiltSin: sinf(box.tilt),
		tiltCos: cosf(box.tilt),
	};
	const half: float32 = 0.5;
	const halfX: float32 = box.size.x * half;
	const halfZ: float32 = box.size.z * half;
	const top: float32 = box.size.y;
	const leftBottomBack: Vec3 = frame.toWorld(vec3(-halfX, 0.0, -halfZ));
	const rightBottomBack: Vec3 = frame.toWorld(vec3(halfX, 0.0, -halfZ));
	const leftBottomFront: Vec3 = frame.toWorld(vec3(-halfX, 0.0, halfZ));
	const rightBottomFront: Vec3 = frame.toWorld(vec3(halfX, 0.0, halfZ));
	const leftTopBack: Vec3 = frame.toWorld(vec3(-halfX, top, -halfZ));
	const rightTopBack: Vec3 = frame.toWorld(vec3(halfX, top, -halfZ));
	const leftTopFront: Vec3 = frame.toWorld(vec3(-halfX, top, halfZ));
	const rightTopFront: Vec3 = frame.toWorld(vec3(halfX, top, halfZ));
	const color: Rgba = box.color;

	const first: int32 = try addQuad(
		data, leftTopBack, leftTopFront, rightTopFront, rightTopBack,
		frame.rotate(vec3(0.0, 1.0, 0.0)), color,
	);
	const _right: int32 = try addQuad(
		data, rightBottomBack, rightTopBack, rightTopFront, rightBottomFront,
		frame.rotate(vec3(1.0, 0.0, 0.0)), color,
	);
	const _left: int32 = try addQuad(
		data, leftBottomFront, leftTopFront, leftTopBack, leftBottomBack,
		frame.rotate(vec3(-1.0, 0.0, 0.0)), color,
	);
	const _front: int32 = try addQuad(
		data, leftBottomFront, rightBottomFront, rightTopFront, leftTopFront,
		frame.rotate(vec3(0.0, 0.0, 1.0)), color,
	);
	const _back: int32 = try addQuad(
		data, rightBottomBack, leftBottomBack, leftTopBack, rightTopBack,
		frame.rotate(vec3(0.0, 0.0, -1.0)), color,
	);
	return Result.ok(first);
}

export const CUBE_VERTICES: int32 = 24;

// h3d.prim.Cube with `addUVs`: every face takes the whole texture. Heaps' faces are upright in
// its Z-up frame; here the sides stand along +y and the top and bottom read from the front.
export function addTexturedCube(
	ref data: MeshData,
	size: Vec3,
	centered: boolean,
	color: Rgba,
): Result<int32, MeshError> {
	return addCube(data, size, centered, color, null);
}

// h3d.prim.Cube with `addUniformUVs`: each face spans `scale` uv units per world unit.
export function addUniformTexturedCube(
	ref data: MeshData,
	size: Vec3,
	centered: boolean,
	color: Rgba,
	scale: float32 = 1.0,
): Result<int32, MeshError> {
	if (!(scale > 0.0) || !Number.isFinite(scale)) {
		return Result.err(MeshError.UvScaleParameters);
	}
	const span: Vec3 = size.scaled(scale);
	if (!Number.isFinite(span.x) || !Number.isFinite(span.y) || !Number.isFinite(span.z)) {
		return Result.err(MeshError.UvRange);
	}
	return addCube(data, size, centered, color, scale);
}

function faceSpan(uvScale: float32 | null, width: float32, height: float32): Uv {
	if (uvScale === null) { return { u: 1.0, v: 1.0 }; }
	return { u: width * uvScale, v: height * uvScale };
}

function addCube(
	ref data: MeshData,
	size: Vec3,
	centered: boolean,
	color: Rgba,
	uvScale: float32 | null,
): Result<int32, MeshError> {
	if (!data.hasUvs) { return Result.err(MeshError.UvMismatch); }
	if (!data.hasRoomFor(CUBE_VERTICES)) { return Result.err(MeshError.TooManyVertices); }
	const low: Vec3 = centered ? size.scaled(-0.5) : vec3(0.0, 0.0, 0.0);
	const high: Vec3 = low + size;
	const leftBottomBack: Vec3 = vec3(low.x, low.y, low.z);
	const rightBottomBack: Vec3 = vec3(high.x, low.y, low.z);
	const leftTopBack: Vec3 = vec3(low.x, high.y, low.z);
	const rightTopBack: Vec3 = vec3(high.x, high.y, low.z);
	const leftBottomFront: Vec3 = vec3(low.x, low.y, high.z);
	const rightBottomFront: Vec3 = vec3(high.x, low.y, high.z);
	const leftTopFront: Vec3 = vec3(low.x, high.y, high.z);
	const rightTopFront: Vec3 = vec3(high.x, high.y, high.z);
	const facingZ: Uv = faceSpan(uvScale, size.x, size.y);
	const facingX: Uv = faceSpan(uvScale, size.z, size.y);
	const facingY: Uv = faceSpan(uvScale, size.x, size.z);
	const first: int32 = try addSpannedQuad(
		data, leftBottomFront, rightBottomFront, rightTopFront, leftTopFront,
		vec3(0.0, 0.0, 1.0), color, facingZ,
	);
	const _right: int32 = try addSpannedQuad(
		data, rightBottomFront, rightBottomBack, rightTopBack, rightTopFront,
		vec3(1.0, 0.0, 0.0), color, facingX,
	);
	const _back: int32 = try addSpannedQuad(
		data, rightBottomBack, leftBottomBack, leftTopBack, rightTopBack,
		vec3(0.0, 0.0, -1.0), color, facingZ,
	);
	const _left: int32 = try addSpannedQuad(
		data, leftBottomBack, leftBottomFront, leftTopFront, leftTopBack,
		vec3(-1.0, 0.0, 0.0), color, facingX,
	);
	const _top: int32 = try addSpannedQuad(
		data, leftTopFront, rightTopFront, rightTopBack, leftTopBack,
		vec3(0.0, 1.0, 0.0), color, facingY,
	);
	const _bottom: int32 = try addSpannedQuad(
		data, leftBottomBack, rightBottomBack, rightBottomFront, leftBottomFront,
		vec3(0.0, -1.0, 0.0), color, facingY,
	);
	return Result.ok(first);
}
