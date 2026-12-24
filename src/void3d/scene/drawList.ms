import { isEmpty } from "../bounds";
import { DrawItem } from "../draw/item";
import { ColliderShape, CullingCollider } from "../frustum";
import { clearItemCulls, writeItemCull, moveItemCull } from "../itemCull";
import { layersTest } from "../layers";
import { passesRatioDown } from "../meshLod";
import { NodeFlag, NO_NODE_3D, NodeKind, NodeId3D, endsSubtree, emitsSelf } from "./node";
import { ItemWrite } from "./tables";
import { SceneSyncError, syncSceneGeometry, stopOnSyncError } from "./geometry";
import { Scene3D, stopOnClosed, NO_RATIO_SOURCE } from "./state";
import { cameraLayersOf, activeLayers } from "./cameras";
import { syncWorld } from "./world";

function lodSourceOf(scene: Scene3D, payload: int32, inherited: int32): int32 | null {
	if (inherited == NO_RATIO_SOURCE || scene.meshes[payload].lod === null) { return null; }
	return inherited;
}

function ratioSourceBelow(scene: Scene3D, payload: int32, item: int32, inherited: int32): int32 {
	if (inherited != NO_RATIO_SOURCE) { return inherited; }
	const lod = scene.meshes[payload].lod;
	return lod !== null && lod.passesRatioDown() ? item : NO_RATIO_SOURCE;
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

// What an item is culled by: the node's collider, else an instanced node's rows' bounds.
function itemColliderFor(this scene: Scene3D, index: int32): CullingCollider | null {
	const own: CullingCollider | null = scene.cullingColliderFor(index);
	if (own !== null) { return own; }
	const row: int32 = scene.nodes[index].payload;
	if (scene.meshes[row].instances === null || scene.meshes[row].instanceBounds.isEmpty()) {
		return null;
	}
	return { shape: ColliderShape.Box, box: scene.meshes[row].instanceBounds };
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

function emptyKeptList(scene: Scene3D): void {
	scene.drawNodes.shrink(0);
	scene.dirtySlots.shrink(0);
	scene.lodSlots.shrink(0);
	scene.itemCulls.clearItemCulls();
	for (let row = 0; row < (scene.meshes.length as int32); row++) {
		scene.meshes[row].drawSlot = -1;
		scene.meshes[row].itemWrite = ItemWrite.None;
	}
}

function fillDrawList(
	scene: Scene3D, layers: uint32, ref items: Vec<DrawItem>, keep: boolean,
): int32 {
	// Emptied by popping rather than by `items = []`, which would hand back a fresh array and
	// drop the capacity this list already has. Collect runs only on a structural change, but
	// keeping it allocation-free means the claim does not depend on how often that is.
	while ((items.length as int32) > 0) { items.pop(); }
	if (keep) { emptyKeptList(scene); }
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
				morph: scene.meshes[payload].morphed,
				notShadowCaster: scene.meshes[payload].notShadowCaster,
				notShadowReceiver: scene.meshes[payload].notShadowReceiver,
				color: scene.meshes[payload].color,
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
	scene.dirtySlots.shrink(0);
	for (const at of scene.lodSlots) { scene.rewriteItem(items, at); }
	return count;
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
	if (items[at].morph !== scene.meshes[payload].morphed) {
		items[at].morph = scene.meshes[payload].morphed;
	}
	items[at].notShadowCaster = scene.meshes[payload].notShadowCaster;
	items[at].notShadowReceiver = scene.meshes[payload].notShadowReceiver;
	items[at].color = scene.meshes[payload].color;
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
