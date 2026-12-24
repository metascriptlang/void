import { Vec3 } from "../../src/math/math3d";
import { LowResView } from "../../src/void3d/blit";
import { CameraView } from "../../src/void3d/camera";
import { voidCapturePixel } from "../capture/capture.h";

export function capturedAt(view: CameraView, point: Vec3, screen: LowResView): int64 {
	const at: Vec3 = view.project(point, screen);
	return voidCapturePixel(0, at.x as int32, at.y as int32);
}
