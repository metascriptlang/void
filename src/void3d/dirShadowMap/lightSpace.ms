import { Vec3, Mat4, vec3 } from "../../math/math3d";
import { CameraBasis } from "../camera";

// The light block holds the direction toward the light (scene.ms collectLights).
export function lightBasis(toLight: Vec3): CameraBasis {
	const length: float32 = toLight.length();
	const forward: Vec3 =
		length > 0.0 ? vec3(0.0, 0.0, 0.0) - toLight.normalized() : vec3(0.0, -1.0, 0.0);
	const reference: Vec3 = forward.y > 0.99 || forward.y < -0.99 ?
		vec3(0.0, 0.0, -1.0) : vec3(0.0, 1.0, 0.0);
	const right: Vec3 = forward.cross(reference).normalized();
	return { right: right, up: right.cross(forward), forward: forward };
}

// NDC to the map: x and y to texel space, whose row 0 is the top.
export function mapMatrix(): Mat4 {
	return {
		m11: 0.5, m12: 0.0, m13: 0.0, m14: 0.0,
		m21: 0.0, m22: -0.5, m23: 0.0, m24: 0.0,
		m31: 0.0, m32: 0.0, m33: 1.0, m34: 0.0,
		m41: 0.5, m42: 0.5, m43: 0.0, m44: 1.0,
	};
}
