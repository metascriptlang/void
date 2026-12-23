import { destroyBuffer, destroyImage } from "../gpu3d";
import { destroyView } from "../../gpu/door";
import { Texture, DetachedHandles } from "../../gpu/texture";
import { releaseImage } from "../../assets/imageLoad";
import { GpuMesh, EXTERNAL_GENERATION } from "./gpuMesh";
import { DrawContext, stopOnClosedContext } from "./context";

export function doom(context: DrawContext, buffer: uint32, generation: int32): void {
	if (buffer != 0) { context.doomed.push({ buffer: buffer, generation: generation }); }
}

// A caller's buffers (EXTERNAL_GENERATION) are not ours to destroy.
export function doomBuffersOf(context: DrawContext, mesh: GpuMesh): void {
	if (mesh.generation == EXTERNAL_GENERATION || mesh.generation == 0) { return; }
	doom(context, mesh.vertexBuffer, mesh.generation);
	doom(context, mesh.indexBuffer, mesh.generation);
	doom(context, mesh.instanceBuffer, mesh.generation);
	doom(context, mesh.drawRecord, mesh.generation);
}

export function doomOwner(context: DrawContext, owner: Texture): void {
	const handles: DetachedHandles = owner.detach();
	if (handles.image != 0 || handles.view != 0) {
		context.doomedTextures.push({
			image: handles.image,
			view: handles.view,
			generation: handles.generation,
		});
	}
}

// Destroys the doomed buffers, images and views of GPU context `generation` and drops the rest:
// one of an older context died with it, and its handle may name an object of the new one
// (docs/VOID3D.md, Android lifecycle).
export function buryDoomed(context: DrawContext, generation: int32): int32 {
	if (context.closed) { stopOnClosedContext("buryDoomed"); }
	let destroyed: int32 = 0;
	for (const doomed of context.doomed) {
		if (doomed.generation != generation) { continue; }
		destroyBuffer(doomed.buffer);
		destroyed = destroyed + 1;
	}
	while ((context.doomed.length as int32) > 0) { context.doomed.pop(); }
	for (const doomed of context.doomedTextures) {
		if (doomed.generation != generation) { continue; }
		destroyView(doomed.view);
		destroyImage(doomed.image);
		destroyed = destroyed + 1;
	}
	while ((context.doomedTextures.length as int32) > 0) { context.doomedTextures.pop(); }
	for (const image of context.doomedImages) { image.releaseImage(); }
	while ((context.doomedImages.length as int32) > 0) { context.doomedImages.pop(); }
	return destroyed;
}
