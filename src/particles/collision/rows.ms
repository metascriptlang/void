import { Vec3 } from "../../math/math3d";
import { Vec4f, vec4f } from "../../shader/std";

export const ZERO_ROW: Vec4f = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };

export function xyzw(v: Vec3, w: float32): Vec4f { return vec4f(v.x, v.y, v.z, w); }

export function inMask(mask: uint32, layer: int32): boolean {
	return (mask & ((1 as uint32) << (layer as uint32))) != 0;
}
