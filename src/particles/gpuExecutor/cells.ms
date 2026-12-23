import { CUSTOM1_X } from "../columns";
import { Vec3u, builtin, vec2i, vec2u } from "../../shader/std";

// The colliders of the trigger a particle was in, one bit each: customData, whose columns these
// are, keeps a system on the CPU.
export const INSIDE: int32 = CUSTOM1_X;

export struct SimInput {
	@builtin(globalInvocationId) id: Vec3u;
}

export function cell(column: int32, stride: uint32, slot: uint32): uint32 {
	return vec2u(vec2i(column, 0)).x * stride + slot;
}
