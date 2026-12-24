import { Vec3, Mat4 } from "../../math/math3d";
import { DrawContext } from "../draw/context";
import { MeshId, MaterialId } from "../draw/handles";
import { Slots } from "../slots";
import { CullingCollider } from "../frustum";
import { ItemCulls } from "../itemCull";
import { NodeFlag, NodeKind, Transform3D, NodeId3D, Object3D } from "./node";
import { LightInstance, MeshInstance, FollowLink, SceneCamera } from "./tables";

export enum SceneError {
	StaleNode,
	NodeNotFound,
	StaleMesh,
	StaleMaterial,
	ForeignMesh,
	ForeignMaterial,
	DetachedNode,
	ForeignSkin,
	SkinPalette,
	SkinMesh,
	DrawRange,
	MeshLod,
}

export function meshError(context: DrawContext, mesh: MeshId): SceneError {
	return context.issuedMesh(mesh) ? SceneError.StaleMesh : SceneError.ForeignMesh;
}

export function materialError(context: DrawContext, material: MaterialId): SceneError {
	return context.issuedMaterial(material) ? SceneError.StaleMaterial : SceneError.ForeignMaterial;
}

export interface Scene3D {
	readonly serial: int32;
	readonly context: DrawContext;
	nodes: Vec<Object3D>;
	// The descent reads these four per node and nothing else, so they sit beside `nodes`, one slot
	// per row, as the reference keeps each component in a column of its own.
	parents: Vec<int32>;
	flags: Vec<BitSet<NodeFlag>>;
	locals: Vec<Transform3D>;
	worlds: Vec<Mat4>;
	// The pass of syncWorld, `worldPass` the last, that wrote each joint's world, as Bevy marks a
	// GlobalTransform changed (451aa55b1 bevy_transform/src/systems.rs:417).
	worldChanges: Vec<uint64>;
	worldPass: uint64;
	slots: Slots;
	meshes: Vec<MeshInstance>;
	skinNodes: int32;
	morphNodes: int32;
	lights: Vec<LightInstance>;
	cameras: Vec<SceneCamera>;
	activeCamera: NodeId3D | null;
	meshOwners: Vec<int32>;
	lightOwners: Vec<int32>;
	// Scratch for collectLights' positioned lights; grows only when lights are added.
	lightOrder: Vec<int32>;
	// h3d.scene.Scene lighting.ambient, fwd.LightSystem's default grey.
	ambientLight: Vec3;
	stack: Vec<int32>;
	// Scratch of one pose at a time: the joints of skinPose.ms syncSkinPose and the nodes of
	// gltfPose.ms samplePose.
	posedJoints: Vec<Mat4>;
	posedLocals: Vec<Transform3D>;
	// The node behind each item of the list `refresh` and `collectDrawList` keep.
	drawNodes: Vec<int32>;
	// Bevy's change detection, per item: whatever moves a field an item copies queues that
	// item's slot, so a frame rewrites only the queued items. LOD items are rewritten every frame.
	dirtySlots: Vec<int32>;
	lodSlots: Vec<int32>;
	// The cull rows of the kept list, rewritten with its items; prepareFrame's `culls`.
	readonly itemCulls: ItemCulls;
	stackSources: Vec<int32>;
	root: int32;
	structureChanged: boolean;
	// Counts structural changes, so a list kept beside the draw list knows when it is stale.
	structureRevision: uint64;
	lightNodes: Vec<int32>;
	lightNodesRevision: uint64;
	posChanged: boolean;
	// Rows a writer moved since the last `syncWorld`, in write order and possibly twice; the sync
	// starts its descents here.
	moved: Vec<int32>;
	follows: Vec<FollowLink>;
	followPass: uint64;
	// h3d.anim.Skin.Joint.retargetAnim: each retargeted row's default translation.
	retargetRests: Map<int32, Vec3>;
	// h3d.scene.Object.cullingCollider (Object.hx:165): the collider each node was given. What a
	// draw item is culled by is `cullingColliderFor`'s, which adds what a node inherits.
	cullingColliders: Map<int32, CullingCollider>;
	// The mesh nodes drawing an instance run, whose bounds follow their stream's writes.
	instancedNodes: Vec<int32>;
	closed: boolean;
}

export function nodeCount(this scene: Scene3D): int32 {
	if (scene.closed) { return 0; }
	return scene.slots.liveCount();
}

// True when `id` still names the node it was handed out for.
@inline export function isLive(this scene: Readonly<Scene3D>, id: NodeId3D): boolean {
	if (scene.closed || id.scene != scene.serial) { return false; }
	return scene.slots.isCurrent(id.index, id.generation);
}

// The id of the node now at `index`.
export function nodeIdAt(this scene: Scene3D, index: int32): NodeId3D {
	return { scene: scene.serial, index: index, generation: scene.slots.generations[index] };
}

@inline export function liveRow(this scene: Scene3D, id: NodeId3D, call: string): int32 {
	if (scene.isLive(id)) { return id.index; }
	return scene.stopOnDeadId(id, call);
}

function stopOnDeadId(this scene: Scene3D, id: NodeId3D, call: string): int32 {
	if (scene.closed) { stopOnClosed(call); }
	const rows: int32 = scene.slots.generations.length as int32;
	if (id.index < 0 || id.index >= rows) {
		console.log(`void3d: ${call} on node id ${id.index}, which names no node of this scene`);
		unreachable;
	}
	if (id.scene != scene.serial) { stopOnForeignNode(id, call); }
	console.log(
		`void3d: ${call} on stale node ${id.index}: the handle has generation ` +
		`${id.generation}, the row ${scene.slots.generations[id.index]}`,
	);
	unreachable;
}

export function kindRow(this scene: Scene3D, id: NodeId3D, kind: NodeKind, call: string): int32 {
	const row: int32 = scene.liveRow(id, call);
	if (scene.nodes[row].kind == kind) { return row; }
	return scene.stopOnWrongKind(row, kind, call);
}

// The row of `id` in the side table of its kind.
export function payloadRow(this scene: Scene3D, id: NodeId3D, kind: NodeKind, call: string): int32 {
	return scene.nodes[scene.kindRow(id, kind, call)].payload;
}

export function stopOnClosed(call: string): void {
	console.log(`void3d: ${call} on a scene that was closed`);
	unreachable;
}

function stopOnWrongKind(this scene: Scene3D, row: int32, kind: NodeKind, call: string): int32 {
	console.log(
		`void3d: ${call} asked of a ${scene.nodes[row].kind.toString()} node ${row}; ` +
		`only a ${kind.toString()} node has it`,
	);
	unreachable;
}

export function rootId(this scene: Scene3D): NodeId3D {
	return scene.nodeIdAt(scene.root);
}

export const NO_RATIO_SOURCE: int32 = -1;

export function isClosed(this scene: Scene3D): boolean {
	return scene.closed;
}

export function requireOpen(this scene: Scene3D, call: string): void {
	if (scene.closed) { stopOnClosed(call); }
}

export function requireOwn(this scene: Scene3D, id: NodeId3D, call: string): void {
	if (id.scene != scene.serial) { stopOnForeignNode(id, call); }
}

function stopOnForeignNode(id: NodeId3D, call: string): void {
	console.log(`void3d: ${call} on node ${id.index} of another scene`);
	unreachable;
}
