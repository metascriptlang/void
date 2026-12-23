import { Mat4, inverse, scaling, translation } from "../../math/math3d";
import { ParticleSystemAsset, ShapeType } from "../asset";
import { DepthRows } from "../collisionBlock";
import { DepthCamera } from "../sceneDepth";
import { flag } from "../simTables";
import { AxisRows, axisRows } from "../spawnRun";
import { vec4f } from "../../shader/std";
import { xyzw } from "./rows";

export function depthRows(camera: DepthCamera, thickness: float32): DepthRows {
	const w: float32 = camera.width as float32;
	const h: float32 = camera.height as float32;
	const beside: float32 = camera.orthographic ? 32.0 : 2.0;
	const toPixel: Mat4 = camera.toClip
		* scaling(w * 0.5, -h * 0.5, 1.0) * translation(w * 0.5, h * 0.5, 0.0);
	const back: Mat4 = toPixel.inverse();
	const there: AxisRows = axisRows(toPixel);
	const here: AxisRows = axisRows(back);
	return {
		toPixelX: there.x, toPixelY: there.y,
		toPixelW: vec4f(toPixel.m14, toPixel.m24, toPixel.m34, toPixel.m44),
		toSimX: here.x, toSimY: here.y, toSimZ: here.z,
		toSimW: vec4f(back.m14, back.m24, back.m34, back.m44),
		viewEye: xyzw(camera.eye, flag(camera.orthographic)),
		viewForward: xyzw(camera.forward, -camera.forward.dot(camera.eye)),
		viewScreen: vec4f(w, h, thickness, beside),
	};
}

// The first part of `asset` the CPU target does not run, or "" when it runs all of it.
export function cpuSimGap(asset: Borrow<ParticleSystemAsset>): string {
	if (asset.collision.enabled && asset.collision.depth) {
		return "collision.depth, which reads the GPU's depth buffer";
	}
	return asset.shape.enabled && asset.shape.shapeType == ShapeType.SceneDepth ?
		"ShapeType.SceneDepth, which reads the GPU's depth buffer" : "";
}
