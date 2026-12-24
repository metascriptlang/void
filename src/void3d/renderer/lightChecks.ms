import { Mat4 } from "../../math/math3d";
import { CameraView } from "../camera";

// pbr/SpotLight.hx generateLightProj and Light.hx screenToUv (157): the cookie spot's camera,
// which is the spot map's (spotShadowView), then NDC to the texture's uv, row 0 at the top as
// an uploaded image's is on every backend.
export function cookieMapOf(view: CameraView): Mat4 {
	const uv: Mat4 = {
		m11: 0.5, m12: 0.0, m13: 0.0, m14: 0.0,
		m21: 0.0, m22: -0.5, m23: 0.0, m24: 0.0,
		m31: 0.0, m32: 0.0, m33: 1.0, m34: 0.0,
		m41: 0.5, m42: 0.5, m43: 0.0, m44: 1.0,
	};
	return view.viewProj * uv;
}

export function viewMatches(view: CameraView, camera: Readonly<Span<float32>>): boolean {
	const m: Mat4 = view.viewProj;
	const values: Vec<float32> = [
		m.m11, m.m12, m.m13, m.m14, m.m21, m.m22, m.m23, m.m24,
		m.m31, m.m32, m.m33, m.m34, m.m41, m.m42, m.m43, m.m44,
	];
	for (let i = 0; i < 16; i++) {
		if (values[i] != camera[i]) { return false; }
	}
	return true;
}
