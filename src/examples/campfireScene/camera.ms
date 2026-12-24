import { originTopLeft } from "../../gpu/door";
import { LowResView } from "../../void3d/blit";
import { Bounds3D } from "../../void3d/bounds";
import { Vec3, vec3, identity } from "../../math/math3d";
import { NodeId3D, NodeKind } from "../../void3d/scene";
import { Camera3D, ProjectionKind, CameraView } from "../../void3d/camera";
import { Ray } from "../../void3d/ray";
import { PickHit, PickError, pickNearest } from "../../void3d/pick";
import { context, tree } from "./stage";

const UNITS_ON_SHORT_SIDE: float32 = 20.0;
const CAMERA_YAW: float32 = 0.785398;
const CAMERA_PITCH: float32 = 0.6;

export enum PixelOfError {
	StaleNode,
	NotAMeshNode,
	NoMeshData,
}

let cameraSnap: boolean = true;
let panTexelsPerFrame: float32 = 0.0;
let shownView: CameraView = { viewProj: identity(), inverseViewProj: identity() };
let shownBlit: LowResView = {};
let shownHeight: int32 = 0;

// For the M4 checks: whether the camera snaps to the texel grid, and how far it slides along its
// right axis each frame, in low-res texels. The default is the pixel-perfect camera; the M2/M3
// baseline captures turn the snap off, because the spike's camera did not have one
// (docs/VOID3D.md, M4 as built).
export function configureCampfireCamera(snap: boolean, panPerFrame: float32): void {
	cameraSnap = snap;
	panTexelsPerFrame = panPerFrame;
}

export function campfireCamera(texelWidth: int32, texelHeight: int32, frame: int32): Camera3D {
	const shortSide: float32 = Math.min(texelWidth, texelHeight) as float32;
	const worldPerTexel: float32 = UNITS_ON_SHORT_SIDE / shortSide;
	let camera: Camera3D = {
		position: vec3(0.0, 0.0, 0.0),
		yaw: CAMERA_YAW,
		pitch: CAMERA_PITCH,
		projection: {
			kind: ProjectionKind.Orthographic, worldPerTexel: worldPerTexel, snap: cameraSnap,
		},
		nearPlane: -50.0,
		farPlane: 50.0,
	};
	const slide: float32 = panTexelsPerFrame * (frame as float32) * worldPerTexel;
	camera.position = camera.basisOf().right.scaled(slide);
	return camera;
}

export function keepShown(view: CameraView, blit: LowResView, framebufferHeight: int32): void {
	shownView = view;
	shownBlit = blit;
	shownHeight = framebufferHeight;
}

// Host pixels count rows from the top (sokol_app events, Android MotionEvent); the blit's
// framebuffer pixels count them from the bottom on GL.
function flipRowIfGl(row: float32): float32 {
	if (originTopLeft()) { return row; }
	return (shownHeight as float32) - row;
}

// The host pixel under the centre of a mesh node's bounds in the last frame drawn.
export function campfirePixelOf(id: NodeId3D): Result<Vec3, PixelOfError> {
	if (!tree.isLive(id)) { return Result.err(PixelOfError.StaleNode); }
	if (tree.nodes[id.index].kind != NodeKind.Mesh) {
		return Result.err(PixelOfError.NotAMeshNode);
	}
	const mesh: int32 = tree.meshes[tree.nodes[id.index].payload].mesh.index;
	if (mesh < 0 || mesh >= (context.meshData.length as int32)) {
		return Result.err(PixelOfError.NoMeshData);
	}
	const box: Bounds3D = context.meshData[mesh].bounds;
	const centre: Vec3 = box.center() * tree.worlds[id.index];
	const pixel: Vec3 = shownView.project(centre, shownBlit, originTopLeft());
	return Result.ok(vec3(pixel.x, flipRowIfGl(pixel.y), pixel.z));
}

export function campfireTap(hostX: float32, hostY: float32): Result<PickHit, PickError> {
	const ray: Ray =
		shownView.rayFromScreen(hostX, flipRowIfGl(hostY), shownBlit, originTopLeft());
	return pickNearest(tree, ray);
}
