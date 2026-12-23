import { CullingCollider, CullingColliderError, validateCullingCollider } from "../frustum";
import { layerBit, layersEnable, layersDisable, layersToggle } from "../layers";
import { NodeFlag, NodeId3D } from "./node";
import { Scene3D, liveRow } from "./state";
import { markStructureChanged, markItemDirty } from "./changes";
import { collectSubtree } from "./tree";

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
