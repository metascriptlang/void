import { identity } from "../../math/math3d";
import { NodeFlag, NodeKind } from "./node";
import { ItemWrite } from "./tables";
import { Scene3D } from "./state";

export function markStructureChanged(scene: Scene3D): void {
	scene.structureChanged = true;
	scene.structureRevision = scene.structureRevision + 1;
}

@inline export function markMoved(this scene: Scene3D, row: int32): void {
	scene.flags[row] = scene.flags[row].incl(NodeFlag.PosChanged);
	scene.posChanged = true;
	scene.moved.push(row);
}

// A node outside the drawn tree stands at the origin; the pass after this one is the change's.
@inline export function resetWorld(this scene: Scene3D, row: int32): void {
	scene.worlds[row] = identity();
	scene.worldChanges[row] = scene.worldPass + 1;
}

@inline export function markItemDirty(this scene: Scene3D, index: int32): void {
	scene.queueItemWrite(index, ItemWrite.Whole);
}

@inline export function queueItemWrite(this scene: Scene3D, index: int32, write: ItemWrite): void {
	if (scene.nodes[index].kind != NodeKind.Mesh) { return; }
	const payload: int32 = scene.nodes[index].payload;
	const slot: int32 = scene.meshes[payload].drawSlot;
	const queued: ItemWrite = scene.meshes[payload].itemWrite;
	if (slot < 0 || queued == ItemWrite.Whole || queued == write) { return; }
	scene.meshes[payload].itemWrite = write;
	if (queued == ItemWrite.None) { scene.dirtySlots.push(slot); }
}
