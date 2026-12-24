import { approx } from "./helpers";
import { Vec3 } from "../math/math3d";

export function near(a: float32, b: float32, tolerance: float32 = 1e-4): boolean {
	const d: float32 = a - b;
	return d < tolerance && d > -tolerance;
}

export function within(a: float32, b: float32, tolerance: float32 = 1e-4): boolean {
	return Math.abs(a - b) <= tolerance;
}

export function nearXyz(a: Vec3, x: float32, y: float32, z: float32): boolean {
	return approx(a.x, x) && approx(a.y, y) && approx(a.z, z);
}

export function nearVec(a: Vec3, b: Vec3): boolean {
	return approx(a.x, b.x) && approx(a.y, b.y) && approx(a.z, b.z);
}
