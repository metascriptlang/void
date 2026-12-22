// What a camera last drew, for the collision module's `depth`: its depth buffer and the camera, given to
// a system each frame before its update (`sys.sceneDepth = renderer.depthSeen()`). The buffer is the
// frame before's, as the one Unity's effects read is (VFXCameraBufferTypes.Depth, the camera's last).

import { Mat4, Vec3, identity, inverse, inverseAffine, normalized, vec3 } from "../math/math3d";

// The camera a depth buffer of width x height was drawn from.
export struct DepthCamera {
	// World space to clip space, or the simulation's (seenFrom).
	toClip: Mat4;
	eye: Vec3;
	forward: Vec3;
	orthographic: boolean;
	width: int32;
	height: int32;
	// Whether the buffer's first row is the top of the screen (door originTopLeft), and whether it
	// stores clip depth as it is or from -1..1 (door depthZeroToOne).
	originTopLeft: boolean;
	depthZeroToOne: boolean;
}

export struct SceneDepth {
	// The depth buffer as a texture, 0 before the first frame: nothing collides with it then.
	view: uint32;
	camera: DepthCamera;
}

export function noSceneDepth(): SceneDepth {
	const zero: Vec3 = vec3(0.0, 0.0, 0.0);
	return {
		view: 0,
		camera: {
			toClip: identity(), eye: zero, forward: zero, orthographic: false, width: 0, height: 0, originTopLeft: true,
			depthZeroToOne: true,
		},
	};
}

// The camera of `viewProj`. A perspective one's eye is where w and both screen axes are 0 and it looks
// where w grows; an orthographic one looks where depth grows, from its near plane's middle.
export function depthCamera(
	viewProj: Mat4, width: int32, height: int32, originTopLeft: boolean, depthZeroToOne: boolean,
): DepthCamera {
	const back: Mat4 = viewProj.inverse();
	const orthographic: boolean = viewProj.m14 == 0.0 && viewProj.m24 == 0.0 && viewProj.m34 == 0.0;
	const eye: Vec3 = orthographic
		? vec3(back.m41, back.m42, back.m43).scaled(1.0 / back.m44)
		: vec3(back.m31, back.m32, back.m33).scaled(1.0 / back.m34);
	const forward: Vec3 = orthographic
		? vec3(viewProj.m13, viewProj.m23, viewProj.m33) : vec3(viewProj.m14, viewProj.m24, viewProj.m34);
	return {
		toClip: viewProj, eye, forward: forward.normalized(), orthographic, width, height, originTopLeft, depthZeroToOne,
	};
}

// The camera in the space `world` places. Depths stay in world units, so `forward` carries the scale.
export function seenFrom(c: DepthCamera, world: Mat4): DepthCamera {
	const f: Vec3 = c.forward;
	return {
		...c, toClip: world * c.toClip, eye: c.eye * world.inverseAffine(),
		forward: vec3(
			f.x * world.m11 + f.y * world.m12 + f.z * world.m13, f.x * world.m21 + f.y * world.m22 + f.z * world.m23,
			f.x * world.m31 + f.y * world.m32 + f.z * world.m33,
		),
	};
}
