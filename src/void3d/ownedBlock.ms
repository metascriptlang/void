import { UniformBlock } from "./material";
import { DrawContext, reserveUniforms } from "./draw";
import { UniformError, ownRange } from "./uniformPool";

export function reserveOwned(context: DrawContext, slot: int32, length: int32): UniformBlock {
	const reserved: Result<UniformBlock, UniformError> = reserveUniforms(context, slot, length);
	if (!reserved.ok) { unreachable; }
	if (!ownRange(context.uniforms, reserved.value).ok) { unreachable; }
	return reserved.value;
}
