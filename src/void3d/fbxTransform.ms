// The local transform of an FBX model: T Roff Rp Rpre R Rpost^-1 Rp^-1 Soff Sp S Sp^-1 (ufbx.c
// ufbxi_get_transform and ufbxi_update_node of Godot @e7cfa294), which is one turn, one scale and a
// position, so it needs no matrix. three.js builds the same matrix at rest and then plays its
// curves without the pivots.

import { FbxObject, FbxScene, real3Property, wholeProperty } from "./fbxScene";
import {
	eulerTurn,
	minus,
	NO_TURN,
	ONE3,
	plus,
	Real3,
	Real4,
	reversed,
	rotated,
	times,
	turned,
	ZERO3,
} from "./modelMath";

export struct Pose {
	position: Real3;
	turn: Real4;
	scale: Real3;
}

export const AT_REST: Pose = { position: ZERO3, turn: NO_TURN, scale: ONE3 };

// Which axis turns first, second and third.
export struct TurnOrder {
	first: int32;
	second: int32;
	third: int32;
}

const XYZ: TurnOrder = { first: 0, second: 1, third: 2 };

// RotationOrder counts XYZ, XZY, YZX, YXZ, ZXY, ZYX; past them is the spheric order.
function orderOf(written: int64): TurnOrder {
	if (written == 1) { return { first: 0, second: 2, third: 1 }; }
	if (written == 2) { return { first: 1, second: 2, third: 0 }; }
	if (written == 3) { return { first: 1, second: 0, third: 2 }; }
	if (written == 4) { return { first: 2, second: 0, third: 1 }; }
	return written == 5 ? { first: 2, second: 1, third: 0 } : XYZ;
}

// What of a model stays while its translation, rotation and scaling move.
export struct Pivots {
	order: TurnOrder;
	before: Real4;
	after: Real4;
	turnOffset: Real3;
	turnPivot: Real3;
	scaleOffset: Real3;
	scalePivot: Real3;
}

export function turnIn(degrees: Real3, order: TurnOrder): Real4 {
	return eulerTurn(degrees, order.first, order.second, order.third);
}

export function isSpheric(scene: FbxScene, model: FbxObject): boolean {
	return wholeProperty(scene, model, "RotationOrder", 0) == 6;
}

export function pivotsOf(scene: FbxScene, model: FbxObject): Pivots {
	const spaced = wholeProperty(scene, model, "RotationActive", 1) != 0
		&& wholeProperty(scene, model, "RotationSpaceForLimitOnly", 0) == 0;
	return {
		order: spaced ? orderOf(wholeProperty(scene, model, "RotationOrder", 0)) : XYZ,
		before: spaced ? turnIn(real3Property(scene, model, "PreRotation", ZERO3), XYZ) : NO_TURN,
		after: spaced
			? reversed(turnIn(real3Property(scene, model, "PostRotation", ZERO3), XYZ))
			: NO_TURN,
		turnOffset: real3Property(scene, model, "RotationOffset", ZERO3),
		turnPivot: real3Property(scene, model, "RotationPivot", ZERO3),
		scaleOffset: real3Property(scene, model, "ScalingOffset", ZERO3),
		scalePivot: real3Property(scene, model, "ScalingPivot", ZERO3),
	};
}

export function poseWith(pivots: Pivots, translation: Real3, degrees: Real3, scale: Real3): Pose {
	const turn = turned(turned(pivots.before, turnIn(degrees, pivots.order)), pivots.after);
	const scaledPivot = plus(
		minus(pivots.scalePivot, times(pivots.scalePivot, scale)),
		pivots.scaleOffset,
	);
	const position = plus(
		plus(translation, pivots.turnOffset),
		plus(pivots.turnPivot, rotated(turn, minus(scaledPivot, pivots.turnPivot))),
	);
	return { position: position, turn: turn, scale: scale };
}

// Whether a turn or a scale moves the model's position too.
export function movesByPivots(pivots: Pivots): boolean {
	return pivots.turnPivot != ZERO3 || pivots.scalePivot != ZERO3 || pivots.scaleOffset != ZERO3;
}

// What the model does to its geometry and not to its children.
export function geometryPose(scene: FbxScene, model: FbxObject): Pose {
	return {
		position: real3Property(scene, model, "GeometricTranslation", ZERO3),
		turn: turnIn(real3Property(scene, model, "GeometricRotation", ZERO3), XYZ),
		scale: real3Property(scene, model, "GeometricScaling", ONE3),
	};
}

export function isAtRest(pose: Pose): boolean {
	return (
		pose.position == ZERO3 &&
		pose.scale == ONE3 &&
		pose.turn.x == 0.0 &&
		pose.turn.y == 0.0 &&
		pose.turn.z == 0.0
	);
}
