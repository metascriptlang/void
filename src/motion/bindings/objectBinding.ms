import { MotionValue, numberValue } from "pulse/src/document";
import { Quat, eulerQuat } from "../../math/math3d";
import { NodeId3D, Scene3D, Transform3D, liveRow, setLocal } from "../../void3d/scene";
import { fail, numberOf, uniformScale } from "./values";

export enum ObjectProperty {
	X,
	Y,
	Z,
	RotationX,
	RotationY,
	RotationZ,
	Scale,
	ScaleX,
	ScaleY,
	ScaleZ,
	QuatX,
	QuatY,
	QuatZ,
	QuatW,
}

export function objectProperty(slot: string, name: string): ObjectProperty {
	switch (name) {
		case "x": return ObjectProperty.X;
		case "y": return ObjectProperty.Y;
		case "z": return ObjectProperty.Z;
		case "rotationX": return ObjectProperty.RotationX;
		case "rotationY": return ObjectProperty.RotationY;
		case "rotationZ": return ObjectProperty.RotationZ;
		case "scale": return ObjectProperty.Scale;
		case "scaleX": return ObjectProperty.ScaleX;
		case "scaleY": return ObjectProperty.ScaleY;
		case "scaleZ": return ObjectProperty.ScaleZ;
		case "quatX": return ObjectProperty.QuatX;
		case "quatY": return ObjectProperty.QuatY;
		case "quatZ": return ObjectProperty.QuatZ;
		case "quatW": return ObjectProperty.QuatW;
		default: fail(slot + "." + name + " is not a Void 3D object property");
	}
}

struct Euler {
	x: float32;
	y: float32;
	z: float32;
}

function eulerOf(q: Quat): Euler {
	const sinY = Math.min(1, Math.max(-1, 2 * (q.w * q.y - q.z * q.x)));
	return {
		x: Math.atan2(2 * (q.w * q.x + q.y * q.z), 1 - 2 * (q.x * q.x + q.y * q.y)) as float32,
		y: Math.asin(sinY) as float32,
		z: Math.atan2(2 * (q.w * q.z + q.x * q.y), 1 - 2 * (q.y * q.y + q.z * q.z)) as float32,
	};
}

function sameQuat(a: Quat, b: Quat): boolean {
	return a.x === b.x && a.y === b.y && a.z === b.z && a.w === b.w;
}

// The angles an object's rotation bindings animate, shared by its three axes. A write composes
// the quaternion from these angles; they are decomposed from the object only when its rotation
// is no longer the one last written here, because a decomposition picks one of two equivalent
// triples and switching between them mid-animation flips the other axes.
export class ObjectRotation {
	scene: Scene3D;
	id: NodeId3D;
	angles: Euler = { x: 0.0, y: 0.0, z: 0.0 };
	written: Quat = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };
	source: Quat = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };
	sourceAngles: Euler = { x: 0.0, y: 0.0, z: 0.0 };
	raw: Quat = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
	rawWritten: Quat = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };

	constructor(scene: Scene3D, id: NodeId3D) {
		this.scene = scene;
		this.id = id;
	}

	held(rotation: Quat): Euler {
		if (!sameQuat(rotation, this.written)) {
			this.angles = eulerOf(rotation);
			this.written = rotation;
			this.source = rotation;
			this.sourceAngles = this.angles;
		}
		return this.angles;
	}

	// The four components the quaternion bindings animate, kept unnormalised: each component is
	// interpolated on its own and only the written rotation is a unit quaternion, so the pose is
	// the component lerp normalised.
	components(rotation: Quat): Quat {
		if (!sameQuat(rotation, this.rawWritten)) { this.raw = rotation; }
		return this.raw;
	}
}

export struct ObjectBinding {
	slot: string;
	name: string;
	scene: Scene3D;
	id: NodeId3D;
	property: ObjectProperty;
	rotation: ObjectRotation;
}

function current(b: ObjectBinding): Transform3D {
	if (b.scene.isLive(b.id)) { return b.scene.locals[b.id.index]; }
	return b.scene.locals[b.scene.liveRow(b.id, "motion " + b.slot + "." + b.name)];
}

function rotate(b: ObjectBinding, t: Transform3D, angles: Euler): void {
	const r = b.rotation;
	const from = r.sourceAngles;
	const back = angles.x === from.x && angles.y === from.y && angles.z === from.z;
	r.angles = angles;
	r.written = back ? r.source : eulerQuat(angles.x, angles.y, angles.z);
	setLocal(b.scene, b.id, { ...t, rotation: b.rotation.written });
}

function rotateQuat(b: ObjectBinding, t: Transform3D, raw: Quat): void {
	if (raw.x * raw.x + raw.y * raw.y + raw.z * raw.z + raw.w * raw.w === 0.0) {
		fail(b.slot + "." + b.name + " writes a zero quaternion");
	}
	const r = b.rotation;
	r.raw = raw;
	r.rawWritten = raw.normalized();
	setLocal(b.scene, b.id, { ...t, rotation: r.rawWritten });
}

export function writeObject(b: ObjectBinding, value: MotionValue): void {
	const v = numberOf(b.slot, b.name, value);
	if (!b.scene.isLive(b.id)) { return; }
	const t = current(b);
	switch (b.property) {
		case ObjectProperty.X: setLocal(b.scene, b.id, { ...t, position: { ...t.position, x: v } }); break;
		case ObjectProperty.Y: setLocal(b.scene, b.id, { ...t, position: { ...t.position, y: v } }); break;
		case ObjectProperty.Z: setLocal(b.scene, b.id, { ...t, position: { ...t.position, z: v } }); break;
		case ObjectProperty.RotationX: rotate(b, t, { ...b.rotation.held(t.rotation), x: v }); break;
		case ObjectProperty.RotationY: rotate(b, t, { ...b.rotation.held(t.rotation), y: v }); break;
		case ObjectProperty.RotationZ: rotate(b, t, { ...b.rotation.held(t.rotation), z: v }); break;
		case ObjectProperty.QuatX: rotateQuat(b, t, { ...b.rotation.components(t.rotation), x: v }); break;
		case ObjectProperty.QuatY: rotateQuat(b, t, { ...b.rotation.components(t.rotation), y: v }); break;
		case ObjectProperty.QuatZ: rotateQuat(b, t, { ...b.rotation.components(t.rotation), z: v }); break;
		case ObjectProperty.QuatW: rotateQuat(b, t, { ...b.rotation.components(t.rotation), w: v }); break;
		case ObjectProperty.Scale: setLocal(b.scene, b.id, { ...t, scale: { x: v, y: v, z: v } }); break;
		case ObjectProperty.ScaleX: setLocal(b.scene, b.id, { ...t, scale: { ...t.scale, x: v } }); break;
		case ObjectProperty.ScaleY: setLocal(b.scene, b.id, { ...t, scale: { ...t.scale, y: v } }); break;
		case ObjectProperty.ScaleZ: setLocal(b.scene, b.id, { ...t, scale: { ...t.scale, z: v } }); break;
	}
}

export function readObject(b: ObjectBinding): MotionValue {
	const t = current(b);
	switch (b.property) {
		case ObjectProperty.X: return numberValue(t.position.x);
		case ObjectProperty.Y: return numberValue(t.position.y);
		case ObjectProperty.Z: return numberValue(t.position.z);
		case ObjectProperty.RotationX: return numberValue(b.rotation.held(t.rotation).x);
		case ObjectProperty.RotationY: return numberValue(b.rotation.held(t.rotation).y);
		case ObjectProperty.RotationZ: return numberValue(b.rotation.held(t.rotation).z);
		case ObjectProperty.QuatX: return numberValue(b.rotation.components(t.rotation).x);
		case ObjectProperty.QuatY: return numberValue(b.rotation.components(t.rotation).y);
		case ObjectProperty.QuatZ: return numberValue(b.rotation.components(t.rotation).z);
		case ObjectProperty.QuatW: return numberValue(b.rotation.components(t.rotation).w);
		case ObjectProperty.Scale: return numberValue(uniformScale(b.slot, [t.scale.x, t.scale.y, t.scale.z]));
		case ObjectProperty.ScaleX: return numberValue(t.scale.x);
		case ObjectProperty.ScaleY: return numberValue(t.scale.y);
		case ObjectProperty.ScaleZ: return numberValue(t.scale.z);
	}
}
