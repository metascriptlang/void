import { ScalarKind, ShaderTypeKind, TextureShape, isArrayTexture } from "./shaderType";
import { Intrinsic, isSampling } from "./intrinsic";
import { ExprKind, ShaderExpr } from "./expression";

// The operands of a sample before its constant offset: texture, sampler, coordinates, the layer
// of an array, then the level, bias, reference or two derivatives.
export function sampleBase(e: ShaderExpr): int32 {
	let tail = 1;
	if (e.intrinsic == Intrinsic.TextureSample) { tail = 0; }
	if (e.intrinsic == Intrinsic.TextureSampleGrad) { tail = 2; }
	return 3 + (isArrayTexture(e.operands[0].type) ? 1 : 0) + tail;
}

export function hasOffset(e: ShaderExpr): boolean {
	return isSampling(e.intrinsic) && e.operands.length > 0 &&
		e.operands.length == sampleBase(e) + 1;
}

export function offsetOf(e: ShaderExpr): ShaderExpr {
	return e.operands[sampleBase(e)];
}

export function offsetRows(shape: TextureShape): int32 {
	if (shape == TextureShape.D3) { return 3; }
	const plane = shape == TextureShape.D2 || shape == TextureShape.D2Array ||
		shape == TextureShape.Depth2d || shape == TextureShape.Depth2dArray;
	return plane ? 2 : 0;
}

export const OFFSET_MIN = -8;
export const OFFSET_MAX = 7;

// The texel offsets of a constant vector of i32 literals, or none when it is anything else.
export function offsetParts(e: ShaderExpr): float64[] {
	let parts: float64[] = [];
	if (e.kind != ExprKind.Construct || e.type.kind != ShaderTypeKind.Vector ||
		e.type.scalar != ScalarKind.I32 || e.operands.length != e.type.rows) {
		return parts;
	}
	for (const o of e.operands) {
		if (o.kind != ExprKind.Literal || o.type.kind != ShaderTypeKind.Scalar ||
			o.type.scalar != ScalarKind.I32) {
			return [];
		}
		parts.push(o.value);
	}
	return parts;
}
