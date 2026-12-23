import { PassState, passState } from "../../gpu/door";
import {
	DrawContext, MeshId, NO_MESH, HandleError, MeshUploadError, addMeshData, pinMesh, unpinMesh,
	tallyMeshPin, clearMeshTally, releaseMesh,
} from "../draw";
import { MeshData, copy } from "../meshData";
import { Scene3D, NodeId3D, NodeKind, SceneError, NO_NODE_ID, setMeshOf } from "../scene";
import { AnimationClock, AnimationError, Interpolation, keys } from "./clock";

export interface MeshFrameAnimation {
	readonly context: DrawContext;
	clock: AnimationClock;
	name: string;
	target: NodeId3D;
	meshes: Vec<MeshId>;
	bound: boolean;
	shown: MeshId;
	closed: boolean;
}

const UNBOUND: NodeId3D = NO_NODE_ID;

// Vertex-baked frames only step: blending two of them would mean writing vertices into a live
// buffer every frame, and each frame is instead its own uploaded mesh. The animation holds every
// frame, the ones off screen too, with a pin (draw.ms pinMesh), until closeMeshFrames.
export function forMeshes(
	this typeof MeshFrameAnimation,
	context: DrawContext,
	clock: AnimationClock,
	name: string,
	meshes: Readonly<Span<MeshId>>,
): Result<MeshFrameAnimation, AnimationError> {
	context.requireOpen("forMeshes");
	if (clock.interpolation != Interpolation.Step) {
		return Result.err(AnimationError.InterpolatedMeshFrames);
	}
	if (clock.frameCount < 1) { return Result.err(AnimationError.NoFrames); }
	if ((meshes.length as int32) != clock.frameCount) {
		return Result.err(AnimationError.TrackLength);
	}
	for (const mesh of meshes) {
		if (!context.hasMesh(mesh)) {
			const issued: boolean = context.issuedMesh(mesh);
			return Result.err(issued ? AnimationError.BadMesh : AnimationError.ForeignMesh);
		}
	}
	let kept: Vec<MeshId> = [];
	for (const mesh of meshes) {
		const pinned: Result<int32, HandleError> = pinMesh(context, mesh);
		if (!pinned.ok) { unreachable; }
		kept.push(mesh);
	}
	return Result.ok({
		context: context,
		clock: clock,
		name: name,
		target: UNBOUND,
		meshes: kept,
		bound: false,
		shown: NO_MESH,
		closed: false,
	});
}

// The animation unpins its frames and holds none after; the node keeps the one it shows. A freed
// frame holds no pin.
export function closeMeshFrames(animation: MeshFrameAnimation): void {
	if (animation.closed) { stopOnClosed("closeMeshFrames"); }
	if (passState() != PassState.None) {
		console.log("void3d: closeMeshFrames with a pass open; endPass ends it");
		unreachable;
	}
	const context: DrawContext = animation.context;
	let covered: boolean = true;
	for (const mesh of animation.meshes) {
		if (!tallyMeshPin(context, mesh)) { covered = false; }
	}
	for (const mesh of animation.meshes) { clearMeshTally(context, mesh); }
	if (!covered) {
		console.log("void3d: closeMeshFrames found a frame's pin taken through the context");
		unreachable;
	}
	for (const mesh of animation.meshes) {
		if (context.hasMesh(mesh) && !unpinMesh(context, mesh).ok) { unreachable; }
	}
	while ((animation.meshes.length as int32) > 0) { animation.meshes.pop(); }
	animation.closed = true;
}

export function isClosed(this animation: MeshFrameAnimation): boolean {
	return animation.closed;
}

function stopOnClosed(call: string): void {
	console.log(`void3d: ${call} on mesh frames that were closed`);
	unreachable;
}

function requirePaired(animation: MeshFrameAnimation, scene: Scene3D, call: string): void {
	if (animation.closed) { stopOnClosed(call); }
	scene.requireOpen(call);
	if (animation.context.serial != scene.context.serial) { stopOnUnpaired(call); }
}

function stopOnUnpaired(call: string): void {
	console.log(`void3d: ${call} pairs mesh frames with a scene of another context`);
	unreachable;
}

export function bindMeshFrames(
	animation: MeshFrameAnimation,
	scene: Scene3D,
	base: NodeId3D,
): Result<int32, AnimationError> {
	requirePaired(animation, scene, "bindMeshFrames");
	scene.requireOwn(base, "bindMeshFrames");
	if (!scene.isLive(base)) { return Result.err(AnimationError.StaleTarget); }
	const found: Result<NodeId3D, SceneError> = scene.findByName(base, animation.name);
	if (!found.ok) { return Result.err(AnimationError.TargetNotFound); }
	if (scene.nodes[found.value.index].kind != NodeKind.Mesh) {
		return Result.err(AnimationError.NotAMeshNode);
	}
	animation.target = found.value;
	animation.bound = true;
	animation.shown = NO_MESH;
	return Result.ok(found.value.index);
}

function stopOnFrameError(error: SceneError): AnimationError {
	console.log(`void3d: syncMeshFrame got ${error.toString()} from setMeshOf`);
	unreachable;
}

function frameError(error: SceneError): AnimationError {
	return match (error) {
		SceneError.StaleMesh => AnimationError.StaleMesh,
		SceneError.ForeignMesh => AnimationError.ForeignMesh,
		SceneError.StaleNode | SceneError.NodeNotFound | SceneError.StaleMaterial |
			SceneError.ForeignMaterial | SceneError.DetachedNode | SceneError.ForeignSkin |
			SceneError.SkinPalette | SceneError.SkinMesh | SceneError.DrawRange |
			SceneError.MeshLod =>
				stopOnFrameError(error),
	};
}

// Returns 1 when the node was given a new mesh, 0 when the frame it shows is still current.
export function syncMeshFrame(
	animation: MeshFrameAnimation,
	scene: Scene3D,
): Result<int32, AnimationError> {
	requirePaired(animation, scene, "syncMeshFrame");
	if (!animation.bound) { return Result.err(AnimationError.NotBound); }
	if ((animation.meshes.length as int32) < 1) { return Result.err(AnimationError.NoFrames); }
	scene.requireOwn(animation.target, "syncMeshFrame");
	if (!scene.isLive(animation.target)) { return Result.err(AnimationError.StaleTarget); }
	const mesh: MeshId = animation.meshes[animation.clock.keys().first];
	if (mesh == animation.shown) { return Result.ok(0); }
	const swapped: Result<int32, SceneError> = setMeshOf(scene, animation.target, mesh);
	if (!swapped.ok) {
		return Result.err(frameError(swapped.error));
	}
	animation.shown = mesh;
	return Result.ok(1);
}

// Baked frames of one mesh share its topology: every frame has frame 0's vertex count and
// exactly its indices, so a frame swap moves vertices and never changes which triangles exist.
export function checkBakedFrames(frames: Readonly<Span<MeshData>>): Result<int32, AnimationError> {
	const count: int32 = frames.length as int32;
	if (count < 1) { return Result.err(AnimationError.NoFrames); }
	if (!frames[0].validIndices()) { return Result.err(AnimationError.FrameTopology); }
	const vertices: int32 = frames[0].vertexCount();
	const indices: int32 = frames[0].indexCount();
	if (vertices == 0) { return Result.err(AnimationError.FrameTopology); }
	for (let frame = 1; frame < count; frame++) {
		if (!frames[frame].validIndices() || frames[frame].vertexCount() != vertices ||
			frames[frame].indexCount() != indices) {
			return Result.err(AnimationError.FrameTopology);
		}
		for (let i = 0; i < indices; i++) {
			if (frames[frame].indexAt(i) != frames[0].indexAt(i)) {
				return Result.err(AnimationError.FrameTopology);
			}
		}
	}
	return Result.ok(count);
}

// The caller holds each frame once. When one upload is refused, the frames already added are
// released and none is kept.
export function addBakedFrames(
	context: DrawContext,
	frames: Readonly<Span<MeshData>>,
): Result<Vec<MeshId>, AnimationError> {
	const count: int32 = try checkBakedFrames(frames);
	let added: Vec<MeshId> = [];
	for (let frame = 0; frame < count; frame++) {
		const uploaded: Result<MeshId, MeshUploadError> =
			addMeshData(context, frames[frame].copy());
		if (!uploaded.ok) {
			for (const mesh of added) {
				const _left: Result<int32, HandleError> = releaseMesh(context, mesh);
			}
			return Result.err(AnimationError.UploadRefused);
		}
		added.push(uploaded.value);
	}
	return Result.ok(added);
}
