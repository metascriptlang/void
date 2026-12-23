import { Vec3f, max } from "../../shader/std";

export const PI: float32 = 3.14159265358979;
export const RECIPROCAL_PI: float32 = 0.318309886183791;

export function squared(x: float32): float32 {
	return x * x;
}

export function brightest(color: Vec3f): float32 {
	return max(color.x, max(color.y, color.z));
}
