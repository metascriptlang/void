import { MotionValue, ValueKind } from "pulse/src/document";

export function fail(message: string): never {
	throw new Error("motion: " + message);
}

export function uniformScale(slot: string, axes: float32[]): float64 {
	for (const axis of axes) {
		if (axis !== axes[0]) {
			fail(slot + ".scale reads a non-uniform scale; bind its axes instead");
		}
	}
	return axes[0];
}

export function numberOf(slot: string, name: string, value: MotionValue): float32 {
	if (value.kind !== ValueKind.Number) { fail(slot + "." + name + " is bound as a number"); }
	return value.number as float32;
}
