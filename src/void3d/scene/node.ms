import { Vec3, vec3, Quat, identityQuat, Mat4, composeTransform } from "../../math/math3d";

export enum NodeFlag {
	Visible,
	PosChanged,
	Culled,
	Pickable,
	InheritCulled,
	IgnoreParentTransform,
	Follows,
	FollowPositionOnly,
	// A joint some SkinPose reads: syncWorld marks the pass that last wrote its world.
	Joint,
}

export const NO_NODE_3D: int32 = -1;

// The kinds a node can be. `payload` indexes the scene table this names: Mesh -> `meshes`,
// Light -> `lights`.
export enum NodeKind {
	Group,
	Mesh,
	Light,
}

// h3d.scene.Object's position/rotation/scale, kept as one value struct because every pass that
// reads one reads all three. Heaps stores x/y/z, qRot and scaleX/Y/Z as separate fields on the
// object and allocates `qRot` separately; here the node owns this inline.
export struct Transform3D {
	position: Vec3;
	rotation: Quat;
	scale: Vec3;
}

// A node id is a plain value: its scene's serial, the index, and the generation the slot had when
// it was handed out, so a stale id is caught rather than silently addressing whatever now lives
// in that slot.
export struct NodeId3D {
	scene: int32;
	index: int32;
	generation: int32;
}

export const NO_NODE_ID: NodeId3D = { scene: 0, index: NO_NODE_3D, generation: 0 };

// The opposite of Node2D's 71 fields. Anything only one kind reads belongs in a side table.
export struct Object3D {
	kind: NodeKind;
	layers: uint32;
	renderOrder: int32;
	payload: int32;
	// h3d.scene.Object.name (default null there, "" here): glTF nodes are name-keyed, and
	// `findByName` is this port's getObjectByName.
	name: string;
	children: Vec<int32>;
}

// Bevy's `Transform::IDENTITY` and `Transform::from_translation`.
export function identity(this typeof Transform3D): Transform3D {
	return { position: vec3(0.0, 0.0, 0.0), rotation: identityQuat(), scale: vec3(1.0, 1.0, 1.0) };
}

export function fromTranslation(this typeof Transform3D, position: Vec3): Transform3D {
	return { ...Transform3D.identity(), position: position };
}

// The matrix a node's own transform describes, before its parent is applied.
@inline export function toMatrix(this t: Transform3D): Mat4 {
	return composeTransform(t.position, t.rotation, t.scale);
}

@inline export function endsSubtree(this flags: BitSet<NodeFlag>): boolean {
	return !flags.has(NodeFlag.Visible) ||
		(flags.has(NodeFlag.Culled) && flags.has(NodeFlag.InheritCulled));
}

@inline export function emitsSelf(this flags: BitSet<NodeFlag>): boolean {
	return !flags.has(NodeFlag.Culled);
}

@inline export function withFlag(
	this flags: BitSet<NodeFlag>, flag: NodeFlag, on: boolean,
): BitSet<NodeFlag> {
	return on ? flags.incl(flag) : flags.excl(flag);
}
