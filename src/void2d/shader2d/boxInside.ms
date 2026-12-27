import { Vec4f, builtin, vec2f, vec4f } from "../../shader/std";
import { UiAttributes, UiVertexBindings } from "./uiVertex";

export struct BoxInsideVaryings {
	vFill: Vec4f;
	@builtin(position) clip: Vec4f;
}

export struct BoxInsideInput {
	vFill: Vec4f;
}

// An upright box in its fill alone, for the part of it that a scissor keeps clear of its edges: GPUI's
// opaque pass (shaders.metal:452-478 @a923622) returns the colour and nothing else.
export function boxInsideVs(input: UiAttributes, b: UiVertexBindings): BoxInsideVaryings {
	const viewport = b.ui_params.viewport;
	const size = input.corner * input.iOriginSize.zw;
	const x = size.x * input.iAffine.x + input.iOriginSize.x + b.ui_params.shift.x;
	const y = size.y * input.iAffine.w + input.iOriginSize.y + b.ui_params.shift.y;
	const ndc = vec2f(x / viewport.x * 2.0 - 1.0, 1.0 - y / viewport.y * 2.0);
	return { vFill: input.iColorFill, clip: vec4f(ndc, 0.0, 1.0) };
}

export function boxInsideFs(input: BoxInsideInput): Vec4f {
	return input.vFill;
}
