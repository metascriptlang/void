// h2d.ObjectFollower: where a 2D node that follows a 3D one stands, such as a name over a head, and
// whether it shows. The caller moves its own node there each frame, after the scene and the camera:
//
//     const at = scene.followedPlace(head, view, blit, name.width, name.height, follow);
//     name.setVisible(at.shown).setPosition(at.x, at.y);

import { Vec3, vec3 } from "../math/math3d";
import { LowResView } from "./blit";
import { CameraView } from "./camera";
import { NodeFlag, NodeId3D, Scene3D, isLive, worldOf } from "./scene";
import { coveredBefore } from "./pick";
import { Ray } from "./ray";

export struct Follow {
	// From the object's origin in world units; along the camera's right, up and forward when
	// `cameraRelative`.
	offset: Vec3;
	cameraRelative: boolean;
	// The part of the 2D node that stands on the point: 0 its left or top edge, 1 the other one.
	alignX: float32;
	alignY: float32;
	pixelSnap: boolean;
	// Hidden when the object or a node above it is.
	followVisibility: boolean;
	// Hidden while a mesh that is no part of the object covers the point, `depthBias` world units
	// nearer or more. The whole node goes, since a 2D frame has no depth to cut it by.
	hideBehind: boolean;
	depthBias: float32;
}

export struct FollowedPlace {
	// Framebuffer pixels from the top left, the node's own top left corner.
	x: float32;
	y: float32;
	shown: boolean;
}

export function defaults(this typeof Follow): Follow {
	return {
		offset: vec3(0.0, 0.0, 0.0), cameraRelative: false, alignX: 0.0, alignY: 0.0,
		pixelSnap: true, followVisibility: false, hideBehind: false, depthBias: 0.0,
	};
}

function visibleWithParents(scene: Scene3D, object: NodeId3D): boolean {
	let row: int32 = object.index;
	while (row >= 0) {
		if (!scene.flags[row].has(NodeFlag.Visible)) { return false; }
		row = scene.parents[row];
	}
	return true;
}

// `width` and `height` are the 2D node's own size, which the alignment needs. An object that was
// removed shows nothing.
export function followedPlace(
	this scene: Scene3D, object: NodeId3D, view: CameraView, blit: LowResView, width: float32,
	height: float32, follow: Follow,
): FollowedPlace {
	if (!scene.isLive(object)) { return { x: 0.0, y: 0.0, shown: false }; }
	const world = scene.worldOf(object);
	if (!world.ok) { return { x: 0.0, y: 0.0, shown: false }; }
	const origin: Vec3 = vec3(world.value.m41, world.value.m42, world.value.m43);
	const point: Vec3 = origin + (!follow.cameraRelative ? follow.offset :
		view.basis.right.scaled(follow.offset.x) + view.basis.up.scaled(follow.offset.y) +
		view.basis.forward.scaled(follow.offset.z));
	const pixel: Vec3 = view.project(point, blit, true);
	const x: float32 = pixel.x - width * follow.alignX;
	const y: float32 = pixel.y - height * follow.alignY;
	let shown: boolean = pixel.z >= 0.0 && pixel.z <= 1.0 &&
		(!follow.followVisibility || visibleWithParents(scene, object));
	if (shown && follow.hideBehind) {
		const ray: Ray = view.rayFromScreen(pixel.x, pixel.y, blit, true);
		const reach: float32 = (point - ray.origin).length() - follow.depthBias;
		const covered = coveredBefore(scene, ray, reach, object);
		shown = !covered.ok || !covered.value;
	}
	return {
		x: follow.pixelSnap ? Math.round(x) as float32 : x,
		y: follow.pixelSnap ? Math.round(y) as float32 : y, shown,
	};
}
