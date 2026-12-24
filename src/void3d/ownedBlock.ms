import { UniformBlock } from "./material";
import { DrawContext, reserveUniforms } from "./draw";
import { UniformError, ownRange } from "./uniformPool";

// The caller checked that the pool fits the block, and owns it, so nothing but the caller can
// release it.
export function reserveOwned(context: DrawContext, slot: int32, length: int32): UniformBlock {
	const reserved: Result<UniformBlock, UniformError> = reserveUniforms(context, slot, length);
	if (!reserved.ok) { unreachable; }
	if (!ownRange(context.uniforms, reserved.value).ok) { unreachable; }
	return reserved.value;
}
