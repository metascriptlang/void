import { stop } from "../stop";
import { DrawContext } from "../draw/context";
import { tallyMaterialPin, clearMaterialTally } from "../draw/materials";
import { tallyMeshPin, clearMeshTally } from "../draw/meshHolders";
import { NodeKind } from "./node";
import { MeshInstance } from "./tables";
import { Scene3D } from "./state";

// Every live mesh and material of the mesh nodes among the first `count` in scene.stack has a pin
// for each node about to let one go.
export function checkPins(scene: Scene3D, count: int32, call: string): void {
	const context: DrawContext = scene.context;
	let covered: boolean = true;
	for (let k = 0; k < count; k++) {
		const node: int32 = scene.stack[k];
		if (scene.nodes[node].kind != NodeKind.Mesh) { continue; }
		const instance: MeshInstance = scene.meshes[scene.nodes[node].payload];
		if (!tallyMeshPin(context, instance.mesh)) { covered = false; }
		if (instance.ownMesh && !tallyMeshPin(context, instance.morphBase)) { covered = false; }
		if (!tallyMaterialPin(context, instance.material)) { covered = false; }
		const run = instance.instances;
		if (run !== null && !tallyMeshPin(context, run.stream)) { covered = false; }
	}
	for (let k = 0; k < count; k++) {
		const node: int32 = scene.stack[k];
		if (scene.nodes[node].kind != NodeKind.Mesh) { continue; }
		const instance: MeshInstance = scene.meshes[scene.nodes[node].payload];
		clearMeshTally(context, instance.mesh);
		if (instance.ownMesh) { clearMeshTally(context, instance.morphBase); }
		clearMaterialTally(context, instance.material);
		const run = instance.instances;
		if (run !== null) { clearMeshTally(context, run.stream); }
	}
	if (!covered) { stopOnPinTaken(call); }
}

export function stopOnPinTaken(call: string): void {
	stop(`${call} found a node's pin taken through the context`);
}
