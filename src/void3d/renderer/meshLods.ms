import { Vec3, vec3 } from "../../math/math3d";
import { DrawItem } from "../draw";
import { ItemCulls } from "../itemCull";
import { CAMERA_EYE, CAMERA_NEAR, CAMERA_PROJECTION_X, CAMERA_PROJECTION_Y } from "../camera";
import { screenRatioFor, rangeFor } from "../meshLod";
import { RendererError } from "./errors";
import { Renderer, stopOnClosed } from "./state";

// Gives each item that carries a LOD pick the range of the level `camera` sees it at, or marks it
// culled when it is smaller on screen than the pick's floor. Runs before beginFrame, which then
// checks the picked range as it checks any other.
export function pickMeshLods(
	renderer: Renderer,
	ref items: Vec<DrawItem>,
	camera: Readonly<Span<float32>>,
	culls: ItemCulls | null = null,
): Result<void, RendererError> {
	if (renderer.closed) { stopOnClosed("pickMeshLods"); }
	if ((camera.length as int32) != renderer.cameraBlock.length) {
		return Result.err(RendererError.CameraBlockLength);
	}
	const eye: Vec3 = vec3(camera[CAMERA_EYE], camera[CAMERA_EYE + 1], camera[CAMERA_EYE + 2]);
	if (culls !== null) {
		for (const i of culls.lods) {
			if (i >= (items.length as int32) || items[i].lod === null) { continue; }
			const done: Result<void, RendererError> = pickMeshLod(renderer, items, i, eye, camera);
			if (!done.ok) { return done; }
		}
		return Result.ok(null);
	}
	for (let i = 0; i < (items.length as int32); i++) {
		if (items[i].lod === null) { continue; }
		const done: Result<void, RendererError> = pickMeshLod(renderer, items, i, eye, camera);
		if (!done.ok) { return done; }
	}
	return Result.ok(null);
}

function pickMeshLod(
	renderer: Renderer,
	ref items: Vec<DrawItem>,
	i: int32,
	eye: Vec3,
	camera: Readonly<Span<float32>>,
): Result<void, RendererError> {
	const pick = items[i].lod;
	if (pick === null) { return Result.ok(null); }
	const source = items[i].lodSource;
	if (source !== null) {
		if (source >= i || items[source].lod === null) {
			return Result.err(RendererError.MeshLod);
		}
		items[i].lodRatio = items[source].lodRatio;
	} else {
		const own = pick.screenRatioFor(items[i].world, eye, camera[CAMERA_PROJECTION_X],
			camera[CAMERA_PROJECTION_Y], camera[CAMERA_NEAR], renderer.meshLodScale);
		if (!own.ok) { return Result.err(RendererError.MeshLod); }
		items[i].lodRatio = own.value;
	}
	const picked = pick.rangeFor(items[i].lodRatio);
	if (!picked.ok) { return Result.err(RendererError.MeshLod); }
	const range = picked.value;
	items[i].lodCulled = range === null;
	if (range !== null) { items[i].range = { base: range.base, count: range.count }; }
	return Result.ok(null);
}
