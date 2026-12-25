import { destroyBuffer } from "../../void3d/gpu3d";
import { EXTERNAL_GENERATION, GpuMesh, rebuildMeshes } from "../../void3d/draw";
import { context } from "./stage";
import { rebuildBillboards } from "./billboards";
import { NO_BUFFER } from "../../gpu/handles";

const NEVER_REBUILD: int32 = -1;

let rebuildAtFrame: int32 = NEVER_REBUILD;

// For the M5 check: at this frame, tell the renderer that every mesh's handles came from a GPU
// context that is gone, so its rebuild path re-uploads the ones that carry CPU data. Off
// Android `contextGeneration()` never moves, so nothing else here ever exercises that branch.
// The frames captured after it say whether the rebuilt buffers draw the same pixels. The
// default never does it.
export function configureCampfireRebuildAt(frame: int32): void {
	rebuildAtFrame = frame;
}

function loseHandles(ref mesh: GpuMesh): void {
	if (mesh.vertexBuffer != NO_BUFFER) { destroyBuffer(mesh.vertexBuffer); }
	if (mesh.indexBuffer != NO_BUFFER) { destroyBuffer(mesh.indexBuffer); }
	if (mesh.isStream() && mesh.instanceBuffer != NO_BUFFER) { destroyBuffer(mesh.instanceBuffer); }
	mesh.generation = 0;
}

export function rebuildWhenAsked(frame: int32): void {
	if (frame != rebuildAtFrame) { return; }
	rebuildBillboards();
	for (let i = 0; i < (context.meshes.length as int32); i++) {
		if (context.meshes[i].generation != EXTERNAL_GENERATION) {
			loseHandles(context.meshes[i]);
		}
	}
	rebuildMeshes(context);
}
