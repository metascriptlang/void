// The depth that runs from 1 at the near plane to 0 at the far one (setReverseDepth): what a state, an
// attachment and a projection become for it.
import { LoadAction, PixelFormat, StoreAction } from "../gpu/door";
import { Compare, RenderState } from "../gpu/state";
import { RenderTarget, SWAPCHAIN_LAYOUT, TargetLayout, layoutOf } from "../gpu/target";
import { Mat4, Vec3, Vec4, vec3, vec4 } from "../math/math3d";
import { depthCamera } from "../particles/sceneDepth";
import { vec4f } from "../shader/std";
import { Camera3D, CameraView, ProjectionKind } from "../void3d/camera";
import { outlineDepth } from "../void3d/shader3d";

const FAR_POINT: Vec3 = { x: 12.0, y: -7.0, z: -100.0 };

function viewAt(kind: ProjectionKind): CameraView {
	const camera: Camera3D = {
		position: vec3(40.0, 12.0, 100.0), yaw: 0.38, pitch: -0.11, nearPlane: 0.05, farPlane: 4000.0,
		projection: kind == ProjectionKind.Perspective ?
			{ kind: ProjectionKind.Perspective, fovY: 0.6 } :
			{ kind: ProjectionKind.Orthographic, worldPerTexel: 0.5, snap: false },
	};
	const resolved = camera.resolve(320, 240);
	if (!resolved.ok) { unreachable; }
	return resolved.value;
}

function depthOf(point: Vec3, m: Mat4): float32 {
	const clip: Vec4 = vec4(point.x, point.y, point.z, 1.0) * m;
	return clip.z / clip.w;
}

// How far a point lies from itself after a trip through `m`'s clip space and back.
function lost(point: Vec3, m: Mat4, back: Mat4): float32 {
	const clip: Vec4 = vec4(point.x, point.y, point.z, 1.0) * m;
	const k: float32 = 1.0 / clip.w;
	const seen: Vec4 = vec4(clip.x * k, clip.y * k, clip.z * k, 1.0) * back;
	return (vec3(seen.x / seen.w, seen.y / seen.w, seen.z / seen.w) - point).length();
}

test "a state keeps the same pixels: nearer and farther trade places, and so does the way a bias pushes" {
	const swapped: Vec<Compare> = [
		Compare.Less, Compare.LessEqual, Compare.Greater, Compare.GreaterEqual,
	];
	const farther: Vec<Compare> = [
		Compare.Greater, Compare.GreaterEqual, Compare.Less, Compare.LessEqual,
	];
	const plain: RenderState = RenderState.defaults().withDepthBias(-4, 1.5);
	for (let i = 0; i < swapped.length; i++) {
		assert plain.withDepth(true, swapped[i]).withReversedDepth().depthTest == farther[i];
	}
	for (const kept of [Compare.Always, Compare.Never, Compare.Equal, Compare.NotEqual]) {
		assert plain.withDepth(false, kept).withReversedDepth().depthTest == kept;
	}
	const turned: RenderState = plain.withReversedDepth();
	assert turned.depthBias == 4 && turned.depthSlope == -1.5;
	assert turned.withReversedDepth() == plain;
}

test "a reversed target clears its far plane to 0, and a pass into it has a layout that says so" {
	const target: RenderTarget = RenderTarget.unallocated(PixelFormat.Depth, true);
	const plain = target.asDepth(LoadAction.Clear, 1.0, StoreAction.Store);
	target.reversed = true;
	const turned = target.asDepth(LoadAction.Clear, 1.0, StoreAction.Store);
	assert plain.clear == 1.0 && !layoutOf([], plain).reversedDepth;
	assert turned.clear == 0.0 && layoutOf([], turned).reversedDepth;
	assert layoutOf([], turned).formatBits() == layoutOf([], plain).formatBits();
	const environment: TargetLayout = layoutOf([], plain);
	const screen: TargetLayout = { ...SWAPCHAIN_LAYOUT, reversedDepth: true };
	assert screen.resolvedIn(environment).reversedDepth;
	assert !SWAPCHAIN_LAYOUT.resolvedIn(environment).reversedDepth;
}

test "a turned projection stores 1 less the depth, and gives a far point back a hundred times closer" {
	for (const kind of [ProjectionKind.Perspective, ProjectionKind.Orthographic]) {
		const m: Mat4 = viewAt(kind).viewProj;
		const turned: Mat4 = m.withReversedDepth();
		assert Math.abs(depthOf(FAR_POINT, m) + depthOf(FAR_POINT, turned) - 1.0) < 1.0e-6;
	}
	const view: CameraView = viewAt(ProjectionKind.Perspective);
	const turned: Mat4 = view.viewProj.withReversedDepth();
	const before: float32 = lost(FAR_POINT, view.viewProj, view.inverseViewProj);
	const after: float32 = lost(FAR_POINT, turned, turned.inverse());
	assert after * 100.0 < before, `${after} units off, against ${before}`;
}

test "a depth camera looks the same way from the same eye, and only its clip space is turned" {
	for (const kind of [ProjectionKind.Perspective, ProjectionKind.Orthographic]) {
		const m: Mat4 = viewAt(kind).viewProj;
		const plain = depthCamera(m, 320, 240);
		const turned = depthCamera(m, 320, 240, true);
		assert turned.reversed && turned.toClip == m.withReversedDepth();
		assert turned.eye == plain.eye && turned.forward == plain.forward;
		assert turned.orthographic == plain.orthographic;
	}
}

test "a mesh's outline comes toward the eye by the same depth, whichever way the depth runs" {
	const standard = outlineDepth(vec4f(0.0, 0.0, 3.0, 4.0), 0.125, false);
	const turned = outlineDepth(vec4f(0.0, 0.0, 1.0, 4.0), 0.125, true);
	assert standard.z / standard.w == 0.625;
	assert turned.z / turned.w == 0.375;
}
