// The scene tree, in the role of h3d.scene.Object, h3d.scene.Mesh and h3d.scene.Scene: a
// retained tree of nodes that the renderer never walks. Heaps' `emitRec` fills per-pass object
// lists during its walk; here the walk happens only when the tree's *structure* changes and it
// produces a flat `Vec<DrawItem>`, which is what the renderer consumes (docs/VOID3D.md,
// "Porting rules"). The renderer still works, and is still tested, with no scene at all.
//
// Storage is a plain retained tree rather than columns, because a Hibernal scene is tens of
// objects and at that size layout costs nothing measurable; what is taken from SCENE-SCALE.md
// is how the types are cut, so the tree could move to columns later without changing callers
// (docs/VOID3D.md, "Data types").
//
// Three things are read out of Bevy at `2bddbdfd7` rather than invented here:
//   - children are a contiguous array and there are no sibling links, the same reason the draw
//     list is flat (`bevy_ecs/src/hierarchy.rs:154`, `pub struct Children(Vec<Entity>)`);
//   - descent uses an explicit stack, not firstChild/nextSibling pointer-chasing;
//   - a row is addressed by index plus a generation (slots.ms). A silently reused node id in a
//     scene graph is unfindable from the symptom it produces.
import {
	Vec3, vec3, Vec4, vec4, transformDirection, normalized, Quat, identityQuat, Mat4, identity,
	composeTransform, multiplyAffine, inverseAffine,
} from "../math/math3d";
import {
	LIGHT_UNIFORM_LENGTH,
	LIGHT_DIR_COUNT,
	LIGHT_FILL_LIGHTS,
	LIGHT_FILL_COLORS,
	LIGHT_FILL_MAX,
	LIGHT_RECORD_LENGTH,
	LIGHT_RECORD_SHAPE,
	LIGHT_KIND_POINT,
	LIGHT_KIND_SPOT,
	LIGHT_KIND_RECTANGLE,
	LIGHT_KIND_CAPSULE,
	LIGHT_COOKIE,
	LIGHT_SPOT_CASTER,
	LIGHT_CUBE_CASTER,
	declares,
	vertexLayoutOf,
	readsInstanceRows,
	VertexLayout,
} from "./gpu3d";
import { TextureId, NO_TEXTURE } from "./texture";
import {
	SpotLightShape,
	RectangleLightShape,
	CapsuleLightShape,
	LightShapeError,
	ConeCosines,
} from "./lightShape";
import {
	SkinGeometry,
	SkinGeometryError,
	syncBounds,
	boundsCurrent,
	setSourceVertices,
} from "./skinGeometry";
import { syncSkinPose, jointsMoved, attachSkin, detachSkin } from "./skinPose";
import { STEP_SKIN_MOVED, STEP_SKIN_POSE, STEP_SKIN_BOUNDS, stepClock, endStep } from "./frameSteps";
import {
	MorphData, MorphGeometry, MorphGeometryError, bind as bindMorphGeometry, publishMorphGeometry,
} from "./morphGeometry";
import { stride, vertexCount, isIndexed, indexCount } from "./meshData";
import { PassState, passState } from "../gpu/door";
import {
	DrawContext,
	DrawItem,
	DrawRange,
	InstanceRun,
	MeshId,
	MaterialId,
	HandleError,
	pinMesh,
	unpinMesh,
	pinMaterial,
	unpinMaterial,
	releaseMesh,
	setMeshVertices,
	VertexStorage,
	tallyMeshPin,
	clearMeshTally,
	tallyMaterialPin,
	clearMaterialTally,
	MESH_INSTANCE_STRIDE,
} from "./draw";
import { Slots, LAST_GENERATION, claim, vacate } from "./slots";
import { MeshLod, MeshLodRange, MeshLodRanges, MeshLodPick } from "./meshLod";
import {
	ColliderShape, CullingCollider, CullingColliderError, Frustum3D, validateCullingCollider,
} from "./frustum";
import { recordRange } from "./clusterFrame";
import { Bounds3D, addBounds, transformed, boundingRadius } from "./bounds";
import { ItemCulls, clearItemCulls, writeItemCull, moveItemCull } from "./itemCull";
import { Camera3D, CameraError, CameraView, rotationOfBasis } from "./camera";
import {
	DEFAULT_LAYERS,
	layerBit,
	layersEnable,
	layersDisable,
	layersToggle,
	layersTest,
} from "./layers";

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

enum ItemWrite {
	None,
	World,
	Whole,
}

export enum LightKind {
	Directional,
	Point,
	Spot,
	Rectangle,
	Capsule,
}

// What a shaped light adds to `radius` (its range) and `power`, in radians as camera.ms is.
// Spot: `angle` is SpotLight.angle and `falloff` SpotLight.fallOff, the inner half angle
// (SpotLight.hx:7-9, 113-114). Rectangle: `angle` and `verticalAngle` are
// RectangleLight.horizontalAngle and verticalAngle, `falloff` the shared fallOff, `width` and
// `height` its sizes (RectangleLight.hx:9-14, 76-90). Capsule: `length` and `capsuleRadius`
// (CapsuleLight.hx:6-7, 68-69). The node's +Z is Heaps' front(), +X its right and +Y its up.
// A field the kind does not read is ignored; one it reads and finds out of range is
// LightError.BadLightShape at collectLights.
export struct LightShape {
	angle: float32;
	verticalAngle: float32;
	falloff: float32;
	width: float32;
	height: float32;
	length: float32;
	capsuleRadius: float32;
}

// What h3d.scene.fwd.Light carries beyond an Object, cut for the toon shader: color and
// priority are Heaps'; `radius` and `power` stand where Heaps' fwd PointLight has `params`
// (constant, linear, quadratic attenuation) and where its DirLight folds intensity into
// color, because the pixel-art preset quantizes a point light's energy before it multiplies
// color, and folding power in would quantize at a different place. The core's are continuous.
// PENDING3D: light-params-divergence
export struct LightInstance {
	kind: LightKind;
	color: Vec3;
	radius: float32;
	// Its light falls with the square of the distance, `power` in candela, and ends at `radius`, as a
	// glTF light does (KHR_lights_punctual); without it the light is `power` at its node and fades to
	// nothing at `radius`. The records keep it as a negative range. A pixel-art renderer reads no flag.
	inverseSquare: boolean;
	power: float32;
	priority: int32;
	shape: LightShape;
	// A positioned light's shadows.enabled (LightBuffer.hx:180-186): a spot casts the spot map,
	// a point, rectangle or capsule the cube map, beside the sun's (spotShadow.ms, cubeShadow.ms).
	// A directional with it set is LightError.UnshadowableLight, and a second caster of one map
	// LightError.TooManyShadowedSpots or TooManyCubeCasters.
	shadows: boolean;
	// SpotLight.cookie (SpotLight.hx:10, 119-126): a texture whose colour times its alpha the spot
	// projects in place of its cone's falloff (shader3d.ms cookieAt). One spot of a frame has one;
	// a cookie on another kind is LightError.UncookableLight. The scene does not hold the texture:
	// a frame whose cookie was released is RendererError.StaleCookie.
	cookie: TextureId;
}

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

export enum InstanceError {
	StaleStream,
	ForeignStream,
	NotAStream,
	PastCapacity,
	RowlessProgram,
}

export enum MorphNodeError {
	StaleMesh,
	ForeignMesh,
	StaleMaterial,
	ForeignMaterial,
	Mesh,
	Skin,
	SkinMesh,
	Primitive,
	Unpublished,
	Scene,
}

export enum SceneSyncError {
	Skin,
	Morph,
}

export enum LightError {
	TooManyDirectionalLights,
	BadLightShape,
	TooManyShadowedSpots,
	UnshadowableLight,
	TooManyCubeCasters,
	UncookableLight,
	TooManyCookieSpots,
	// The light block carries the cookie's id as floats, exact below 2^24.
	CookieIdPastFloat,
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

// The Mesh side table: what h3d.scene.Mesh carries beyond an Object. Both are ids into the
// DrawContext, so a draw item built from one is a plain value, and the node pins both
// (draw.ms pinMesh) from addMeshNode until remove, as h3d.scene.Mesh increfs its primitive.
export struct MeshInstance {
	mesh: MeshId;
	material: MaterialId;
	skinGeometry: SkinGeometry | null;
	skinPalette: int32;
	range: DrawRange | null;
	morph: SceneMorph | null;
	morphPrimitive: int32;
	morphRevision: uint64;
	lod: MeshLodPick | null;
	// h3d.scene.MeshBatch's instanced primitive: rows of a MeshInstances stream the node pins and
	// draws its mesh at, each row a world matrix, in place of the node's own world.
	instances: InstanceRun | null;
	// Instanced.addInstanceBounds over the run's rows: the mesh bounds `instanceLocal` placed at
	// each row, as of the stream revision `instanceRevision`, -1 before it is first counted.
	instanceBounds: Bounds3D;
	instanceLocal: Bounds3D;
	instanceRevision: int32;
	notShadowCaster: boolean;
	notShadowReceiver: boolean;
	// The item this mesh fills in the kept list, -1 when it has none, and what the next refresh
	// writes of it: any but None waits in `dirtySlots`.
	drawSlot: int32;
	itemWrite: ItemWrite;
}

// One `setFollow`: `node` takes `target`'s world as its parent's each sync. `pass` is the sync
// that last placed it and `visiting` is set while its targets are placed first.
export struct FollowLink {
	node: int32;
	target: int32;
	pass: uint64;
	visiting: boolean;
}

// The morph state of one glTF node instance, shared by the mesh nodes of its primitives: weights
// are set here and published once, each node mirrors its own primitive's published mesh into its
// private dynamic mesh (`syncSceneMorphGeometry`). The skin idiom with the roles swapped: skin
// deforms on the GPU and mirrors on the CPU, a morph deforms on the CPU and the GPU reads it.
export interface SceneMorph {
	geometry: MorphGeometry;
}

export struct SceneCamera {
	node: NodeId3D;
	camera: Camera3D;
	layers: uint32;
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

// Bevy's `Transform::IDENTITY` and `Transform::from_translation`.
export function identity(this typeof Transform3D): Transform3D {
	return { position: vec3(0.0, 0.0, 0.0), rotation: identityQuat(), scale: vec3(1.0, 1.0, 1.0) };
}

export function fromTranslation(this typeof Transform3D, position: Vec3): Transform3D {
	return { ...Transform3D.identity(), position: position };
}

// The matrix a node's own transform describes, before its parent is applied.
export function toMatrix(this t: Transform3D): Mat4 {
	return composeTransform(t.position, t.rotation, t.scale);
}

function markStructureChanged(scene: Scene3D): void {
	scene.structureChanged = true;
	scene.structureRevision = scene.structureRevision + 1;
}

function freshNode(kind: NodeKind, payload: int32): Object3D {
	return { kind: kind, layers: DEFAULT_LAYERS, renderOrder: 0, payload: payload, name: "", children: [] };
}

const FRESH_FLAGS: BitSet<NodeFlag> = (0 as BitSet<NodeFlag>).incl(NodeFlag.Visible).incl(NodeFlag.PosChanged);

export function endsSubtree(this flags: BitSet<NodeFlag>): boolean {
	return !flags.has(NodeFlag.Visible) ||
		(flags.has(NodeFlag.Culled) && flags.has(NodeFlag.InheritCulled));
}

export function emitsSelf(this flags: BitSet<NodeFlag>): boolean {
	return !flags.has(NodeFlag.Culled);
}

export function nodeCount(this scene: Scene3D): int32 {
	if (scene.closed) { return 0; }
	return scene.slots.liveCount();
}

// True when `id` still names the node it was handed out for.
export function isLive(this scene: Readonly<Scene3D>, id: NodeId3D): boolean {
	if (scene.closed || id.scene != scene.serial) { return false; }
	return scene.slots.isCurrent(id.index, id.generation);
}

// The id of the node now at `index`.
export function nodeIdAt(this scene: Scene3D, index: int32): NodeId3D {
	return { scene: scene.serial, index: index, generation: scene.slots.generations[index] };
}

export function liveRow(this scene: Scene3D, id: NodeId3D, call: string): int32 {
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

function kindRow(this scene: Scene3D, id: NodeId3D, kind: NodeKind, call: string): int32 {
	const row: int32 = scene.liveRow(id, call);
	if (scene.nodes[row].kind == kind) { return row; }
	return scene.stopOnWrongKind(row, kind, call);
}

function meshError(context: DrawContext, mesh: MeshId): SceneError {
	return context.issuedMesh(mesh) ? SceneError.StaleMesh : SceneError.ForeignMesh;
}

function materialError(context: DrawContext, material: MaterialId): SceneError {
	return context.issuedMaterial(material) ? SceneError.StaleMaterial : SceneError.ForeignMaterial;
}

function stopOnClosed(call: string): void {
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

function newSlot(
	scene: Scene3D, kind: NodeKind, parent: int32, payload: int32, local: Transform3D,
): NodeId3D {
	const node: Object3D = freshNode(kind, payload);
	const index: int32 = claim(scene.slots);
	if (index == (scene.nodes.length as int32)) {
		scene.nodes.push(node);
		scene.parents.push(parent);
		scene.flags.push(FRESH_FLAGS);
		scene.locals.push(local);
		scene.worlds.push(identity());
		scene.worldChanges.push(scene.worldPass + 1);
		scene.stack.push(NO_NODE_3D);
		scene.stackSources.push(NO_RATIO_SOURCE);
	} else {
		scene.nodes[index] = node;
		scene.parents[index] = parent;
		scene.flags[index] = FRESH_FLAGS;
		scene.locals[index] = local;
		scene.resetWorld(index);
	}
	scene.markMoved(index);
	return scene.nodeIdAt(index);
}

let sceneSerials: int32 = 0;

export function create(this typeof Scene3D, context: DrawContext): Scene3D {
	context.requireOpen("Scene3D.create");
	if (sceneSerials == LAST_GENERATION) {
		console.log("void3d: Scene3D.create has no serial left for a new scene");
		unreachable;
	}
	sceneSerials = sceneSerials + 1;
	let scene: Scene3D = {
		serial: sceneSerials,
		context: context,
		nodes: [],
		parents: [],
		flags: [],
		locals: [],
		worlds: [], worldChanges: [], worldPass: 0,
		slots: Slots.empty(),
		meshes: [],
		skinNodes: 0,
		morphNodes: 0,
		lights: [],
		cameras: [],
		activeCamera: null,
		meshOwners: [],
		lightOwners: [],
		lightOrder: [],
		ambientLight: vec3(0.5, 0.5, 0.5),
		stack: [],
		posedJoints: [], posedLocals: [],
		drawNodes: [],
		dirtySlots: [],
		lodSlots: [],
		itemCulls: ItemCulls.create(),
		stackSources: [],
		root: NO_NODE_3D,
		structureChanged: true,
		structureRevision: 1,
		lightNodes: [],
		lightNodesRevision: 0,
		posChanged: true,
		moved: [],
		follows: [],
		followPass: 0,
		retargetRests: new Map<int32, Vec3>(),
		cullingColliders: new Map<int32, CullingCollider>(),
		instancedNodes: [],
		closed: false,
	};
	const root: NodeId3D = newSlot(
		scene, NodeKind.Group, NO_NODE_3D, NO_NODE_3D, Transform3D.identity(),
	);
	scene.root = root.index;
	return scene;
}

export function rootId(this scene: Scene3D): NodeId3D {
	return scene.nodeIdAt(scene.root);
}

function parentRow(scene: Scene3D, parent: NodeId3D | null, call: string): int32 {
	scene.requireOpen(call);
	if (parent === null) { return NO_NODE_3D; }
	scene.requireOwn(parent, call);
	return scene.liveRow(parent, call);
}

function linkChild(scene: Scene3D, parent: int32, child: int32): void {
	if (parent != NO_NODE_3D) { scene.nodes[parent].children.push(child); }
	markStructureChanged(scene);
}

function connectedRow(scene: Scene3D, index: int32): boolean {
	let at: int32 = index;
	while (at != NO_NODE_3D) {
		if (at == scene.root) { return true; }
		at = scene.parents[at];
	}
	return false;
}

export function addGroup(
	scene: Scene3D, parent: NodeId3D | null, local: Transform3D,
): NodeId3D {
	const under: int32 = parentRow(scene, parent, "addGroup");
	const id: NodeId3D = newSlot(scene, NodeKind.Group, under, NO_NODE_3D, local);
	linkChild(scene, under, id.index);
	return id;
}

// h3d.scene.Mesh: an object that carries a primitive and a material, and holds both.
//
// Named `addMeshNode` rather than Heaps' `Mesh`, because `draw.ms` already exports
// `addMesh(context: DrawContext, ...)`, and a file that imports both would name two declarations
// `addMesh` (`Duplicate identifier`).
// PENDING3D: mesh-node-name-collision
export function addMeshNode(
	scene: Scene3D,
	parent: NodeId3D | null,
	local: Transform3D,
	mesh: MeshId,
	material: MaterialId,
): Result<NodeId3D, SceneError> {
	const under: int32 = parentRow(scene, parent, "addMeshNode");
	const context: DrawContext = scene.context;
	context.requireOpen("addMeshNode");
	if (!context.hasMesh(mesh)) { return Result.err(meshError(context, mesh)); }
	if (!context.hasMaterial(material)) { return Result.err(materialError(context, material)); }
	const pinnedMesh: Result<int32, HandleError> = pinMesh(context, mesh);
	const pinnedMaterial: Result<int32, HandleError> = pinMaterial(context, material);
	if (!pinnedMesh.ok || !pinnedMaterial.ok) { unreachable; }
	const payload: int32 = scene.meshes.length as int32;
	scene.meshes.push({
		mesh: mesh,
		material: material,
		skinGeometry: null,
		skinPalette: 0,
		range: null,
		morph: null,
		morphPrimitive: 0,
		morphRevision: 0,
		lod: null,
		instances: null,
		instanceBounds: Bounds3D.empty(),
		instanceLocal: Bounds3D.empty(),
		instanceRevision: -1,
		notShadowCaster: false,
		notShadowReceiver: false,
		drawSlot: -1,
		itemWrite: ItemWrite.None,
	});
	const id: NodeId3D = newSlot(scene, NodeKind.Mesh, under, payload, local);
	scene.meshOwners.push(id.index);
	linkChild(scene, under, id.index);
	return Result.ok(id);
}

function validateSkinNode(
	scene: Scene3D, mesh: MeshId, material: MaterialId, geometry: Readonly<SkinGeometry>,
	palette: int32, range: DrawRange | null, lod: Readonly<MeshLodPick> | null,
): Result<int32, SceneError> {
	if (lod === null) { return validateSkinMesh(scene, mesh, material, geometry, palette, range); }
	let total: int32 = 0;
	for (let level = 0; level < lod.ranges.lodCount; level++) {
		const levelRange = lod.ranges.rangeAt(lod.material, level);
		if (!levelRange.ok) { return Result.err(SceneError.MeshLod); }
		total = try validateSkinMesh(scene, mesh, material, geometry, palette,
			{ base: levelRange.value.base, count: levelRange.value.count });
	}
	return Result.ok(total);
}

function validateSkinMesh(
	scene: Scene3D, mesh: MeshId, material: MaterialId,
	geometry: Readonly<SkinGeometry>, palette: int32, range: DrawRange | null,
): Result<int32, SceneError> {
	const context = scene.context;
	if (!context.hasMesh(mesh)) { return Result.err(meshError(context, mesh)); }
	if (!context.hasMaterial(material)) { return Result.err(materialError(context, material)); }
	if (geometry.pose.scene.serial != scene.serial) { return Result.err(SceneError.ForeignSkin); }
	if (palette < 0 || palette >= geometry.pose.palettes.length) {
		return Result.err(SceneError.SkinPalette);
	}
	const key = context.materials[material.index].program;
	if (!geometry.shape.source.validIndexStorage() ||
		!context.meshData[mesh.index].validIndexStorage()) {
		return Result.err(SceneError.SkinMesh);
	}
	const count: int32 = geometry.shape.source.vertexCount();
	const total: int32 = context.meshes[mesh.index].elementCount();
	if (!key.skinned || !declares(key) || !geometry.shape.source.hasSkin ||
		context.meshes[mesh.index].layout != vertexLayoutOf(key) ||
		context.meshes[mesh.index].vertexCount != count ||
		context.meshes[mesh.index].isIndexed() != geometry.shape.source.isIndexed() ||
		count < 1 ||
		geometry.shape.source.vertices.length != count * geometry.shape.source.stride() ||
		geometry.shape.influences.joints.length != count * 4 ||
		geometry.shape.influences.weights.length != count * 4 ||
		context.meshData[mesh.index].vertices.length != geometry.shape.source.vertices.length ||
		context.meshData[mesh.index].indexCount() != geometry.shape.source.indexCount() ||
		context.meshes[mesh.index].index32 != (geometry.shape.source.wideIndices !== null) ||
		context.meshData[mesh.index].hasSkin != geometry.shape.source.hasSkin ||
		context.meshData[mesh.index].hasUvs != geometry.shape.source.hasUvs ||
		context.meshData[mesh.index].hasTangents != geometry.shape.source.hasTangents ||
		context.meshData[mesh.index].hasUvB != geometry.shape.source.hasUvB ||
		total != (geometry.shape.source.isIndexed() ? geometry.shape.source.indexCount() : count)) {
		return Result.err(SceneError.SkinMesh);
	}
	const base: int32 = range === null ? 0 : range.base;
	const elements: int32 = range === null ? total : range.count;
	if (base < 0 || elements < 0 || base % 3 != 0 || elements % 3 != 0 ||
		base > total || elements > total - base) { return Result.err(SceneError.DrawRange); }
	for (let i = 0; i < geometry.shape.source.vertices.length; i++) {
		if (context.meshData[mesh.index].vertices[i] != geometry.shape.source.vertices[i]) {
			return Result.err(SceneError.SkinMesh);
		}
	}
	for (let i = 0; i < geometry.shape.source.indexCount(); i++) {
		if (context.meshData[mesh.index].indexAt(i) != geometry.shape.source.indexAt(i)) {
			return Result.err(SceneError.SkinMesh);
		}
	}
	const stride: int32 = geometry.shape.source.stride();
	for (let element = base; element < base + elements; element++) {
		const sourceIndex: uint32 = geometry.shape.source.isIndexed()
			? geometry.shape.source.indexAt(element) : (element as uint32);
		if (sourceIndex >= (count as uint32)) { return Result.err(SceneError.SkinMesh); }
		const vertex: int32 = sourceIndex as int32;
		for (let influence = 0; influence < 4; influence++) {
			const at: int32 = vertex * 4 + influence;
			if (geometry.shape.source.vertices[vertex * stride + stride - 4 + influence] !=
				geometry.shape.influences.weights[at]) {
				return Result.err(SceneError.SkinMesh);
			}
			if (geometry.shape.influences.weights[at] == 0) { continue; }
			const slot: float32 =
				geometry.shape.source.vertices[vertex * stride + stride - 8 + influence];
			if (!Number.isFinite(slot) || slot < 0 ||
				slot >= geometry.pose.palettes[palette].joints.length || Math.floor(slot) != slot ||
				geometry.pose.palettes[palette].joints[slot as int32] !=
				geometry.shape.influences.joints[at]) {
				return Result.err(SceneError.SkinMesh);
			}
		}
	}
	return Result.ok(total);
}

export function addLodMeshNode(
	scene: Scene3D, parent: NodeId3D | null, local: Transform3D,
	mesh: MeshId, material: MaterialId, config: Readonly<MeshLod>, ranges: Readonly<MeshLodRanges>,
	slot: int32,
): Result<NodeId3D, SceneError> {
	scene.requireOpen("addLodMeshNode");
	scene.context.requireOpen("addLodMeshNode");
	const pick: MeshLodPick = try lodPickOf(scene.context, mesh, config, ranges, slot);
	const first = try firstRange(pick);
	const node: NodeId3D = try addMeshNode(scene, parent, local, mesh, material);
	const row: int32 = scene.nodes[node.index].payload;
	scene.meshes[row].range = first;
	scene.meshes[row].lod = pick;
	return Result.ok(node);
}

export function addLodSkinMeshNode(
	scene: Scene3D, parent: NodeId3D | null, local: Transform3D,
	mesh: MeshId, material: MaterialId, geometry: SkinGeometry, palette: int32,
	config: Readonly<MeshLod>, ranges: Readonly<MeshLodRanges>, slot: int32,
): Result<NodeId3D, SceneError> {
	scene.requireOpen("addLodSkinMeshNode");
	scene.context.requireOpen("addLodSkinMeshNode");
	const pick: MeshLodPick = try lodPickOf(scene.context, mesh, config, ranges, slot);
	const _valid: int32 =
		try validateSkinNode(scene, mesh, material, geometry, palette, null, pick);
	const first = try firstRange(pick);
	const node: NodeId3D =
		try addSkinMeshNode(scene, parent, local, mesh, material, geometry, palette, first);
	scene.meshes[scene.nodes[node.index].payload].lod = pick;
	return Result.ok(node);
}

function firstRange(pick: Readonly<MeshLodPick>): Result<DrawRange, SceneError> {
	const first = pick.ranges.rangeAt(pick.material, 0);
	if (!first.ok) { return Result.err(SceneError.MeshLod); }
	return Result.ok({ base: first.value.base, count: first.value.count });
}

function lodPickOf(
	context: DrawContext, mesh: MeshId, config: Readonly<MeshLod>,
	ranges: Readonly<MeshLodRanges>, slot: int32,
): Result<MeshLodPick, SceneError> {
	if (!context.hasMesh(mesh)) { return Result.err(meshError(context, mesh)); }
	if (config.lodCount != ranges.lodCount ||
		context.meshes[mesh.index].elementCount() != ranges.elementCount) {
		return Result.err(SceneError.MeshLod);
	}
	const first = ranges.rangeAt(slot, 0);
	if (!first.ok) { return Result.err(SceneError.MeshLod); }
	if (!config.select(0.0).ok) { return Result.err(SceneError.MeshLod); }
	let thresholds: Vec<float64> = [];
	for (const threshold of config.thresholds) { thresholds.push(threshold); }
	let levels: Vec<MeshLodRange> = [];
	for (const range of ranges.ranges) { levels.push(range); }
	return Result.ok({
		config: {
			lodCount: config.lodCount, thresholds: move thresholds,
			cullingScreenRatio: config.cullingScreenRatio,
		},
		ranges: {
			lodCount: ranges.lodCount, materialCount: ranges.materialCount,
			elementCount: ranges.elementCount, ranges: move levels,
		},
		material: slot,
		localOriginRadius: context.meshData[mesh.index].bounds.boundingRadius(),
		forcedLod: -1,
		inheritLod: false,
	});
}

export function setForcedLod(scene: Scene3D, id: NodeId3D, level: int32): Result<void, SceneError> {
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "setForcedLod");
	const lod = scene.meshes[scene.nodes[node].payload].lod;
	if (lod === null || level < -1) { return Result.err(SceneError.MeshLod); }
	lod.forcedLod = level;
	return Result.ok(null);
}

export function setInheritLod(
	scene: Scene3D, id: NodeId3D, inherit: boolean,
): Result<void, SceneError> {
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "setInheritLod");
	const lod = scene.meshes[scene.nodes[node].payload].lod;
	if (lod === null) { return Result.err(SceneError.MeshLod); }
	lod.inheritLod = inherit;
	scene.structureChanged = true;
	return Result.ok(null);
}

const NO_RATIO_SOURCE: int32 = -1;

function lodSourceOf(scene: Scene3D, payload: int32, inherited: int32): int32 | null {
	if (inherited == NO_RATIO_SOURCE || scene.meshes[payload].lod === null) { return null; }
	return inherited;
}

function ratioSourceBelow(scene: Scene3D, payload: int32, item: int32, inherited: int32): int32 {
	if (inherited != NO_RATIO_SOURCE) { return inherited; }
	const lod = scene.meshes[payload].lod;
	return lod !== null && lod.passesRatioDown() ? item : NO_RATIO_SOURCE;
}

export function addSkinMeshNode(
	scene: Scene3D, parent: NodeId3D | null, local: Transform3D,
	mesh: MeshId, material: MaterialId, geometry: SkinGeometry,
	palette: int32, range: DrawRange | null,
): Result<NodeId3D, SceneError> {
	scene.requireOpen("addSkinMeshNode");
	scene.context.requireOpen("addSkinMeshNode");
	const _valid: int32 = try validateSkinMesh(scene, mesh, material, geometry, palette, range);
	const node: NodeId3D = try addMeshNode(scene, parent, local, mesh, material);
	const row: int32 = scene.nodes[node.index].payload;
	scene.meshes[row].skinGeometry = geometry;
	scene.meshes[row].skinPalette = palette;
	scene.meshes[row].range = range;
	geometry.pose.attachSkin();
	scene.skinNodes += 1;
	return Result.ok(node);
}

export function addOutlineNode(
	scene: Scene3D, id: NodeId3D, material: MaterialId,
): Result<NodeId3D, SceneError> {
	scene.requireOpen("addOutlineNode");
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "addOutlineNode");
	const shown: MeshInstance = scene.meshes[scene.nodes[node].payload];
	if (shown.lod !== null) { return Result.err(SceneError.MeshLod); }
	if (shown.morph !== null || shown.instances !== null) {
		console.log(`void3d: addOutlineNode on node ${node}, which draws morphed or ` +
			"instanced geometry its outline would not follow");
		unreachable;
	}
	const geometry = shown.skinGeometry;
	if (geometry !== null) {
		return addSkinMeshNode(scene, id, Transform3D.identity(), shown.mesh, material, geometry,
			shown.skinPalette, shown.range);
	}
	const child: NodeId3D =
		try addMeshNode(scene, id, Transform3D.identity(), shown.mesh, material);
	scene.meshes[scene.nodes[child.index].payload].range = shown.range;
	return Result.ok(child);
}

// Weights start published, so a node never draws the base by accident.
export function bindSceneMorph(
	data: Readonly<MorphData>, weights: Readonly<Span<float32>>,
): Result<SceneMorph, MorphGeometryError> {
	let geometry = try MorphGeometry.bindMorphGeometry(data);
	const _published: int32 = try publishMorphGeometry(geometry, weights);
	return Result.ok({ geometry: move geometry });
}

// Publishes a new revision; the scene mirrors it at its next refresh, collect or pick.
export function setMorphWeights(
	morph: SceneMorph, weights: Readonly<Span<float32>>,
): Result<int32, MorphGeometryError> {
	return publishMorphGeometry(morph.geometry, weights);
}

function validateMorphMesh(
	scene: Scene3D, mesh: MeshId, material: MaterialId, morph: SceneMorph, primitive: int32,
	skinned: boolean,
): Result<int32, MorphNodeError> {
	const context = scene.context;
	if (!context.hasMesh(mesh)) {
		return Result.err(context.issuedMesh(mesh)
			? MorphNodeError.StaleMesh : MorphNodeError.ForeignMesh);
	}
	if (!context.hasMaterial(material)) {
		return Result.err(context.issuedMaterial(material)
			? MorphNodeError.StaleMaterial : MorphNodeError.ForeignMaterial);
	}
	if (primitive < 0 || primitive >= (morph.geometry.meshes.length as int32)) {
		return Result.err(MorphNodeError.Primitive);
	}
	if (!morph.geometry.ready) { return Result.err(MorphNodeError.Unpublished); }
	const index: int32 = mesh.index;
	if (context.meshData[index].hasSkin != skinned ||
		morph.geometry.meshes[primitive].hasSkin != skinned) {
		return Result.err(MorphNodeError.Skin);
	}
	if (context.meshStorage[index] == VertexStorage.Immutable ||
		context.meshHolders[index] != 1 || context.meshPins[index] != 0 ||
		context.meshData[index].vertices.length !=
			morph.geometry.meshes[primitive].vertices.length ||
		context.meshData[index].indexCount() != morph.geometry.meshes[primitive].indexCount() ||
		context.meshData[index].hasUvs != morph.geometry.meshes[primitive].hasUvs ||
		context.meshData[index].hasTangents != morph.geometry.meshes[primitive].hasTangents ||
		context.meshData[index].hasUvB != morph.geometry.meshes[primitive].hasUvB) {
		return Result.err(MorphNodeError.Mesh);
	}
	for (let i = 0; i < morph.geometry.meshes[primitive].indexCount(); i++) {
		if (context.meshData[index].indexAt(i) != morph.geometry.meshes[primitive].indexAt(i)) {
			return Result.err(MorphNodeError.Mesh);
		}
	}
	return Result.ok(index);
}

// `mesh` must be a private dynamic mesh (draw.ms addDynamicMeshData) held once by the caller;
// the node takes that hold and lets go of it, with its pin, when it is removed.
export function addMorphMeshNode(
	scene: Scene3D, parent: NodeId3D | null, local: Transform3D,
	mesh: MeshId, material: MaterialId, morph: SceneMorph, primitive: int32,
): Result<NodeId3D, MorphNodeError> {
	scene.requireOpen("addMorphMeshNode");
	scene.context.requireOpen("addMorphMeshNode");
	const _valid: int32 = try validateMorphMesh(scene, mesh, material, morph, primitive, false);
	const added: Result<NodeId3D, SceneError> = addMeshNode(scene, parent, local, mesh, material);
	if (!added.ok) { return Result.err(MorphNodeError.Scene); }
	const node: NodeId3D = added.value;
	const row: int32 = scene.nodes[node.index].payload;
	scene.meshes[row].morph = morph;
	scene.meshes[row].morphPrimitive = primitive;
	scene.morphNodes += 1;
	return Result.ok(node);
}

// A morph node whose private dynamic mesh has the skin layout: the CPU deforms the primitive by
// the weights, the GPU skins that by the palette, and the skin geometry that bounds, culls and
// picks the node skins the same morphed vertices (glTF 2.0 section 3.7.3.3: morph targets,
// then skin).
// Every part of one skin mesh holds a mesh of its own, since a node holds its mesh once.
export function addSkinMorphMeshNode(
	scene: Scene3D, parent: NodeId3D | null, local: Transform3D,
	mesh: MeshId, material: MaterialId, geometry: SkinGeometry,
	palette: int32, range: DrawRange | null, morph: SceneMorph, primitive: int32,
): Result<NodeId3D, MorphNodeError> {
	scene.requireOpen("addSkinMorphMeshNode");
	scene.context.requireOpen("addSkinMorphMeshNode");
	const _valid: int32 = try validateMorphMesh(scene, mesh, material, morph, primitive, true);
	const skin: Result<int32, SceneError> =
		validateSkinMesh(scene, mesh, material, geometry, palette, range);
	if (!skin.ok) { return Result.err(MorphNodeError.SkinMesh); }
	if (morph.geometry.meshes[primitive].vertices.length != geometry.shape.source.vertices.length) {
		return Result.err(MorphNodeError.SkinMesh);
	}
	const added: Result<NodeId3D, SceneError> = addMeshNode(scene, parent, local, mesh, material);
	if (!added.ok) { return Result.err(MorphNodeError.Scene); }
	const node: NodeId3D = added.value;
	const row: int32 = scene.nodes[node.index].payload;
	scene.meshes[row].skinGeometry = geometry;
	scene.meshes[row].skinPalette = palette;
	scene.meshes[row].range = range;
	scene.meshes[row].morph = morph;
	scene.meshes[row].morphPrimitive = primitive;
	geometry.pose.attachSkin();
	scene.skinNodes += 1;
	scene.morphNodes += 1;
	return Result.ok(node);
}

// h3d.scene.Light: an object whose payload is a light rather than a drawable. Named with the
// Node suffix for the same reason as `addMeshNode` (the compiler card above).
export function addLightNode(
	scene: Scene3D,
	parent: NodeId3D | null,
	local: Transform3D,
	light: LightInstance,
): NodeId3D {
	const under: int32 = parentRow(scene, parent, "addLightNode");
	const payload: int32 = scene.lights.length as int32;
	scene.lights.push(light);
	const id: NodeId3D = newSlot(scene, NodeKind.Light, under, payload, local);
	scene.lightOwners.push(id.index);
	linkChild(scene, under, id.index);
	return id;
}

export function addCameraNode(
	scene: Scene3D,
	parent: NodeId3D | null,
	local: Transform3D,
	camera: Camera3D,
): NodeId3D {
	const under: int32 = parentRow(scene, parent, "addCameraNode");
	const id: NodeId3D = newSlot(scene, NodeKind.Group, under, NO_NODE_3D, local);
	scene.cameras.push({ node: id, camera: camera, layers: DEFAULT_LAYERS });
	linkChild(scene, under, id.index);
	return id;
}

// A camera node posed by the camera's own position, yaw and pitch (or its orientation), under
// `parent`: the pose is written once, into the node, and `cameraViewOf` reads it from there.
// The position is the node's local one, so under a moved parent it is parent-local, not world.
// Bevy's `Camera3d` beside a `Transform` is two components the caller keeps in step; here the
// constructor does it. A later `setLocal` on the node moves the camera and leaves the binding's
// yaw, pitch and position stale: read the pose through `cameraViewOf`, never from the binding.
export function addCameraAt(
	scene: Scene3D,
	parent: NodeId3D | null,
	camera: Camera3D,
): NodeId3D {
	const pose: Transform3D = {
		...Transform3D.identity(),
		position: camera.position,
		rotation: rotationOfBasis(camera.basisOf()),
	};
	return addCameraNode(scene, parent, pose, camera);
}

function cameraRow(scene: Scene3D, id: NodeId3D, call: string): int32 {
	const _live: int32 = scene.liveRow(id, call);
	for (let i = 0; i < (scene.cameras.length as int32); i++) {
		if (scene.cameras[i].node == id) { return i; }
	}
	return stopOnUnboundCamera(id, call);
}

function stopOnUnboundCamera(id: NodeId3D, call: string): int32 {
	console.log(`void3d: ${call} on node ${id.index} without a camera binding`);
	unreachable;
}

export function setCameraOf(scene: Scene3D, id: NodeId3D, camera: Camera3D): void {
	const row: int32 = cameraRow(scene, id, "setCameraOf");
	scene.cameras[row].camera = camera;
}

export function setActiveCamera(scene: Scene3D, id: NodeId3D | null): void {
	scene.requireOpen("setActiveCamera");
	if (id !== null) {
		const _camera: int32 = cameraRow(scene, id, "setActiveCamera");
	}
	const active: NodeId3D | null = scene.activeCamera;
	if (id === null ? active === null : active !== null && active.index == id.index &&
		active.generation == id.generation) {
		return;
	}
	scene.activeCamera = id;
	markStructureChanged(scene);
}

export function cameraOf(scene: Scene3D, fallback: Camera3D): Result<Camera3D, CameraError> {
	scene.requireOpen("cameraOf");
	const active: NodeId3D | null = scene.activeCamera;
	if (active === null) { return Result.ok(fallback); }
	return cameraViewOf(scene, active);
}

export function cameraViewOf(scene: Scene3D, id: NodeId3D): Result<Camera3D, CameraError> {
	scene.requireOpen("cameraViewOf");
	if (!scene.isLive(id)) { return Result.err(CameraError.StaleCameraNode); }
	if (!connectedRow(scene, id.index)) { return Result.err(CameraError.DetachedCameraNode); }
	const _synced: int32 = syncWorld(scene);
	const row: int32 = cameraRow(scene, id, "cameraViewOf");
	return Camera3D.fromWorld(scene.worlds[id.index], scene.cameras[row].camera);
}

export function setCameraLayers(scene: Scene3D, id: NodeId3D, layers: uint32): void {
	const row: int32 = cameraRow(scene, id, "setCameraLayers");
	scene.cameras[row].layers = layers;
	markStructureChanged(scene);
}

export function cameraLayersOf(scene: Scene3D, id: NodeId3D): uint32 {
	return scene.cameras[cameraRow(scene, id, "cameraLayersOf")].layers;
}

function activeLayers(scene: Scene3D): uint32 {
	const active: NodeId3D | null = scene.activeCamera;
	if (active === null || !scene.isLive(active)) { return DEFAULT_LAYERS; }
	return scene.cameras[cameraRow(scene, active, "collectDrawList")].layers;
}

function forgetCamera(scene: Scene3D, index: int32): void {
	for (let i = 0; i < (scene.cameras.length as int32); i++) {
		if (scene.cameras[i].node.index != index) { continue; }
		scene.cameras[i] = scene.cameras[(scene.cameras.length as int32) - 1];
		scene.cameras.pop();
		return;
	}
}

function unlink(scene: Scene3D, index: int32): void {
	const parent: int32 = scene.parents[index];
	if (parent == NO_NODE_3D) { return; }
	const count: int32 = scene.nodes[parent].children.length as int32;
	for (let i = 0; i < count; i++) {
		if (scene.nodes[parent].children[i] != index) { continue; }
		for (let j = i; j < count - 1; j++) {
			scene.nodes[parent].children[j] = scene.nodes[parent].children[j + 1];
		}
		scene.nodes[parent].children.pop();
		break;
	}
	scene.parents[index] = NO_NODE_3D;
}

function stopOnMove(call: string, reason: string): void {
	console.log(`void3d: ${call} ${reason}`);
	unreachable;
}

function placeNode(
	scene: Scene3D, parent: NodeId3D, node: NodeId3D, before: NodeId3D | null, call: string,
): void {
	scene.requireOpen(call);
	scene.requireOwn(parent, call);
	scene.requireOwn(node, call);
	const under: int32 = scene.liveRow(parent, call);
	const row: int32 = scene.liveRow(node, call);
	if (row == scene.root) { stopOnMove(call, "asked to attach the scene root"); }
	for (let at = under; at != NO_NODE_3D; at = scene.parents[at]) {
		if (at == row) { stopOnMove(call, "would form a cycle"); }
	}
	if (before !== null) {
		scene.requireOwn(before, call);
		const target: int32 = scene.liveRow(before, call);
		if (scene.parents[target] != under) {
			stopOnMove(call, "before node has another parent");
		}
		if (target == row) { return; }
	}
	unlink(scene, row);
	let position: int32 = scene.nodes[under].children.length as int32;
	if (before !== null) {
		for (let i = 0; i < position; i++) {
			if (scene.nodes[under].children[i] == before.index) { position = i; break; }
		}
	}
	const tail: int32 = scene.nodes[under].children.length as int32;
	scene.nodes[under].children.push(row);
	for (let i = tail; i > position; i--) {
		scene.nodes[under].children[i] = scene.nodes[under].children[i - 1];
	}
	scene.nodes[under].children[position] = row;
	scene.parents[row] = under;
	scene.flags[row] = scene.flags[row].incl(NodeFlag.PosChanged);
	scene.markMoved(row);
	if (!connectedRow(scene, under)) {
		const count: int32 = collectSubtree(scene, row);
		for (let i = 0; i < count; i++) {
			const child: int32 = scene.stack[i];
			scene.resetWorld(child);
			scene.flags[child] = scene.flags[child].incl(NodeFlag.PosChanged);
		}
	}
	markStructureChanged(scene);
}

export function attach(scene: Scene3D, parent: NodeId3D, node: NodeId3D): void {
	placeNode(scene, parent, node, null, "attach");
}

// The node and its subtree leave the drawn tree without being freed, as a node addGroup made with no parent.
export function detach(scene: Scene3D, id: NodeId3D): void {
	scene.requireOpen("detach");
	scene.requireOwn(id, "detach");
	const row: int32 = scene.liveRow(id, "detach");
	if (row == scene.root) { stopOnMove("detach", "asked to detach the scene root"); }
	if (scene.parents[row] == NO_NODE_3D) { return; }
	unlink(scene, row);
	const count: int32 = collectSubtree(scene, row);
	for (let i = 0; i < count; i++) {
		const child: int32 = scene.stack[i];
		scene.resetWorld(child);
		scene.flags[child] = scene.flags[child].incl(NodeFlag.PosChanged);
	}
	scene.posChanged = true;
	markStructureChanged(scene);
}

export function insertBefore(
	scene: Scene3D, parent: NodeId3D, node: NodeId3D, before: NodeId3D,
): void {
	placeNode(scene, parent, node, before, "insertBefore");
}

// A mesh node unpins its mesh and material; remove checked the pins first (checkPins). A freed id
// holds no pin: whoever freed it took the node's.
function releasePayload(scene: Scene3D, index: int32): void {
	const context: DrawContext = scene.context;
	const row: int32 = scene.nodes[index].payload;
	match (scene.nodes[index].kind) {
		NodeKind.Mesh => {
			const instance: MeshInstance = scene.meshes[row];
			const skin = instance.skinGeometry;
			if (skin !== null) {
				scene.skinNodes -= 1;
				skin.pose.detachSkin();
			}
			if (context.hasMesh(instance.mesh) && !unpinMesh(context, instance.mesh).ok) {
				unreachable;
			}
			const run = instance.instances;
			if (run !== null && context.hasMesh(run.stream) && !unpinMesh(context, run.stream).ok) {
				unreachable;
			}
			if (run !== null) {
				scene.instancedNodes.splice(scene.instancedNodes.indexOf(index) as int32, 1);
			}
			if (instance.morph !== null) {
				scene.morphNodes -= 1;
				if (context.hasMesh(instance.mesh) && !releaseMesh(context, instance.mesh).ok) {
					unreachable;
				}
			}
			const material: MaterialId = instance.material;
			if (context.hasMaterial(material) && !unpinMaterial(context, material).ok) {
				unreachable;
			}
			const last: int32 = (scene.meshes.length as int32) - 1;
			const mover: int32 = scene.meshOwners[last];
			scene.meshes[row] = scene.meshes[last];
			scene.meshOwners[row] = mover;
			scene.nodes[mover].payload = row;
			scene.meshes.pop();
			scene.meshOwners.pop();
		},
		NodeKind.Light => {
			const last: int32 = (scene.lights.length as int32) - 1;
			const mover: int32 = scene.lightOwners[last];
			scene.lights[row] = scene.lights[last];
			scene.lightOwners[row] = mover;
			scene.nodes[mover].payload = row;
			scene.lights.pop();
			scene.lightOwners.pop();
		},
		NodeKind.Group => { forgetCamera(scene, index); },
	};
	scene.nodes[index].payload = NO_NODE_3D;
}

// `index` and every node under it into scene.stack, parents before children; answers how many.
function collectSubtree(scene: Scene3D, index: int32): int32 {
	scene.stack[0] = index;
	let read: int32 = 0;
	let written: int32 = 1;
	while (read < written) {
		const at: int32 = scene.stack[read];
		read = read + 1;
		for (const child of scene.nodes[at].children) {
			scene.stack[written] = child;
			written = written + 1;
		}
	}
	return written;
}

// Every live mesh and material of the mesh nodes among the first `count` in scene.stack has a pin
// for each node about to let one go.
function checkPins(scene: Scene3D, count: int32, call: string): void {
	const context: DrawContext = scene.context;
	let covered: boolean = true;
	for (let k = 0; k < count; k++) {
		const node: int32 = scene.stack[k];
		if (scene.nodes[node].kind != NodeKind.Mesh) { continue; }
		const instance: MeshInstance = scene.meshes[scene.nodes[node].payload];
		if (!tallyMeshPin(context, instance.mesh)) { covered = false; }
		if (!tallyMaterialPin(context, instance.material)) { covered = false; }
		const run = instance.instances;
		if (run !== null && !tallyMeshPin(context, run.stream)) { covered = false; }
	}
	for (let k = 0; k < count; k++) {
		const node: int32 = scene.stack[k];
		if (scene.nodes[node].kind != NodeKind.Mesh) { continue; }
		const instance: MeshInstance = scene.meshes[scene.nodes[node].payload];
		clearMeshTally(context, instance.mesh);
		clearMaterialTally(context, instance.material);
		const run = instance.instances;
		if (run !== null) { clearMeshTally(context, run.stream); }
	}
	if (!covered) { stopOnPinTaken(call); }
}

function stopOnPinTaken(call: string): void {
	console.log(`void3d: ${call} found a node's pin taken through the context`);
	unreachable;
}

// Frees `id` and everything under it; their ids go stale (slots.ms), and each mesh node unpins its
// mesh and material.
export function remove(scene: Scene3D, id: NodeId3D): int32 {
	return removeNode(scene, id, "remove");
}

function removeNode(scene: Scene3D, id: NodeId3D, call: string): int32 {
	const row: int32 = scene.liveRow(id, call);
	if (row == scene.root) {
		console.log("void3d: remove asked of the scene root; removeChildren empties it");
		unreachable;
	}
	const count: int32 = collectSubtree(scene, row);
	checkPins(scene, count, call);
	unlink(scene, id.index);
	for (let k = 0; k < count; k++) {
		const index: int32 = scene.stack[k];
		scene.nodes[index].children = [];
		scene.parents[index] = NO_NODE_3D;
		if ((scene.follows.length as int32) > 0) { forgetFollows(scene, index); }
		scene.retargetRests.delete(index);
		scene.cullingColliders.delete(index);
		releasePayload(scene, index);
		vacate(scene.slots, index);
	}
	markStructureChanged(scene);
	return count;
}

// h3d.scene.Object.removeChildren: every node under `id` goes, and `id` stays.
export function removeChildren(scene: Scene3D, id: NodeId3D): int32 {
	return emptyRow(scene, scene.liveRow(id, "removeChildren"), "removeChildren");
}

function emptyRow(scene: Scene3D, row: int32, call: string): int32 {
	let removed: int32 = 0;
	while ((scene.nodes[row].children.length as int32) > 0) {
		const child: NodeId3D = scene.nodeIdAt(scene.nodes[row].children[0]);
		removed = removed + removeNode(scene, child, call);
	}
	return removed;
}

// Heaps' `posChanged`: writing a transform marks only this node, and the descent propagates it.
export function setLocal(scene: Scene3D, id: NodeId3D, local: Transform3D): void {
	const row: int32 = scene.liveRow(id, "setLocal");
	scene.locals[row] = local;
	scene.flags[row] = scene.flags[row].incl(NodeFlag.PosChanged);
	scene.markMoved(row);
}

// h3d.anim.Skin.Joint.retargetAnim: an animation moves the node with the translation it has now,
// its default, and takes only the clip's rotation and scale, so a clip made for one skeleton plays
// on another of other proportions.
export function setRetargetAnim(scene: Scene3D, id: NodeId3D, retarget: boolean): void {
	const row: int32 = scene.liveRow(id, "setRetargetAnim");
	if (retarget) {
		scene.retargetRests.set(row, scene.locals[row].position);
	} else {
		scene.retargetRests.delete(row);
	}
}

// setLocal for an animation's pose, which a retargeted node takes without its translation. A clip
// that writes a node the value it has moves nothing, so a held pose costs no walk, skin or upload.
export function setAnimatedLocal(scene: Scene3D, id: NodeId3D, pose: Transform3D): void {
	const row: int32 = scene.liveRow(id, "setAnimatedLocal");
	const rest: Vec3 | null =
		scene.retargetRests.size == 0 ? null : scene.retargetRests.get(row);
	const local: Transform3D = rest === null ? pose : { ...pose, position: rest };
	if (scene.locals[row] == local) { return; }
	setLocal(scene, id, local);
}

function markMoved(this scene: Scene3D, row: int32): void {
	scene.posChanged = true;
	scene.moved.push(row);
}

export function setVisible(scene: Scene3D, id: NodeId3D, visible: boolean): void {
	const row: int32 = scene.liveRow(id, "setVisible");
	const flags: BitSet<NodeFlag> = scene.flags[row];
	scene.flags[row] = visible ?
		flags.incl(NodeFlag.Visible) :
		flags.excl(NodeFlag.Visible);
	// Visibility does not move anything, so the world matrices stay valid; only the draw list
	// changes, and `collect` reads the flag as it walks.
	markStructureChanged(scene);
}

// Heaps' `culled`, written through the scene so the draw list hears of it, like Bevy's change
// detection: rewriting the value a node already holds leaves the list's shape alone. A culled
// node emits nothing itself and its children are still walked, unless `setInheritCulled`.
export function setCulled(scene: Scene3D, id: NodeId3D, culled: boolean): void {
	const row: int32 = scene.liveRow(id, "setCulled");
	const flags: BitSet<NodeFlag> = scene.flags[row];
	if (flags.has(NodeFlag.Culled) == culled) { return; }
	scene.flags[row] = culled ? flags.incl(NodeFlag.Culled) : flags.excl(NodeFlag.Culled);
	markStructureChanged(scene);
}

export function setInheritCulled(scene: Scene3D, id: NodeId3D, inherit: boolean): void {
	const row: int32 = scene.liveRow(id, "setInheritCulled");
	const flags: BitSet<NodeFlag> = scene.flags[row];
	if (flags.has(NodeFlag.InheritCulled) == inherit) { return; }
	scene.flags[row] = inherit ?
		flags.incl(NodeFlag.InheritCulled) :
		flags.excl(NodeFlag.InheritCulled);
	markStructureChanged(scene);
}

// h3d.scene.Object.cullingCollider's setter (Object.hx:165-170), in world space: the shape the
// node's draw items, and the draw items of the descendants that inherit it, are culled by in place
// of their mesh bounds, against the camera and every light frustum. `null` clears it. The
// collider is the author's to keep in step with the node's motion.
export function setCullingCollider(
	scene: Scene3D, id: NodeId3D, collider: CullingCollider | null,
): void {
	const row: int32 = scene.liveRow(id, "setCullingCollider");
	if (collider === null) {
		scene.cullingColliders.delete(row);
	} else {
		const valid = validateCullingCollider(collider);
		if (!valid.ok) { stopOnBadCollider(valid.error); }
		scene.cullingColliders.set(row, collider);
	}
	const count: int32 = collectSubtree(scene, row);
	for (let k = 0; k < count; k++) { scene.markItemDirty(scene.stack[k]); }
}

function stopOnBadCollider(error: CullingColliderError): void {
	console.log(`void3d: setCullingCollider refuses a ${error.toString()} collider`);
	unreachable;
}

export function cullingColliderOf(this scene: Scene3D, id: NodeId3D): CullingCollider | null {
	return scene.cullingColliders.get(scene.liveRow(id, "cullingColliderOf"));
}

// Object.syncRec's rule (Object.hx:802-811) as a function of the tree: a node's own collider
// wins; otherwise it takes the one its nearest ancestor with a collider passes down, and an
// ancestor passes its collider down only while inheritCulled is set (Object.hx:109, 163).
function cullingColliderFor(this scene: Scene3D, index: int32): CullingCollider | null {
	if (scene.cullingColliders.size == 0) { return null; }
	const own: CullingCollider | null = scene.cullingColliders.get(index);
	if (own !== null) { return own; }
	let at: int32 = scene.parents[index];
	while (at != NO_NODE_3D) {
		if (scene.flags[at].has(NodeFlag.InheritCulled)) {
			const passed: CullingCollider | null = scene.cullingColliders.get(at);
			if (passed !== null) { return passed; }
		}
		at = scene.parents[at];
	}
	return null;
}

export function setLayers(scene: Scene3D, id: NodeId3D, layers: uint32): void {
	const row: int32 = scene.liveRow(id, "setLayers");
	scene.nodes[row].layers = layers;
	markStructureChanged(scene);
}

// three.js `Object3D.renderOrder`: written like a transform, not like a layer. The draw list
// keeps its shape, so `refresh`'s in-place pass copies the value into the item next frame.
export function setRenderOrder(scene: Scene3D, id: NodeId3D, order: int32): void {
	const row: int32 = scene.liveRow(id, "setRenderOrder");
	scene.nodes[row].renderOrder = order;
	scene.markItemDirty(row);
}

export function renderOrderOf(this scene: Scene3D, id: NodeId3D): int32 {
	return scene.nodes[scene.liveRow(id, "renderOrderOf")].renderOrder;
}

export function setLayer(scene: Scene3D, id: NodeId3D, layer: int32): void {
	setLayers(scene, id, layerBit(layer));
}

export function enableLayer(scene: Scene3D, id: NodeId3D, layer: int32): void {
	setLayers(scene, id, layersEnable(scene.layersOf(id), layer));
}

export function disableLayer(scene: Scene3D, id: NodeId3D, layer: int32): void {
	setLayers(scene, id, layersDisable(scene.layersOf(id), layer));
}

export function toggleLayer(scene: Scene3D, id: NodeId3D, layer: int32): void {
	setLayers(scene, id, layersToggle(scene.layersOf(id), layer));
}

export function layersOf(this scene: Scene3D, id: NodeId3D): uint32 {
	return scene.nodes[scene.liveRow(id, "layersOf")].layers;
}

// h3d.scene.Interactive cut to a flag: a pickable node owns every hit on the meshes under it.
export function setPickable(scene: Scene3D, id: NodeId3D, pickable: boolean): void {
	const row: int32 = scene.liveRow(id, "setPickable");
	const flags: BitSet<NodeFlag> = scene.flags[row];
	scene.flags[row] = pickable ?
		flags.incl(NodeFlag.Pickable) :
		flags.excl(NodeFlag.Pickable);
}

// The node pins `mesh` and unpins the one it showed, unless that one was freed already; pinning
// first keeps a mesh swapped for itself alive.
export function setMeshOf(scene: Scene3D, id: NodeId3D, mesh: MeshId): Result<int32, SceneError> {
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "setMeshOf");
	const context: DrawContext = scene.context;
	context.requireOpen("setMeshOf");
	const row: int32 = scene.nodes[node].payload;
	const shown: MeshId = scene.meshes[row].mesh;
	if (scene.meshes[row].morph !== null) {
		console.log(
			"void3d: setMeshOf on a morph node, whose mesh is the instance's own dynamic one",
		);
		unreachable;
	}
	const lod = scene.meshes[row].lod;
	if (lod !== null && (!context.hasMesh(mesh) ||
		context.meshes[mesh.index].elementCount() != lod.ranges.elementCount)) {
		return Result.err(SceneError.MeshLod);
	}
	const geometry = scene.meshes[row].skinGeometry;
	if (geometry !== null) {
		const _valid: int32 = try validateSkinNode(scene, mesh, scene.meshes[row].material,
			geometry, scene.meshes[row].skinPalette, scene.meshes[row].range, lod);
	}
	const range = scene.meshes[row].range;
	if (geometry === null && lod === null && range !== null && context.hasMesh(mesh) &&
		!rangeFits(context, mesh, range)) {
		return Result.err(SceneError.DrawRange);
	}
	const holds: boolean = context.hasMesh(shown);
	if (holds && context.meshPinned(shown) < 1) { stopOnPinTaken("setMeshOf"); }
	if (!pinMesh(context, mesh).ok) { return Result.err(meshError(context, mesh)); }
	if (holds && !unpinMesh(context, shown).ok) { unreachable; }
	scene.meshes[row].mesh = mesh;
	scene.markItemDirty(node);
	return Result.ok(node);
}

export function setMaterialOf(
	scene: Scene3D, id: NodeId3D, material: MaterialId,
): Result<int32, SceneError> {
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "setMaterialOf");
	const context: DrawContext = scene.context;
	context.requireOpen("setMaterialOf");
	const row: int32 = scene.nodes[node].payload;
	const shown: MaterialId = scene.meshes[row].material;
	if (!context.hasMaterial(material)) { return Result.err(materialError(context, material)); }
	if (scene.meshes[row].instances !== null && !takesInstances(context, material)) {
		stopOnRowlessMaterial(node);
	}
	const geometry = scene.meshes[row].skinGeometry;
	if (geometry !== null) {
		const _valid: int32 = try validateSkinNode(scene, scene.meshes[row].mesh, material,
			geometry, scene.meshes[row].skinPalette, scene.meshes[row].range,
			scene.meshes[row].lod);
	}
	const holds: boolean = context.hasMaterial(shown);
	if (holds && context.materialPinned(shown) < 1) { stopOnPinTaken("setMaterialOf"); }
	if (!pinMaterial(context, material).ok) { unreachable; }
	if (holds && !unpinMaterial(context, shown).ok) { unreachable; }
	scene.meshes[row].material = material;
	scene.markItemDirty(node);
	return Result.ok(node);
}

// h3d.mat.Material's castShadows and receiveShadows for one mesh node: `false` keeps the node out
// of the shadow pass, or out of the shadow lookup, while its material stays shared with nodes that
// keep both. `true` leaves the choice to the material.
export function setCastShadows(scene: Scene3D, id: NodeId3D, cast: boolean): void {
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "setCastShadows");
	scene.meshes[scene.nodes[node].payload].notShadowCaster = !cast;
	scene.markItemDirty(node);
}

export function setReceiveShadows(scene: Scene3D, id: NodeId3D, receive: boolean): void {
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "setReceiveShadows");
	scene.meshes[scene.nodes[node].payload].notShadowReceiver = !receive;
	scene.markItemDirty(node);
}

function rangeFits(context: DrawContext, mesh: MeshId, range: DrawRange): boolean {
	const total: int32 = context.logicalElementCount(mesh.index);
	return range.base >= 0 && range.count >= 0 && range.base <= total &&
		range.count <= total - range.base;
}

// h3d.scene.Mesh's primitive range for a node whose LOD does not own it: `null` draws the whole
// mesh. A skin node's range passes the skin's own checks.
export function setMeshRange(
	scene: Scene3D, id: NodeId3D, range: DrawRange | null,
): Result<void, SceneError> {
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "setMeshRange");
	const context: DrawContext = scene.context;
	context.requireOpen("setMeshRange");
	const row: int32 = scene.nodes[node].payload;
	if (scene.meshes[row].lod !== null) { return Result.err(SceneError.MeshLod); }
	const mesh: MeshId = scene.meshes[row].mesh;
	if (!context.hasMesh(mesh)) { return Result.err(meshError(context, mesh)); }
	const geometry = scene.meshes[row].skinGeometry;
	if (geometry !== null) {
		const _valid: int32 = try validateSkinMesh(scene, mesh, scene.meshes[row].material,
			geometry, scene.meshes[row].skinPalette, range);
	} else if (range !== null && !rangeFits(context, mesh, range)) {
		return Result.err(SceneError.DrawRange);
	}
	scene.meshes[row].range = range;
	scene.markItemDirty(node);
	return Result.ok(null);
}

function stopOnRowlessMaterial(node: int32): void {
	console.log(`void3d: setMaterialOf on instanced node ${node} with a program that reads no ` +
		"instance rows; setMeshInstances(null) first");
	unreachable;
}

function takesInstances(context: DrawContext, material: MaterialId): boolean {
	const key = context.materials[material.index].program;
	return !key.skinned && readsInstanceRows(vertexLayoutOf(key));
}

// MeshBatch's instanced draw: the node draws its mesh once per row of `run`, a MeshInstances
// stream (draw.ms addStreamMesh, writeStream) whose rows hold world matrices, and pins the stream
// until it lets go of the run. `null` draws the node at its own world again. The run's count is
// the caller's to keep within what it wrote to the stream. The node is culled as one, by the
// union of its mesh bounds at each row (Instanced.addInstanceBounds), unless it has a culling
// collider, and pick names the row it hit.
export function setMeshInstances(
	scene: Scene3D, id: NodeId3D, run: InstanceRun | null,
): Result<void, InstanceError> {
	const node: int32 = scene.kindRow(id, NodeKind.Mesh, "setMeshInstances");
	const context: DrawContext = scene.context;
	context.requireOpen("setMeshInstances");
	const row: int32 = scene.nodes[node].payload;
	if (run !== null) {
		if (!context.hasMesh(run.stream)) {
			return Result.err(context.issuedMesh(run.stream) ?
				InstanceError.StaleStream : InstanceError.ForeignStream);
		}
		if (context.meshes[run.stream.index].layout != VertexLayout.MeshInstances) {
			return Result.err(InstanceError.NotAStream);
		}
		if (scene.meshes[row].skinGeometry !== null ||
			!takesInstances(context, scene.meshes[row].material)) {
			return Result.err(InstanceError.RowlessProgram);
		}
		const capacity: int32 = context.meshes[run.stream.index].instanceCapacity;
		if (run.first < 0 || run.count < 0 || run.first > capacity ||
			run.count > capacity - run.first) {
			return Result.err(InstanceError.PastCapacity);
		}
		if (!pinMesh(context, run.stream).ok) { unreachable; }
	}
	const shown = scene.meshes[row].instances;
	if (shown !== null && context.hasMesh(shown.stream)) {
		if (context.meshPinned(shown.stream) < 1) { stopOnPinTaken("setMeshInstances"); }
		if (!unpinMesh(context, shown.stream).ok) { unreachable; }
	}
	scene.meshes[row].instances = run;
	scene.meshes[row].instanceRevision = -1;
	const listed: int32 = scene.instancedNodes.indexOf(node) as int32;
	if (run === null && listed >= 0) { scene.instancedNodes.splice(listed, 1); }
	if (run !== null && listed < 0) { scene.instancedNodes.push(node); }
	if (run !== null) { countInstances(scene, row); }
	scene.markItemDirty(node);
	return Result.ok(null);
}

// The mesh bounds at each row of the run, as Heaps' MeshBatch adds each emitted instance's.
function countInstances(scene: Scene3D, row: int32): void {
	const run = scene.meshes[row].instances;
	if (run === null) { return; }
	const context: DrawContext = scene.context;
	const local: Bounds3D = context.meshData[scene.meshes[row].mesh.index].bounds;
	const rows = context.streamRows[run.stream.index];
	let bounds: Bounds3D = Bounds3D.empty();
	const last: int32 = Math.min(run.first + run.count,
		(rows.length as int32) / MESH_INSTANCE_STRIDE) as int32;
	if (!local.isEmpty()) {
		for (let r = run.first; r < last; r++) {
			addBounds(bounds, local.transformed(rowMatrix(rows, r)));
		}
	}
	scene.meshes[row].instanceBounds = bounds;
	scene.meshes[row].instanceLocal = local;
	scene.meshes[row].instanceRevision = context.streamRevisions[run.stream.index];
}

// A MeshInstances row (draw.ms writeWorldRow) as the world matrix it holds.
export function rowMatrix(rows: Readonly<Span<float32>>, row: int32): Mat4 {
	const b: int32 = row * MESH_INSTANCE_STRIDE;
	return {
		m11: rows[b], m21: rows[b + 1], m31: rows[b + 2], m41: rows[b + 3],
		m12: rows[b + 4], m22: rows[b + 5], m32: rows[b + 6], m42: rows[b + 7],
		m13: rows[b + 8], m23: rows[b + 9], m33: rows[b + 10], m43: rows[b + 11],
		m14: 0.0, m24: 0.0, m34: 0.0, m44: 1.0,
	};
}

// A stream written, or a mesh whose bounds changed, since a node last counted its rows marks the
// node's item for a rewrite.
function syncInstanceBounds(scene: Scene3D): void {
	for (const node of scene.instancedNodes) {
		const row: int32 = scene.nodes[node].payload;
		const run = scene.meshes[row].instances;
		if (run === null || !scene.context.hasMesh(run.stream)) { continue; }
		const local: Bounds3D = scene.context.meshData[scene.meshes[row].mesh.index].bounds;
		if (scene.context.streamRevisions[run.stream.index] == scene.meshes[row].instanceRevision &&
			sameBounds(local, scene.meshes[row].instanceLocal)) {
			continue;
		}
		countInstances(scene, row);
		scene.markItemDirty(node);
	}
}

// What an item is culled by: the node's collider, else an instanced node's rows' bounds.
function sameBounds(a: Readonly<Bounds3D>, b: Readonly<Bounds3D>): boolean {
	return a.min.x == b.min.x && a.min.y == b.min.y && a.min.z == b.min.z &&
		a.max.x == b.max.x && a.max.y == b.max.y && a.max.z == b.max.z;
}

function itemColliderFor(this scene: Scene3D, index: int32): CullingCollider | null {
	const own: CullingCollider | null = scene.cullingColliderFor(index);
	if (own !== null) { return own; }
	const row: int32 = scene.nodes[index].payload;
	if (scene.meshes[row].instances === null || scene.meshes[row].instanceBounds.isEmpty()) {
		return null;
	}
	return { shape: ColliderShape.Box, box: scene.meshes[row].instanceBounds };
}

// The flicker path: power moves every few frames, and `collectLights` re-reads it, so nothing
// else needs to hear about the change.
export function setLightPower(scene: Scene3D, id: NodeId3D, power: float32): void {
	const node: int32 = scene.kindRow(id, NodeKind.Light, "setLightPower");
	scene.lights[scene.nodes[node].payload].power = power;
}

export function setLightColor(scene: Scene3D, id: NodeId3D, color: Vec3): void {
	const node: int32 = scene.kindRow(id, NodeKind.Light, "setLightColor");
	scene.lights[scene.nodes[node].payload].color = color;
}

export function setLightRadius(scene: Scene3D, id: NodeId3D, radius: float32): void {
	const node: int32 = scene.kindRow(id, NodeKind.Light, "setLightRadius");
	scene.lights[scene.nodes[node].payload].radius = radius;
}

export function setLightPriority(scene: Scene3D, id: NodeId3D, priority: int32): void {
	const node: int32 = scene.kindRow(id, NodeKind.Light, "setLightPriority");
	scene.lights[scene.nodes[node].payload].priority = priority;
}

// SpotLight's angle and fallOff setters, RectangleLight's and CapsuleLight's sizes: read at the
// next collectLights, which refuses a shape out of range as it does one addLightNode was given.
export function setLightShape(scene: Scene3D, id: NodeId3D, shape: LightShape): void {
	const node: int32 = scene.kindRow(id, NodeKind.Light, "setLightShape");
	scene.lights[scene.nodes[node].payload].shape = shape;
}

// shadows.enabled's setter; collectLights keeps one caster per map.
export function setLightShadows(scene: Scene3D, id: NodeId3D, shadows: boolean): void {
	const node: int32 = scene.kindRow(id, NodeKind.Light, "setLightShadows");
	scene.lights[scene.nodes[node].payload].shadows = shadows;
}

// SpotLight.cookie's setter; NO_TEXTURE takes it off.
export function setLightCookie(scene: Scene3D, id: NodeId3D, cookie: TextureId): void {
	const node: int32 = scene.kindRow(id, NodeKind.Light, "setLightCookie");
	scene.lights[scene.nodes[node].payload].cookie = cookie;
}

export function setAmbient(scene: Scene3D, ambient: Vec3): void {
	if (scene.closed) { stopOnClosed("setAmbient"); }
	scene.ambientLight = ambient;
}

export function setName(scene: Scene3D, id: NodeId3D, name: string): void {
	const row: int32 = scene.liveRow(id, "setName");
	scene.nodes[row].name = name;
}

export function nameOf(this scene: Scene3D, id: NodeId3D): Result<string, SceneError> {
	if (!scene.isLive(id)) { return Result.err(SceneError.StaleNode); }
	return Result.ok(scene.nodes[id.index].name);
}

// h3d.scene.Object.getObjectByName: self first, then children in order, depth-first. A miss is
// an error rather than a null id, so a caller cannot quietly address the root by accident.
export function findByName(
	this scene: Scene3D,
	from: NodeId3D,
	name: string,
): Result<NodeId3D, SceneError> {
	if (!scene.isLive(from)) { return Result.err(SceneError.StaleNode); }
	let stack: Vec<int32> = [from.index];
	while ((stack.length as int32) > 0) {
		const last: int32 = (stack.length as int32) - 1;
		const index: int32 = stack[last];
		stack.pop();
		if (scene.nodes[index].name == name) {
			return Result.ok(scene.nodeIdAt(index));
		}
		const count: int32 = scene.nodes[index].children.length as int32;
		for (let i = count - 1; i >= 0; i--) {
			stack.push(scene.nodes[index].children[i]);
		}
	}
	return Result.err(SceneError.NodeNotFound);
}

export function getMeshes(
	this scene: Scene3D,
	from: NodeId3D,
): Result<Vec<NodeId3D>, SceneError> {
	if (!scene.isLive(from)) { return Result.err(SceneError.StaleNode); }
	let found: Vec<NodeId3D> = [];
	let stack: Vec<int32> = [from.index];
	while ((stack.length as int32) > 0) {
		const last: int32 = (stack.length as int32) - 1;
		const index: int32 = stack[last];
		stack.pop();
		if (scene.nodes[index].kind == NodeKind.Mesh) {
			found.push(scene.nodeIdAt(index));
		}
		const count: int32 = scene.nodes[index].children.length as int32;
		for (let i = count - 1; i >= 0; i--) {
			stack.push(scene.nodes[index].children[i]);
		}
	}
	return Result.ok(found);
}

export function getMaterials(
	this scene: Scene3D,
	from: NodeId3D,
	recursive: boolean = true,
): Result<Vec<MaterialId>, SceneError> {
	if (!scene.isLive(from)) { return Result.err(SceneError.StaleNode); }
	let found: Vec<MaterialId> = [];
	if (!recursive) {
		if (scene.nodes[from.index].kind == NodeKind.Mesh) {
			found.push(scene.meshes[scene.nodes[from.index].payload].material);
		}
		return Result.ok(found);
	}
	const nodes: Vec<NodeId3D> = try scene.getMeshes(from);
	for (const node of nodes) {
		const material: MaterialId = scene.meshes[scene.nodes[node.index].payload].material;
		let present: boolean = false;
		for (const earlier of found) {
			if (earlier.store == material.store && earlier.index == material.index
				&& earlier.generation == material.generation) {
				present = true;
				break;
			}
		}
		if (!present) { found.push(material); }
	}
	return Result.ok(found);
}

export function containsNode(
	this scene: Scene3D,
	ancestor: NodeId3D,
	node: NodeId3D,
): Result<boolean, SceneError> {
	if (!scene.isLive(ancestor) || !scene.isLive(node)) {
		return Result.err(SceneError.StaleNode);
	}
	let at: int32 = scene.parents[node.index];
	while (at != NO_NODE_3D) {
		if (at == ancestor.index) { return Result.ok(true); }
		at = scene.parents[at];
	}
	return Result.ok(false);
}

export function isConnected(this scene: Scene3D, id: NodeId3D): boolean {
	return scene.isLive(id) && connectedRow(scene, id.index);
}

export function worldOf(this scene: Scene3D, id: NodeId3D): Result<Mat4, SceneError> {
	if (!scene.isLive(id)) { return Result.err(SceneError.StaleNode); }
	if (!connectedRow(scene, id.index)) { return Result.err(SceneError.DetachedNode); }
	return Result.ok(scene.worlds[id.index]);
}

// h3d.scene.Object.syncRec, minus the animation and culling-collider machinery M6 has no use for.
// `calcAbsPos` is `local * parent` in row-vector order, Heaps' `multiply3x4inline`
// (Object.hx:772); a moved node propagates `posChanged` to its whole subtree and clears it on the
// way down (Object.hx:833-841). Heaps visits every node; this starts at the moved rows and
// descends only below the topmost one of each chain, as Bevy's `propagate_parent_transforms`
// descends from the changed roots. A moved row with a moved ancestor is reached from that
// ancestor, and one cut off from the scene root waits: `placeNode` lists it again on attach.
// A node that ignores its parent is not reached through a parent's move, so a moved row under
// it waits for the next round over the list. A follower is always moved, as h3d's `posChanged`
// getter answers for one (Object.hx:269), and is placed after its target.
//
// Allocates nothing: the descent stack is `scene.stack`, sized when nodes were added.
export function syncWorld(scene: Scene3D): int32 {
	if (scene.closed) { stopOnClosed("syncWorld"); }
	const following: boolean = (scene.follows.length as int32) > 0;
	if (scene.root == NO_NODE_3D || (!scene.posChanged && !following)) { return 0; }
	scene.posChanged = false;
	scene.worldPass += 1;
	let synced: int32 = 0;
	const listed: int32 = scene.moved.length as int32;
	let skipped: boolean = true;
	while (skipped) {
		skipped = false;
		for (let k = 0; k < listed; k++) {
			const row: int32 = scene.moved[k];
			if (!scene.flags[row].has(NodeFlag.PosChanged)) { continue; }
			let top: int32 = row;
			let above: boolean = false;
			for (let at = scene.parents[row]; at != NO_NODE_3D; at = scene.parents[at]) {
				if (scene.flags[at].has(NodeFlag.PosChanged)) { above = true; break; }
				top = at;
			}
			if (above || top != scene.root) { continue; }
			synced = synced + descend(scene, row, skipped);
		}
	}
	scene.moved.length = 0;
	if (following) {
		scene.followPass = scene.followPass + 1;
		for (let k = 0; k < (scene.follows.length as int32); k++) {
			synced = synced + syncFollower(scene, k);
		}
	}
	return synced;
}

// A node outside the drawn tree stands at the origin; the pass after this one is the change's.
function resetWorld(this scene: Scene3D, row: int32): void {
	scene.worlds[row] = identity();
	scene.worldChanges[row] = scene.worldPass + 1;
}

// Recomputes `row` and its subtree. A node that ignores its parent and did not move itself keeps
// its world and its subtree's, and sets `skipped`.
function descend(scene: Scene3D, row: int32, ref skipped: boolean): int32 {
	let synced: int32 = 0;
	let depth: int32 = 0;
	scene.stack[depth] = row;
	depth = depth + 1;
	while (depth > 0) {
		depth = depth - 1;
		const index: int32 = scene.stack[depth];
		const flags: BitSet<NodeFlag> = scene.flags[index];
		if (index != row && flags.has(NodeFlag.IgnoreParentTransform) &&
			!flags.has(NodeFlag.PosChanged)) {
			skipped = true;
			continue;
		}
		const local: Mat4 = scene.locals[index].toMatrix();
		const parent: int32 = scene.parents[index];
		if (flags.has(NodeFlag.Follows)) {
			scene.worlds[index] = followedWorld(scene, index, local);
		} else if (parent == NO_NODE_3D || flags.has(NodeFlag.IgnoreParentTransform)) {
			scene.worlds[index] = local;
		} else {
			scene.worlds[index] = local.multiplyAffine(scene.worlds[parent]);
		}
		if (flags.has(NodeFlag.Joint)) { scene.worldChanges[index] = scene.worldPass; }
		scene.flags[index] = flags.excl(NodeFlag.PosChanged);
		synced = synced + 1;
		scene.queueItemWrite(index, ItemWrite.World);
		for (let at = (scene.nodes[index].children.length as int32) - 1; at >= 0; at--) {
			scene.stack[depth] = scene.nodes[index].children[at];
			depth = depth + 1;
		}
	}
	return synced;
}

// h3d.scene.Object.calcAbsPos under `follow` (Object.hx:762-770): the target's world stands for the
// parent's, or with `followPositionOnly` the parent's world with the target's translation added
// to the node's own position.
function followedWorld(scene: Scene3D, index: int32, local: Mat4): Mat4 {
	const target: Mat4 = scene.worlds[scene.follows[followAt(scene, index)].target];
	if (!scene.flags[index].has(NodeFlag.FollowPositionOnly)) {
		return local.multiplyAffine(target);
	}
	const parent: int32 = scene.parents[index];
	const base: Mat4 =
		parent == NO_NODE_3D ? local : local.multiplyAffine(scene.worlds[parent]);
	const own: Vec3 = scene.locals[index].position;
	return { ...base, m41: own.x + target.m41, m42: own.y + target.m42, m43: own.z + target.m43 };
}

function followAt(scene: Scene3D, node: int32): int32 {
	const count: int32 = scene.follows.length as int32;
	for (let k = 0; k < count; k++) {
		if (scene.follows[k].node == node) { return k; }
	}
	console.log(`void3d: node ${node} is marked as following but has no follow link`);
	unreachable;
}

function syncFollower(scene: Scene3D, k: int32): int32 {
	if (scene.follows[k].pass == scene.followPass) { return 0; }
	if (scene.follows[k].visiting) {
		console.log("void3d: syncWorld found followers whose targets follow each other");
		unreachable;
	}
	const node: int32 = scene.follows[k].node;
	if (!connectedRow(scene, node)) { return 0; }
	scene.follows[k].visiting = true;
	let synced: int32 = syncFollowersAbove(scene, scene.follows[k].target);
	synced = synced + syncFollowersAbove(scene, scene.parents[node]);
	scene.follows[k].visiting = false;
	scene.follows[k].pass = scene.followPass;
	let skipped: boolean = false;
	scene.flags[node] = scene.flags[node].incl(NodeFlag.PosChanged);
	return synced + descend(scene, node, skipped);
}

function syncFollowersAbove(scene: Scene3D, row: int32): int32 {
	let synced: int32 = 0;
	for (let at = row; at != NO_NODE_3D; at = scene.parents[at]) {
		if (scene.flags[at].has(NodeFlag.Follows)) {
			synced = synced + syncFollower(scene, followAt(scene, at));
		}
	}
	return synced;
}

// True when `row`'s world is computed from `node`'s: `node` is `row` or above it, or above a
// target that `row` or one of its ancestors follows.
function dependsOn(scene: Scene3D, row: int32, node: int32): boolean {
	for (let at = row; at != NO_NODE_3D; at = scene.parents[at]) {
		if (at == node) { return true; }
		if (scene.flags[at].has(NodeFlag.Follows) &&
			dependsOn(scene, scene.follows[followAt(scene, at)].target, node)) {
			return true;
		}
	}
	return false;
}

// h3d.scene.Object.ignoreParentTransform (Object.hx:134, 285): the node's world is its local
// transform.
export function setIgnoreParentTransform(scene: Scene3D, id: NodeId3D, ignore: boolean): void {
	const row: int32 = scene.liveRow(id, "setIgnoreParentTransform");
	if (scene.flags[row].has(NodeFlag.IgnoreParentTransform) == ignore) { return; }
	const flags: BitSet<NodeFlag> = scene.flags[row];
	scene.flags[row] = ignore ?
		flags.incl(NodeFlag.IgnoreParentTransform).incl(NodeFlag.PosChanged) :
		flags.excl(NodeFlag.IgnoreParentTransform).incl(NodeFlag.PosChanged);
	scene.markMoved(row);
}

// h3d.scene.Object.follow (Object.hx:217, 724): `id` takes `target`'s world as its parent's from
// the next sync; null ends it. A target that is `id`, under it, or follows something under it
// would make the two wait on each other, and stops. Removing the target ends the follow.
// PENDING3D: follow-ends-on-target-removal
export function setFollow(scene: Scene3D, id: NodeId3D, target: NodeId3D | null): void {
	scene.requireOpen("setFollow");
	scene.requireOwn(id, "setFollow");
	const row: int32 = scene.liveRow(id, "setFollow");
	const flags: BitSet<NodeFlag> = scene.flags[row];
	if (flags.has(NodeFlag.Follows)) { dropFollow(scene, followAt(scene, row)); }
	if (target !== null) {
		scene.requireOwn(target, "setFollow");
		const followed: int32 = scene.liveRow(target, "setFollow");
		if (dependsOn(scene, followed, row)) {
			console.log("void3d: setFollow asked a node to follow itself or a node placed by it");
			unreachable;
		}
		scene.follows.push({ node: row, target: followed, pass: 0, visiting: false });
		scene.flags[row] = scene.flags[row].incl(NodeFlag.Follows);
	}
	scene.flags[row] = scene.flags[row].incl(NodeFlag.PosChanged);
	scene.markMoved(row);
}

// h3d.scene.Object.followPositionOnly (Object.hx:222): only the target's translation is taken,
// and the rotation and scale stay the parent's.
export function setFollowPositionOnly(scene: Scene3D, id: NodeId3D, positionOnly: boolean): void {
	const row: int32 = scene.liveRow(id, "setFollowPositionOnly");
	const flags: BitSet<NodeFlag> = scene.flags[row];
	scene.flags[row] = positionOnly ?
		flags.incl(NodeFlag.FollowPositionOnly) : flags.excl(NodeFlag.FollowPositionOnly);
}

function dropFollow(scene: Scene3D, k: int32): void {
	const node: int32 = scene.follows[k].node;
	scene.flags[node] = scene.flags[node].excl(NodeFlag.Follows);
	const last: int32 = (scene.follows.length as int32) - 1;
	scene.follows[k] = scene.follows[last];
	scene.follows.pop();
}

// Ends every follow `index` is part of, before its row is freed.
function forgetFollows(scene: Scene3D, index: int32): void {
	let k: int32 = 0;
	while (k < (scene.follows.length as int32)) {
		const link: FollowLink = scene.follows[k];
		if (link.node != index && link.target != index) {
			k = k + 1;
			continue;
		}
		if (link.node != index) {
			scene.flags[link.node] = scene.flags[link.node].incl(NodeFlag.PosChanged);
			scene.markMoved(link.node);
		}
		dropFollow(scene, k);
	}
}

// h3d.scene.Object.getBounds (Object.hx:447) with no `relativeTo`: the world box of every mesh in
// `id`'s subtree, a hidden child's subtree left out, as of the last sync.
export function subtreeBounds(this scene: Scene3D, id: NodeId3D): Result<Bounds3D, SceneError> {
	if (!scene.isLive(id)) { return Result.err(SceneError.StaleNode); }
	if (!connectedRow(scene, id.index)) { return Result.err(SceneError.DetachedNode); }
	let bounds: Bounds3D = Bounds3D.empty();
	let depth: int32 = 0;
	scene.stack[depth] = id.index;
	depth = depth + 1;
	while (depth > 0) {
		depth = depth - 1;
		const index: int32 = scene.stack[depth];
		if (scene.nodes[index].kind == NodeKind.Mesh) {
			const instance: MeshInstance = scene.meshes[scene.nodes[index].payload];
			const skin = instance.skinGeometry;
			if (skin !== null) {
				addBounds(bounds, skin.bounds);
			} else if (instance.instances !== null) {
				addBounds(bounds, instance.instanceBounds);
			} else {
				const local: Bounds3D = scene.context.meshData[instance.mesh.index].bounds;
				addBounds(bounds, local.transformed(scene.worlds[index]));
			}
		}
		for (const child of scene.nodes[index].children) {
			if (!scene.flags[child].has(NodeFlag.Visible)) { continue; }
			scene.stack[depth] = child;
			depth = depth + 1;
		}
	}
	return Result.ok(bounds);
}

// h3d.scene.Object.globalToLocal (Object.hx:424): a world point in `id`'s own space, as of the
// last sync.
export function globalToLocal(
	this scene: Scene3D, id: NodeId3D, point: Vec3,
): Result<Vec3, SceneError> {
	const world: Mat4 = try scene.worldOf(id);
	return Result.ok(point * world.inverseAffine());
}

// The walk h3d's `emitRec` does every frame, done here only when the structure changed. Writes
// into `items`, which the caller owns and keeps, so a steady frame allocates nothing.
export function collectDrawList(scene: Scene3D, ref items: Vec<DrawItem>): int32 {
	if (scene.closed) { stopOnClosed("collectDrawList"); }
	const synced = syncSceneGeometry(scene);
	if (!synced.ok) { stopOnSyncError("collectDrawList", synced.error); }
	const count: int32 = fillDrawList(scene, activeLayers(scene), items, true);
	scene.structureChanged = false;
	return count;
}

export function collectDrawListFor(
	scene: Scene3D, camera: NodeId3D, ref items: Vec<DrawItem>,
): int32 {
	if (scene.closed) { stopOnClosed("collectDrawListFor"); }
	const synced = syncSceneGeometry(scene);
	if (!synced.ok) { stopOnSyncError("collectDrawListFor", synced.error); }
	return fillDrawList(scene, cameraLayersOf(scene, camera), items, false);
}

function fillDrawList(
	scene: Scene3D, layers: uint32, ref items: Vec<DrawItem>, keep: boolean,
): int32 {
	// Emptied by popping rather than by `items = []`, which would hand back a fresh array and
	// drop the capacity this list already has. Collect runs only on a structural change, but
	// keeping it allocation-free means the claim does not depend on how often that is.
	while ((items.length as int32) > 0) { items.pop(); }
	if (keep) {
		while ((scene.drawNodes.length as int32) > 0) { scene.drawNodes.pop(); }
		while ((scene.dirtySlots.length as int32) > 0) { scene.dirtySlots.pop(); }
		while ((scene.lodSlots.length as int32) > 0) { scene.lodSlots.pop(); }
		scene.itemCulls.clearItemCulls();
		for (let row = 0; row < (scene.meshes.length as int32); row++) {
			scene.meshes[row].drawSlot = -1;
			scene.meshes[row].itemWrite = ItemWrite.None;
		}
	}
	if (scene.root == NO_NODE_3D) { return 0; }
	let top: int32 = 0;
	scene.stack[top] = scene.root;
	scene.stackSources[top] = NO_RATIO_SOURCE;
	top = top + 1;
	while (top > 0) {
		top = top - 1;
		const index: int32 = scene.stack[top];
		let source: int32 = scene.stackSources[top];
		if (scene.flags[index].endsSubtree()) { continue; }
		const shown: boolean = scene.flags[index].emitsSelf() &&
			layersTest(scene.nodes[index].layers, layers);
		if (shown && scene.nodes[index].kind == NodeKind.Mesh) {
			const payload: int32 = scene.nodes[index].payload;
			const at: int32 = items.length as int32;
			if (keep) {
				if (scene.meshes[payload].lod !== null) { scene.lodSlots.push(at); }
				scene.meshes[payload].drawSlot = at;
			}
			items.push({
				mesh: scene.meshes[payload].mesh,
				material: scene.meshes[payload].material,
				world: scene.worlds[index],
				order: scene.nodes[index].renderOrder,
				skin: null, skinGeometry: scene.meshes[payload].skinGeometry,
				skinPalette: scene.meshes[payload].skinPalette, range: scene.meshes[payload].range,
				lod: scene.meshes[payload].lod, lodSource: lodSourceOf(scene, payload, source),
				instances: scene.meshes[payload].instances,
				notShadowCaster: scene.meshes[payload].notShadowCaster,
				notShadowReceiver: scene.meshes[payload].notShadowReceiver,
				collider: scene.itemColliderFor(index),
			});
			if (keep) {
				scene.drawNodes.push(index);
				scene.itemCulls.writeItemCull(at, items[at], scene.context.meshData);
			}
			source = ratioSourceBelow(scene, payload, at, source);
		}
		// Children are pushed in reverse so the stack pops them in declaration order: sibling
		// order is draw order, and the draw list is what decides overdraw.
		// Indexed through the field rather than bound to a local. `const children:
		// Vec<int32> = ...` is CODE-STYLE section 5's copy trap: it emits msArrayCopy plus
		// msArrayDestroy on every visit, measured at 16.42 ms against 2.92 ms over 680 000
		// visits (`out/tmp/copyTrap`) and visible in the emitted C. A `Span` view fixes that
		// but slicing an empty `Vec` yields a null view that faults, and a leaf has no
		// children, so the index is both the cheap form and the safe one.
		const count: int32 = scene.nodes[index].children.length as int32;
		for (let i = count - 1; i >= 0; i--) {
			scene.stack[top] = scene.nodes[index].children[i];
			scene.stackSources[top] = source;
			top = top + 1;
		}
	}
	return items.length as int32;
}

// Each frame: sync the matrices, and rebuild the list only when the structure moved. A steady
// frame with a moving node rewrites `world` in place rather than walking the tree again.
export function syncSceneSkinGeometry(scene: Scene3D): Result<int32, SkinGeometryError> {
	scene.requireOpen("syncSceneSkinGeometry");
	if (scene.skinNodes < 0) { return Result.err(SkinGeometryError.Shape); }
	if (scene.skinNodes == 0) { return Result.ok(0); }
	const _synced: int32 = syncWorld(scene);
	let published: int32 = 0;
	for (let i = 0; i < scene.meshes.length; i++) {
		const geometry = scene.meshes[i].skinGeometry;
		if (geometry === null) { continue; }
		if (geometry.pose.scene.serial != scene.serial) {
			return Result.err(SkinGeometryError.Pose);
		}
		let moveStart: float64 = stepClock();
		const moved: boolean = geometry.pose.jointsMoved();
		moveStart = endStep(STEP_SKIN_MOVED, moveStart);
		if (moved && !geometry.pose.syncSkinPose().ok) {
			return Result.err(SkinGeometryError.Pose);
		}
		const boundsStart: float64 = endStep(STEP_SKIN_POSE, moveStart);
		if (geometry.boundsCurrent()) { continue; }
		const _joints: int32 = try geometry.syncBounds();
		const _bounded: float64 = endStep(STEP_SKIN_BOUNDS, boundsStart);
		published += 1;
	}
	return Result.ok(published);
}

// Morph first: a skinned morph node hands its morphed vertices to its skin geometry, which the
// skin deform then poses.
export function syncSceneGeometry(scene: Scene3D): Result<int32, SceneSyncError> {
	const morphs = syncSceneMorphGeometry(scene);
	if (!morphs.ok) { return Result.err(SceneSyncError.Morph); }
	const skins = syncSceneSkinGeometry(scene);
	if (!skins.ok) { return Result.err(SceneSyncError.Skin); }
	syncInstanceBounds(scene);
	return Result.ok(skins.value + morphs.value);
}

// Mirrors each morph node's published primitive into its mesh, once per new revision, so bounds,
// culling, picking, the shadow pass and the next upload all read the one deformation. A geometry
// whose last publish failed is an error, not the previous shape.
export function syncSceneMorphGeometry(scene: Scene3D): Result<int32, MorphGeometryError> {
	scene.requireOpen("syncSceneMorphGeometry");
	if (scene.morphNodes < 0) { return Result.err(MorphGeometryError.Shape); }
	if (scene.morphNodes == 0) { return Result.ok(0); }
	let mirrored: int32 = 0;
	for (let i = 0; i < (scene.meshes.length as int32); i++) {
		const morph = scene.meshes[i].morph;
		if (morph === null) { continue; }
		if (!morph.geometry.ready) { return Result.err(MorphGeometryError.Unpublished); }
		if (morph.geometry.revision == scene.meshes[i].morphRevision) { continue; }
		const primitive: int32 = scene.meshes[i].morphPrimitive;
		if (primitive >= (morph.geometry.meshes.length as int32)) {
			return Result.err(MorphGeometryError.Shape);
		}
		if (!setMeshVertices(
			scene.context, scene.meshes[i].mesh, morph.geometry.meshes[primitive],
		).ok) {
			return Result.err(MorphGeometryError.Shape);
		}
		const skin = scene.meshes[i].skinGeometry;
		if (skin !== null &&
			!skin.setSourceVertices(morph.geometry.meshes[primitive].vertices).ok) {
			return Result.err(MorphGeometryError.Shape);
		}
		scene.meshes[i].morphRevision = morph.geometry.revision;
		mirrored += 1;
	}
	return Result.ok(mirrored);
}

function stopOnSyncError(call: string, error: SceneSyncError): void {
	console.log(`void3d: ${call} cannot publish ${error.toString()} geometry`);
	unreachable;
}

export function refresh(scene: Scene3D, ref items: Vec<DrawItem>): int32 {
	if (scene.closed) { stopOnClosed("refresh"); }
	const updated = refreshChecked(scene, items);
	if (updated.ok) { return updated.value; }
	stopOnSyncError("refresh", updated.error);
	unreachable;
}

export function refreshChecked(
	scene: Scene3D, ref items: Vec<DrawItem>,
): Result<int32, SceneSyncError> {
	if (scene.closed) { stopOnClosed("refreshChecked"); }
	if (scene.root == NO_NODE_3D) { return Result.ok(0); }
	const _synced: int32 = syncWorld(scene);
	const _geometry: int32 = try syncSceneGeometry(scene);
	return Result.ok(refreshItemsSynced(scene, items));
}

function refreshItemsSynced(scene: Scene3D, ref items: Vec<DrawItem>): int32 {
	if (scene.structureChanged) {
		const count: int32 = fillDrawList(scene, activeLayers(scene), items, true);
		scene.structureChanged = false;
		return count;
	}
	// Every change to which nodes the list holds goes through a setter that sets
	// `structureChanged`, so a steady frame visits only the list's own nodes, in place, and
	// allocates nothing. A list the scene did not collect is collected.
	const count: int32 = scene.drawNodes.length as int32;
	if ((items.length as int32) != count) {
		return fillDrawList(scene, activeLayers(scene), items, true);
	}
	for (const at of scene.dirtySlots) {
		const payload: int32 = scene.nodes[scene.drawNodes[at]].payload;
		const write: ItemWrite = scene.meshes[payload].itemWrite;
		scene.meshes[payload].itemWrite = ItemWrite.None;
		if (write == ItemWrite.World) {
			scene.moveItem(items, at);
		} else {
			scene.rewriteItem(items, at);
		}
	}
	while ((scene.dirtySlots.length as int32) > 0) { scene.dirtySlots.pop(); }
	for (const at of scene.lodSlots) { scene.rewriteItem(items, at); }
	return count;
}

function markItemDirty(this scene: Scene3D, index: int32): void {
	scene.queueItemWrite(index, ItemWrite.Whole);
}

function queueItemWrite(this scene: Scene3D, index: int32, write: ItemWrite): void {
	if (scene.nodes[index].kind != NodeKind.Mesh) { return; }
	const payload: int32 = scene.nodes[index].payload;
	const slot: int32 = scene.meshes[payload].drawSlot;
	const queued: ItemWrite = scene.meshes[payload].itemWrite;
	if (slot < 0 || queued == ItemWrite.Whole || queued == write) { return; }
	scene.meshes[payload].itemWrite = write;
	if (queued == ItemWrite.None) { scene.dirtySlots.push(slot); }
}

function moveItem(this scene: Scene3D, ref items: Vec<DrawItem>, at: int32): void {
	items[at].world = scene.worlds[scene.drawNodes[at]];
	scene.itemCulls.moveItemCull(at, items[at], scene.context.meshData);
}

function rewriteItem(this scene: Scene3D, ref items: Vec<DrawItem>, at: int32): void {
	const index: int32 = scene.drawNodes[at];
	const payload: int32 = scene.nodes[index].payload;
	items[at].world = scene.worlds[index];
	items[at].mesh = scene.meshes[payload].mesh;
	items[at].material = scene.meshes[payload].material;
	items[at].order = scene.nodes[index].renderOrder;
	if (items[at].skin !== null) { items[at].skin = null; }
	if (items[at].skinGeometry !== scene.meshes[payload].skinGeometry) {
		items[at].skinGeometry = scene.meshes[payload].skinGeometry;
	}
	items[at].skinPalette = scene.meshes[payload].skinPalette;
	items[at].range = scene.meshes[payload].range;
	items[at].instances = scene.meshes[payload].instances;
	items[at].notShadowCaster = scene.meshes[payload].notShadowCaster;
	items[at].notShadowReceiver = scene.meshes[payload].notShadowReceiver;
	items[at].collider = scene.itemColliderFor(index);
	items[at].lodCulled = false;
	if (items[at].lod !== scene.meshes[payload].lod) {
		items[at].lod = scene.meshes[payload].lod;
	}
	scene.itemCulls.writeItemCull(at, items[at], scene.context.meshData);
}

export function refreshFor(scene: Scene3D, camera: NodeId3D, ref items: Vec<DrawItem>): int32 {
	if (scene.closed) { stopOnClosed("refreshFor"); }
	const _synced: int32 = syncWorld(scene);
	return collectDrawListFor(scene, camera, items);
}

// Fills `out` from the visible light nodes: the renderer's light block (ambient, then the one
// directional), then one record per positioned light (gpu3d.ms LIGHT_RECORD_LENGTH; point, spot,
// rectangle and capsule alike), which the renderer clusters. `out` is resized to hold them all.
// A second visible directional is an error rather than a silent drop: the block cannot express
// it. Syncs first, so a light moved this frame is read at its new place whatever called this.
// With a `view`, only the positioned lights whose sphere meets its frustum get a record, as the
// reference extracts only the lights its frustum test found; the result is that count, and the
// block's shadow and cookie ids name records. Without one every positioned light is collected.
export function collectLights(
	scene: Scene3D, ref out: Vec<float32>, view: CameraView | null = null,
): Result<int32, LightError> {
	if (scene.closed) { stopOnClosed("collectLights"); }
	return collectLightsFor(scene, activeLayers(scene), out, view);
}

// The visible light nodes in tree order, whatever their layers: only a structural change moves
// them, so `collectLightsFor` walks the tree once per change rather than once per call.
function keepLightNodes(scene: Scene3D): void {
	while ((scene.lightNodes.length as int32) > 0) { scene.lightNodes.pop(); }
	scene.lightNodesRevision = scene.structureRevision;
	if (scene.root == NO_NODE_3D) { return; }
	let top: int32 = 0;
	scene.stack[top] = scene.root;
	top = top + 1;
	while (top > 0) {
		top = top - 1;
		const index: int32 = scene.stack[top];
		if (scene.flags[index].endsSubtree()) { continue; }
		if (scene.nodes[index].kind == NodeKind.Light && scene.flags[index].emitsSelf()) {
			scene.lightNodes.push(index);
		}
		const count: int32 = scene.nodes[index].children.length as int32;
		for (let i = count - 1; i >= 0; i--) {
			scene.stack[top] = scene.nodes[index].children[i];
			top = top + 1;
		}
	}
}

export function collectLightsFor(
	scene: Scene3D, layers: uint32, ref out: Vec<float32>, view: CameraView | null = null,
): Result<int32, LightError> {
	if (scene.closed) { stopOnClosed("collectLightsFor"); }
	const _synced: int32 = syncWorld(scene);
	out.length = 0;
	while ((scene.lightOrder.length as int32) > 0) { scene.lightOrder.pop(); }
	let seenDirectional: boolean = false;
	let toward: Vec3 = vec3(0.0, 0.0, 0.0);
	let sunPower: float32 = 0.0;
	let sunColor: Vec3 = vec3(0.0, 0.0, 0.0);
	let fills: Vec<Vec4> = [];
	if (scene.lightNodesRevision != scene.structureRevision) { keepLightNodes(scene); }
	const visible: int32 = scene.lightNodes.length as int32;
	for (let at = 0; at < visible; at++) {
		const index: int32 = scene.lightNodes[at];
		if (!layersTest(scene.nodes[index].layers, layers)) { continue; }
		const light: LightInstance = scene.lights[scene.nodes[index].payload];
		if (light.kind == LightKind.Directional) {
			if (light.shadows) { return Result.err(LightError.UnshadowableLight); }
			if (light.cookie.isTexture()) { return Result.err(LightError.UncookableLight); }
			// fwd.DirLight.emit reads absPos.front() normalized; the shader wants the vector
			// pointing at the light, which is the front vector negated.
			const forward: Vec3 = vec3(0.0, 0.0, 1.0);
			const front: Vec3 = transformDirection(forward, scene.worlds[index]);
			const at: Vec3 = front.scaled(-1.0).normalized();
			// The first directional in scene order is the sun the attached map shadows, as Heaps'
			// default shadowLight (h3d/scene/LightSystem.hx:18-27); the rest are unshadowed fills,
			// up to Godot's eight directional lights (renderer_scene_render.h:48).
			if (!seenDirectional) {
				seenDirectional = true;
				toward = at;
				sunPower = light.power;
				sunColor = light.color;
			} else {
				if (fills.length as int32 >= LIGHT_FILL_MAX * 2) {
					return Result.err(LightError.TooManyDirectionalLights);
				}
				fills.push(vec4(at.x, at.y, at.z, light.power));
				fills.push(vec4(light.color.x, light.color.y, light.color.z, 0.0));
			}
		} else {
			scene.lightOrder.push(index);
		}
	}
	const found: int32 = scene.lightOrder.length as int32;
	let spotCaster: int32 = -1;
	let cubeCaster: int32 = -1;
	let cookieSpot: int32 = -1;
	let cookie: TextureId = NO_TEXTURE;
	for (let i = 0; i < found; i++) {
		const light: LightInstance = scene.lights[scene.nodes[scene.lightOrder[i]].payload];
		if (light.cookie.isTexture()) {
			if (light.kind != LightKind.Spot) { return Result.err(LightError.UncookableLight); }
			if (cookieSpot >= 0) { return Result.err(LightError.TooManyCookieSpots); }
			if (!floatExact(light.cookie.store) || !floatExact(light.cookie.index) ||
				!floatExact(light.cookie.generation)) {
				return Result.err(LightError.CookieIdPastFloat);
			}
			cookieSpot = i;
			cookie = light.cookie;
		}
		if (!light.shadows) { continue; }
		if (light.kind == LightKind.Spot) {
			if (spotCaster >= 0) { return Result.err(LightError.TooManyShadowedSpots); }
			spotCaster = i;
		} else {
			if (cubeCaster >= 0) { return Result.err(LightError.TooManyCubeCasters); }
			cubeCaster = i;
		}
	}
	const ambient: Vec3 = scene.ambientLight;
	growZeroed(out, LIGHT_UNIFORM_LENGTH);
	putQuad(out, 0, vec4(ambient.x, ambient.y, ambient.z, 0.0));
	putQuad(out, 4, vec4(toward.x, toward.y, toward.z, sunPower));
	putQuad(out, 8, vec4(sunColor.x, sunColor.y, sunColor.z, 0.0));
	const fillCount: int32 = (fills.length as int32) / 2;
	out[LIGHT_DIR_COUNT] = fillCount as float32;
	for (let k = 0; k < fillCount; k++) {
		putQuad(out, LIGHT_FILL_LIGHTS + k * 4, fills[k * 2]);
		putQuad(out, LIGHT_FILL_COLORS + k * 4, fills[k * 2 + 1]);
	}
	out[LIGHT_COOKIE + 1] = cookie.store as float32;
	out[LIGHT_COOKIE + 2] = cookie.index as float32;
	out[LIGHT_COOKIE + 3] = cookie.generation as float32;
	const frustum: Frustum3D | null = view === null ? null : Frustum3D.fromMatrix(view.viewProj);
	let written: int32 = 0;
	for (let i = 0; i < found; i++) {
		const index: int32 = scene.lightOrder[i];
		const light: LightInstance = scene.lights[scene.nodes[index].payload];
		const world: Mat4 = scene.worlds[index];
		const position: Vec3 = vec3(world.m41, world.m42, world.m43);
		const point: boolean = light.kind == LightKind.Point;
		if (point && frustum !== null && !frustum.intersectsSphere(position, light.radius)) {
			continue;
		}
		const at: int32 = out.length as int32;
		growZeroed(out, at + LIGHT_RECORD_LENGTH);
		putQuad(out, at, vec4(position.x, position.y, position.z, light.power));
		putQuad(out, at + 4, vec4(light.color.x, light.color.y, light.color.z,
			light.inverseSquare ? -light.radius : light.radius));
		if (point) {
			out[at + LIGHT_RECORD_SHAPE + 3] = LIGHT_KIND_POINT;
		} else {
			if (!packShape(out, at + LIGHT_RECORD_SHAPE, light, world).ok) {
				return Result.err(LightError.BadLightShape);
			}
			if (frustum !== null && !frustum.intersectsSphere(position, recordRange(out, at))) {
				out.length = at;
				continue;
			}
		}
		written = written + 1;
		if (i == spotCaster) { out[LIGHT_SPOT_CASTER] = written as float32; }
		if (i == cubeCaster) { out[LIGHT_CUBE_CASTER] = written as float32; }
		if (i == cookieSpot) { out[LIGHT_COOKIE] = written as float32; }
	}
	return Result.ok(written);
}

function floatExact(value: int32): boolean {
	return value >= 0 && value <= 16777216;
}

function growZeroed(ref out: Vec<float32>, length: int32): void {
	const from: int32 = out.length as int32;
	out.length = length;
	for (let i = from; i < length; i++) { out[i] = 0.0; }
}

function putQuad(ref out: Vec<float32>, at: int32, v: Vec4): void {
	out[at] = v.x;
	out[at + 1] = v.y;
	out[at + 2] = v.z;
	out[at + 3] = v.w;
}

// One record's shapes, written into `out` at `at` (gpu3d.ms LIGHT_RECORD_SHAPE): shapeA the forward or axis
// and the kind, B, C and D what shader3d.ms's samplers read. The cosines are
// lightShape.ms's, so a shape it refuses is refused here, and the node's own axes must stay
// orthogonal (a shear is BadAxes). The half sizes take the node's scale as RectangleLight.hx:81
// does; a capsule's length does not (CapsuleLight.hx:69).
function packShape(
	ref out: Vec<float32>, at: int32, light: LightInstance, world: Mat4,
): Result<void, LightShapeError> {
	const position: Vec3 = vec3(world.m41, world.m42, world.m43);
	const zAxis: Vec3 = transformDirection(vec3(0.0, 0.0, 1.0), world);
	const forward: Vec3 = zAxis.normalized();
	const shape: LightShape = light.shape;
	let kind: float32 = LIGHT_KIND_SPOT;
	let b: Vec4 = vec4(0.0, 0.0, 0.0, 0.0);
	let c: Vec4 = vec4(0.0, 0.0, 0.0, 0.0);
	let d: Vec4 = vec4(0.0, 0.0, 0.0, 0.0);
	match (light.kind) {
		LightKind.Spot => {
			const spot: SpotLightShape = {
				position: position, forward: forward, range: light.radius,
				cone: { fullAngleRadians: shape.angle, falloffRadians: shape.falloff },
			};
			const cosines: ConeCosines = try spot.validateSpot();
			b = vec4(cosines.outer, cosines.inner, 0.0, shape.angle);
		},
		LightKind.Rectangle => {
			kind = LIGHT_KIND_RECTANGLE;
			const xAxis: Vec3 = transformDirection(vec3(1.0, 0.0, 0.0), world);
			const yAxis: Vec3 = transformDirection(vec3(0.0, 1.0, 0.0), world);
			const rectangle: RectangleLightShape = {
				position: position, forward: forward,
				right: xAxis.normalized(), up: yAxis.normalized(),
				halfWidth: shape.width * 0.5 * xAxis.length(),
				halfHeight: shape.height * 0.5 * yAxis.length(),
				horizontal: { fullAngleRadians: shape.angle, falloffRadians: shape.falloff },
				vertical: { fullAngleRadians: shape.verticalAngle, falloffRadians: shape.falloff },
				range: light.radius,
			};
			const _valid = try rectangle.validateRectangle();
			const horizontal: ConeCosines = try rectangle.horizontal.coneCosines();
			const vertical: ConeCosines = try rectangle.vertical.coneCosines();
			b = vec4(rectangle.right.x, rectangle.right.y, rectangle.right.z, rectangle.halfWidth);
			c = vec4(rectangle.up.x, rectangle.up.y, rectangle.up.z, rectangle.halfHeight);
			d = vec4(horizontal.outer, horizontal.inner, vertical.outer, vertical.inner);
		},
		_ => {
			kind = LIGHT_KIND_CAPSULE;
			const capsule: CapsuleLightShape = {
				position: position, axis: forward, halfLength: shape.length * 0.5,
				radius: shape.capsuleRadius, range: light.radius,
			};
			const _valid = try capsule.validateCapsule();
			const reach: float32 = Math.min(capsule.radius, capsule.range) as float32;
			b = vec4(capsule.halfLength, reach, 0.0, 0.0);
		},
	};
	putQuad(out, at, vec4(forward.x, forward.y, forward.z, kind));
	putQuad(out, at + 4, b);
	putQuad(out, at + 8, c);
	putQuad(out, at + 12, d);
	return Result.ok(null);
}

function ownedRows(scene: Scene3D): int32 {
	const slots: int32 = scene.slots.generations.length as int32;
	for (let i = 0; i < slots; i++) {
		scene.stack[i] = scene.slots.retired[i] ? NO_NODE_3D : i;
	}
	for (const index of scene.slots.free) { scene.stack[index] = NO_NODE_3D; }
	let count: int32 = 0;
	for (let i = 0; i < slots; i++) {
		if (scene.stack[i] == NO_NODE_3D || i == scene.root) { continue; }
		scene.stack[count] = i;
		count = count + 1;
	}
	return count;
}

export function closeScene(scene: Scene3D): void {
	if (scene.closed) { stopOnClosed("closeScene"); }
	if (passState() != PassState.None) {
		console.log("void3d: closeScene with a pass open; endPass ends it");
		unreachable;
	}
	const count: int32 = ownedRows(scene);
	checkPins(scene, count, "closeScene");
	for (let i = 0; i < count; i++) {
		const index: int32 = scene.stack[i];
		scene.nodes[index].children = [];
		scene.parents[index] = NO_NODE_3D;
		scene.worlds[index] = identity();
		releasePayload(scene, index);
		vacate(scene.slots, index);
	}
	scene.nodes[scene.root].children = [];
	scene.closed = true;
	markStructureChanged(scene);
}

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
