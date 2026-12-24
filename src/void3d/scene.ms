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

export {
	NodeFlag,
	NO_NODE_3D,
	NodeKind,
	Transform3D,
	NodeId3D,
	NO_NODE_ID,
	Object3D,
	identity,
	fromTranslation,
	toMatrix,
	endsSubtree,
	emitsSelf,
} from "./scene/node";
export {
	LightKind,
	LightShape,
	LightInstance,
	MeshInstance,
	FollowLink,
	SceneMorph,
	SceneCamera,
} from "./scene/tables";
export {
	SceneError,
	Scene3D,
	nodeCount,
	isLive,
	nodeIdAt,
	liveRow,
	rootId,
	isClosed,
	requireOpen,
	requireOwn,
} from "./scene/state";
export { addGroup, attach, detach, insertBefore } from "./scene/tree";
export { create, closeScene } from "./scene/lifetime";
export { remove, removeChildren } from "./scene/remove";
export {
	setName,
	nameOf,
	findByName,
	getMeshes,
	getMaterials,
	containsNode,
	isConnected,
} from "./scene/find";
export {
	setLocal,
	setRetargetAnim,
	setAnimatedLocal,
	setIgnoreParentTransform,
	setFollow,
	setFollowPositionOnly,
} from "./scene/placement";
export { worldOf, syncWorld, subtreeBounds, globalToLocal } from "./scene/world";
export {
	setVisible,
	setCulled,
	setInheritCulled,
	setCullingCollider,
	cullingColliderOf,
	setLayers,
	setRenderOrder,
	renderOrderOf,
	setLayer,
	enableLayer,
	disableLayer,
	toggleLayer,
	layersOf,
	setPickable,
} from "./scene/visibility";
export { addMeshNode, addSkinMeshNode } from "./scene/meshNodes";
export { addOutlineNode } from "./scene/outlineNodes";
export {
	setMeshOf,
	setMaterialOf,
	setCastShadows,
	setReceiveShadows,
	setMeshColor,
	setMeshRange,
} from "./scene/meshSettings";
export {
	addLodMeshNode,
	addLodSkinMeshNode,
	setForcedLod,
	setInheritLod,
	setLodSphere,
} from "./scene/lodNodes";
export {
	MorphNodeError,
	bindSceneMorph,
	setMorphWeights,
	addMorphMeshNode,
	addSkinMorphMeshNode,
} from "./scene/morphNodes";
export { InstanceError, setMeshInstances, rowMatrix } from "./scene/instances";
export {
	addLightNode,
	setLightPower,
	setLightColor,
	setLightRadius,
	setLightPriority,
	setLightShape,
	setLightShadows,
	setLightCookie,
	setAmbient,
} from "./scene/lights";
export { LightError, collectLights, collectLightsFor } from "./scene/lightRecords";
export {
	addCameraNode,
	addCameraAt,
	setCameraOf,
	setActiveCamera,
	cameraOf,
	cameraViewOf,
	setCameraLayers,
	cameraLayersOf,
} from "./scene/cameras";
export {
	SceneSyncError,
	syncSceneSkinGeometry,
	syncSceneGeometry,
	syncSceneMorphGeometry,
} from "./scene/geometry";
export {
	collectDrawList,
	collectDrawListFor,
	refresh,
	refreshChecked,
	refreshFor,
} from "./scene/drawList";
