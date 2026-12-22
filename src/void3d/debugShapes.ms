import { Mat4, Vec3, vec3 } from "../math/math3d";
import { Bounds3D } from "./bounds";
import { Sphere3D } from "./sphere";
import {
	Graphics3D,
	GraphicsError,
	lineStyle,
	lineTo,
	moveTo,
} from "./graphics3d";
import { NO_NODE_3D, NodeId3D, worldOf } from "./scene";
import { SkinPose } from "./skinPose";

export const DEBUG_SHAPE_COLOR: uint32 = 0xff0000;
export const DEBUG_SHAPE_SEGMENTS: int32 = 32;
export const ROOT_JOINT_COLOR: uint32 = 0x0000ff;
export const JOINT_COLOR: uint32 = 0xffff00;

export enum CirclePlane {
	XY,
	YZ,
	XZ,
}

export enum JointLinesError {
	PoseNotSynced,
	Skin,
	Lines,
}

function placed(
	center: Vec3,
	plane: CirclePlane,
	c: float64,
	s: float64,
): Vec3 {
	const x: float64 = center.x;
	const y: float64 = center.y;
	const z: float64 = center.z;
	return match (plane) {
		CirclePlane.XY => vec3(
			(x + c) as float32,
			(y + s) as float32,
			z as float32,
		),
		CirclePlane.YZ => vec3(
			x as float32,
			(y + c) as float32,
			(z + s) as float32,
		),
		CirclePlane.XZ => vec3(
			(x + c) as float32,
			y as float32,
			(z + s) as float32,
		),
	};
}

// Point i sits at angle (i + start) / (segments - 1) * PI * section, so a
// full circle (section 2) repeats its first point as its last.
function arc(
	ref graphics: Graphics3D,
	center: Vec3,
	plane: CirclePlane,
	radius: float64,
	segments: int32,
	section: float64,
	start: int32,
): Result<void, GraphicsError> {
	for (let i = 0; i < segments; i++) {
		const angle: float64 =
			(((i + start) as float64) / ((segments - 1) as float64)) *
			Math.PI *
			section;
		const point = placed(
			center,
			plane,
			Math.cos(angle) * radius,
			Math.sin(angle) * radius,
		);
		if (i == 0) {
			try moveTo(graphics, point.x, point.y, point.z);
		} else {
			try lineTo(graphics, point.x, point.y, point.z);
		}
	}
	return Result.ok(null);
}

function segment(
	ref graphics: Graphics3D,
	from: Vec3,
	to: Vec3,
): Result<void, GraphicsError> {
	try moveTo(graphics, from.x, from.y, from.z);
	return lineTo(graphics, to.x, to.y, to.z);
}

// The min-z face, the max-z face, then the three remaining verticals.
export function wireBox(
	ref graphics: Graphics3D,
	bounds: Bounds3D,
	color: uint32 = DEBUG_SHAPE_COLOR,
	thickness: float32 = 1,
): Result<void, GraphicsError> {
	const lo = bounds.min;
	const hi = bounds.max;
	try lineStyle(graphics, thickness, color);
	try moveTo(graphics, lo.x, lo.y, lo.z);
	try lineTo(graphics, hi.x, lo.y, lo.z);
	try lineTo(graphics, hi.x, hi.y, lo.z);
	try lineTo(graphics, lo.x, hi.y, lo.z);
	try lineTo(graphics, lo.x, lo.y, lo.z);
	try lineTo(graphics, lo.x, lo.y, hi.z);
	try lineTo(graphics, hi.x, lo.y, hi.z);
	try lineTo(graphics, hi.x, hi.y, hi.z);
	try lineTo(graphics, lo.x, hi.y, hi.z);
	try lineTo(graphics, lo.x, lo.y, hi.z);
	try segment(graphics, vec3(hi.x, lo.y, lo.z), vec3(hi.x, lo.y, hi.z));
	try segment(graphics, vec3(lo.x, hi.y, lo.z), vec3(lo.x, hi.y, hi.z));
	return segment(graphics, vec3(hi.x, hi.y, lo.z), vec3(hi.x, hi.y, hi.z));
}

export function wireSphere(
	ref graphics: Graphics3D,
	center: Vec3,
	radius: float32,
	color: uint32 = DEBUG_SHAPE_COLOR,
	segments: int32 = DEBUG_SHAPE_SEGMENTS,
): Result<void, GraphicsError> {
	if (segments < 2) {
		return Result.err(GraphicsError.Shape);
	}
	try lineStyle(graphics, 1, color);
	try arc(graphics, center, CirclePlane.XY, radius, segments, 2, 0);
	try arc(graphics, center, CirclePlane.YZ, radius, segments, 2, 0);
	return arc(graphics, center, CirclePlane.XZ, radius, segments, 2, 0);
}

export function sphereColliderLines(
	ref graphics: Graphics3D,
	sphere: Sphere3D,
	color: uint32 = DEBUG_SHAPE_COLOR,
): Result<void, GraphicsError> {
	return wireSphere(graphics, sphere.center, sphere.radius, color);
}

// Axis along X from -length / 2 to length / 2: four side lines, a ring at
// each end, then each cap as a half circle in XY and in XZ.
export function wireCapsule(
	ref graphics: Graphics3D,
	radius: float32,
	length: float32,
	color: uint32 = DEBUG_SHAPE_COLOR,
	segments: int32 = DEBUG_SHAPE_SEGMENTS,
): Result<void, GraphicsError> {
	if (segments < 2) {
		return Result.err(GraphicsError.Shape);
	}
	try lineStyle(graphics, 1, color);
	const half: float32 = ((length as float64) * 0.5) as float32;
	try segment(graphics, vec3(-half, radius, 0), vec3(half, radius, 0));
	try segment(graphics, vec3(-half, -radius, 0), vec3(half, -radius, 0));
	try segment(graphics, vec3(-half, 0, radius), vec3(half, 0, radius));
	try segment(graphics, vec3(-half, 0, -radius), vec3(half, 0, -radius));
	const front = vec3(half, 0, 0);
	const back = vec3(-half, 0, 0);
	const capStart: int32 = -segments >> 1;
	try arc(graphics, front, CirclePlane.YZ, radius, segments, 2, 0);
	try arc(graphics, back, CirclePlane.YZ, radius, segments, 2, 0);
	try arc(graphics, front, CirclePlane.XY, radius, segments, 1, capStart);
	try arc(graphics, back, CirclePlane.XY, radius, segments, 1, segments >> 1);
	try arc(graphics, front, CirclePlane.XZ, radius, segments, 1, capStart);
	return arc(
		graphics,
		back,
		CirclePlane.XZ,
		radius,
		segments,
		1,
		segments >> 1,
	);
}

function translationOf(matrix: Mat4): Vec3 {
	return vec3(matrix.m41, matrix.m42, matrix.m43);
}

function parentJoint(pose: SkinPose, joint: int32): int32 {
	let row: int32 = pose.scene.parents[pose.joints[joint].index];
	while (row != NO_NODE_3D) {
		for (let k = 0; k < pose.joints.length; k++) {
			if (pose.joints[k].index == row) {
				return k;
			}
		}
		row = pose.scene.parents[row];
	}
	return -1;
}

// One line per joint from its nearest ancestor joint, or from `skin`'s world
// origin for a root joint, for a pose `syncSkinPose` has posed.
export function jointLines(
	ref graphics: Graphics3D,
	pose: SkinPose,
	skin: NodeId3D,
): Result<void, JointLinesError> {
	if (!pose.ready) {
		return Result.err(JointLinesError.PoseNotSynced);
	}
	const skinWorld = pose.scene.worldOf(skin);
	if (!skinWorld.ok) {
		return Result.err(JointLinesError.Skin);
	}
	for (let i = 0; i < pose.joints.length; i++) {
		const parent: int32 = parentJoint(pose, i);
		const from =
			parent < 0
				? translationOf(skinWorld.value)
				: translationOf(pose.scene.worlds[pose.joints[parent].index]);
		const styled = lineStyle(
			graphics,
			1,
			parent < 0 ? ROOT_JOINT_COLOR : JOINT_COLOR,
		);
		if (!styled.ok) {
			return Result.err(JointLinesError.Lines);
		}
		const to = translationOf(pose.scene.worlds[pose.joints[i].index]);
		const drawn = segment(graphics, from, to);
		if (!drawn.ok) {
			return Result.err(JointLinesError.Lines);
		}
	}
	return Result.ok(null);
}
