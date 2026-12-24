// The models of an FBX as glTF nodes. Every model's local transform is one position, turn and scale
// (fbxTransform.ms); two things a glTF node cannot say are said by how the nodes are built:
//
// A child that does not take its parent's scale (InheritType, ufbx.c:22955-23030 of Godot
// @e7cfa294) hangs from a node without it, and the scale moves to a node beside that child, as
// ufbx's scale helpers do. three.js reads InheritType for the rest pose only.
//
// A mirroring scale, or a left-handed scene, is pushed down to the meshes. The decoder refuses a
// node that mirrors, since a mirrored triangle faces the other way. A reflection in the origin
// passes through turns and scales unchanged and turns positions round, so each node keeps a scale
// that does not mirror and hands the reflection on, and a mesh that gets one is turned inside out
// for good.

import {
	FbxObject,
	FbxScene,
	real3Property,
	ROOT,
	settingOf,
	realSettingOf,
	wholeProperty,
} from "./fbxScene";
import { isSpheric, Pivots, pivotsOf, Pose, poseWith } from "./fbxTransform";
import { ModelDocument, modelNode } from "./modelDocument";
import {
	Affine,
	determinant,
	joined,
	ONE3,
	placed,
	Real3,
	real3,
	scaled,
	times,
	turnOf,
	ZERO3,
} from "./modelMath";

enum Inherit {
	Componentwise,
	Normal,
	IgnoreParent,
}

// What the curves of a model move.
export struct Motion {
	translation: Real3;
	degrees: Real3;
	scale: Real3;
}

export interface FbxModel {
	object: int32;
	parent: int32;
	children: int32[];
	pivots: Pivots;
	rest: Motion;
	// It hangs from its parent without the parent's scale.
	takesNoScale: boolean;
	// The model whose scale multiplies this one's own, or -1.
	scaleFrom: int32;
	// The document's node with the position and turn, and the one with the scale too, often the
	// same.
	inner: int32;
	outer: int32;
	// Whether what hangs from `outer` gets a reflection, and what the curves' values are times.
	mirrored: boolean;
	positionSign: float64;
	scaleSign: float64;
	// From the model to the scene at rest, mirrors and all.
	world: Affine;
}

const SMALLEST_SCALE: float64 = 0.000001;

// A flattened node cannot be undone and the decoder refuses it, so it is as thin as float32 draws
// nothing of.
function apart(value: float64): float64 {
	return Math.abs(value) >= SMALLEST_SCALE
		? value
		: value < 0.0
			? -SMALLEST_SCALE
			: SMALLEST_SCALE;
}

function solid(scale: Real3): Real3 {
	return real3(apart(scale.x), apart(scale.y), apart(scale.z));
}

function signOf(scale: Real3): float64 { return scale.x * scale.y * scale.z < 0.0 ? -1.0 : 1.0; }

function axisColumn(
	axis: int64,
	rightAxis: int64,
	right: float64,
	upAxis: int64,
	up: float64,
	front: float64,
): Real3 {
	if (axis == rightAxis) { return real3(right, 0.0, 0.0); }
	return axis == upAxis ? real3(0.0, up, 0.0) : real3(0.0, 0.0, front);
}

function isAxis(axis: int64): boolean { return axis >= 0 && axis <= 2; }

// The scene's own axes and units to right-handed metres with y up and z to the viewer.
export function spaceOf(scene: FbxScene): Affine {
	const right = settingOf(scene, "CoordAxis", -1);
	const up = settingOf(scene, "UpAxis", -1);
	const front = settingOf(scene, "FrontAxis", -1);
	const known =
		isAxis(right) &&
		isAxis(up) &&
		isAxis(front) &&
		right != up &&
		up != front &&
		right != front;
	const factor = realSettingOf(scene, "UnitScaleFactor", 1.0) * 0.01;
	const unit = factor > 0.0 ? factor : 0.01;
	if (!known) {
		return {
			x: real3(unit, 0.0, 0.0),
			y: real3(0.0, unit, 0.0),
			z: real3(0.0, 0.0, unit),
			origin: ZERO3,
		};
	}
	const rightSign: float64 = settingOf(scene, "CoordAxisSign", 1) < 0 ? -unit : unit;
	const upSign: float64 = settingOf(scene, "UpAxisSign", 1) < 0 ? -unit : unit;
	const frontSign: float64 = settingOf(scene, "FrontAxisSign", 1) < 0 ? -unit : unit;
	return {
		x: axisColumn(0, right, rightSign, up, upSign, frontSign),
		y: axisColumn(1, right, rightSign, up, upSign, frontSign),
		z: axisColumn(2, right, rightSign, up, upSign, frontSign),
		origin: ZERO3,
	};
}

function rootModel(scene: FbxScene, document: ModelDocument): FbxModel {
	const space = spaceOf(scene);
	const sign: float64 = determinant(space) < 0.0 ? -1.0 : 1.0;
	const unit = Math.abs(space.x.x + space.x.y + space.x.z);
	const node = modelNode("RootNode");
	node.turn = turnOf({
		x: scaled(space.x, sign / unit),
		y: scaled(space.y, sign / unit),
		z: scaled(space.z, sign / unit),
		origin: ZERO3,
	});
	node.scale = real3(unit, unit, unit);
	const index = document.node(node);
	document.roots.push(index);
	return {
		object: ROOT,
		parent: -1,
		children: [],
		pivots: pivotsOf(scene, scene.objects[ROOT]),
		rest: { translation: ZERO3, degrees: ZERO3, scale: ONE3 },
		takesNoScale: false,
		scaleFrom: -1,
		inner: index,
		outer: index,
		mirrored: sign < 0.0,
		positionSign: 1.0,
		scaleSign: 1.0,
		world: space,
	};
}

function inheritOf(scene: FbxScene, object: FbxObject): Inherit {
	return match (wholeProperty(scene, object, "InheritType", 1)) {
		0 => Inherit.Componentwise,
		2 => Inherit.IgnoreParent,
		_ => Inherit.Normal,
	};
}

function parentOf(scene: FbxScene, object: FbxObject): int32 {
	for (const link of object.owners) {
		if (
			link.property == "" &&
			(link.object == ROOT || scene.objects[link.object].kind == "Model")
		) {
			return link.object;
		}
	}
	return ROOT;
}

// The scale a child of `models[index]` that takes scales by component multiplies its own by.
export function scaleAt(
	models: readonly FbxModel[],
	index: int32,
	motionOf: (model: FbxModel) => Motion,
): Real3 {
	let scale = ONE3;
	let at = index;
	while (at >= 0) {
		scale = times(scale, motionOf(models[at]).scale);
		at = models[at].scaleFrom;
	}
	return scale;
}

export function poseAt(
	models: readonly FbxModel[],
	model: FbxModel,
	motionOf: (model: FbxModel) => Motion,
): Pose {
	const motion = motionOf(model);
	let pose = poseWith(model.pivots, motion.translation, motion.degrees, motion.scale);
	if (model.takesNoScale) {
		pose.position = times(pose.position, scaleAt(models, model.parent, motionOf));
	}
	if (model.scaleFrom >= 0) {
		pose.scale = times(pose.scale, scaleAt(models, model.scaleFrom, motionOf));
	}
	pose.position = scaled(pose.position, model.positionSign);
	pose.scale = scaled(pose.scale, model.scaleSign);
	return pose;
}

export function atRest(model: FbxModel): Motion { return model.rest; }

// Every model, a parent before its children, the first the root. A model in a circle of connections
// is an error, since none of them has a place.
export function modelsOf(
	scene: FbxScene,
	document: ModelDocument,
	isMoved: (object: int32) => boolean,
): Result<FbxModel[], string> {
	const childrenOf = new Map<int32, int32[]>();
	let left: int32 = 0;
	for (let index = 1; index < (scene.objects.length as int32); index++) {
		if (scene.objects[index].kind != "Model") { continue; }
		left++;
		const parent = parentOf(scene, scene.objects[index]);
		const known = childrenOf.get(parent);
		if (known === null) { childrenOf.set(parent, [index]); } else { known.push(index); }
	}
	const models: FbxModel[] = [rootModel(scene, document)];
	for (let at = 0; at < (models.length as int32); at++) {
		for (const index of childrenOf.get(models[at].object) ?? []) {
			left--;
			models[at].children.push(models.length as int32);
			models.push(unplaced(scene, index, at, models, document));
		}
	}
	if (left != 0) { return Result.err("its models are connected in a circle"); }
	for (let at = 1; at < (models.length as int32); at++) {
		place(scene, models, models[at], document, isMoved);
	}
	return Result.ok(models);
}

function unplaced(
	scene: FbxScene,
	index: int32,
	parent: int32,
	models: readonly FbxModel[],
	document: ModelDocument,
): FbxModel {
	const object = scene.objects[index];
	// A model on the root has no scale to refuse.
	const inherit = parent == 0 ? Inherit.Normal : inheritOf(scene, object);
	if (isSpheric(scene, object)) {
		document.leaveOut(`the spheric rotation of "${object.name}", read as x, y, z`);
	}
	return {
		object: index,
		parent: parent,
		children: [],
		pivots: pivotsOf(scene, object),
		rest: {
			translation: real3Property(scene, object, "Lcl Translation", ZERO3),
			degrees: real3Property(scene, object, "Lcl Rotation", ZERO3),
			scale: solid(real3Property(scene, object, "Lcl Scaling", ONE3)),
		},
		takesNoScale: inherit != Inherit.Normal,
		scaleFrom:
			inherit == Inherit.Normal
				? -1
				: inherit == Inherit.Componentwise
					? parent
					: models[parent].scaleFrom,
		inner: -1,
		outer: -1,
		mirrored: false,
		positionSign: 1.0,
		scaleSign: 1.0,
		world: { x: ONE3, y: ONE3, z: ONE3, origin: ZERO3 },
	};
}

// Whether a child of the model must not see its scale.
function hidesScale(
	models: readonly FbxModel[],
	model: FbxModel,
	scale: Real3,
	isMoved: (object: int32) => boolean,
): boolean {
	let apart: boolean = false;
	for (const child of model.children) { apart = apart || models[child].takesNoScale; }
	if (!apart) { return false; }
	if (scale != ONE3) { return true; }
	let at = model;
	while (true) {
		if (isMoved(at.object)) { return true; }
		if (at.scaleFrom < 0) { return false; }
		at = models[at.scaleFrom];
	}
}

function place(
	scene: FbxScene,
	models: readonly FbxModel[],
	model: FbxModel,
	document: ModelDocument,
	isMoved: (object: int32) => boolean,
): void {
	const parent = models[model.parent];
	const free = model.takesNoScale;
	const pose = poseAt(models, model, atRest);
	// The reflection the parent's node hands on; the one without its scale is without its scale's
	// mirror.
	const handed: float64 = free ? parent.positionSign : (parent.mirrored ? -1.0 : 1.0);
	const parentWorld = free
		? unscaled(parent.world, poseAt(models, parent, atRest).scale, parent)
		: parent.world;
	model.world = joined(parentWorld, placed(pose.position, pose.turn, pose.scale));
	model.positionSign = handed;
	const sign = signOf(scaled(pose.scale, handed));
	model.scaleSign = handed * sign;
	model.mirrored = sign < 0.0;

	const name = scene.objects[model.object].name;
	const node = modelNode(name);
	node.position = scaled(pose.position, model.positionSign);
	node.turn = pose.turn;
	const scale = solid(scaled(pose.scale, model.scaleSign));
	model.inner = document.node(node);
	document.nodes[free ? parent.inner : parent.outer].children.push(model.inner);
	model.outer = model.inner;
	if (!hidesScale(models, model, pose.scale, isMoved)) { node.scale = scale; return; }
	const scaling = modelNode(`${name}_scale`);
	scaling.scale = scale;
	model.outer = document.node(scaling);
	node.children.push(model.outer);
}

// The parent's world without its own scale.
function unscaled(world: Affine, scale: Real3, parent: FbxModel): Affine {
	const own = scaled(scale, parent.scaleSign);
	return {
		x: scaled(world.x, 1.0 / own.x),
		y: scaled(world.y, 1.0 / own.y),
		z: scaled(world.z, 1.0 / own.z),
		origin: world.origin,
	};
}
