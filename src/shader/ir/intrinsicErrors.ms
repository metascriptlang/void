import {
	ScalarKind,
	ShaderType,
	ShaderTypeKind,
	TextureShape,
	isArrayTexture,
	isDepthShape,
	isIntegral,
	isNumericShape,
	sameShaderType,
	sameShape,
	scalarType,
	texelScalar,
	vectorType,
} from "./shaderType";
import {
	Intrinsic,
	isAtomic,
	isBitsOnIntegers,
	isBitsOp,
	isExplicitSample,
	isSampling,
} from "./intrinsic";
import { ExprKind, ShaderExpr, hasCallOrEffect, rootOf } from "./expression";
import { ResourceKind, ShaderModule, isComparisonSampler } from "./module";
import { OFFSET_MAX, OFFSET_MIN, offsetParts, offsetRows, sampleBase } from "./sampleOffset";

function offsetError(e: ShaderExpr): string {
	const name = e.intrinsic.toString();
	const o = e.operands;
	if (o.length == 0 || o[0].type.kind != ShaderTypeKind.Texture) { return ""; }
	const base = sampleBase(e);
	if (o.length <= base) { return ""; }
	const shape = o[0].type.shape;
	if (o.length > base + 1) { return name + " takes one constant offset, last, as WGSL's"; }
	const rows = offsetRows(shape);
	if (rows == 0) {
		return name + " takes no offset on a " + shape.toString() + " texture, as WGSL's";
	}
	const type = o[base].type;
	if (type.kind != ShaderTypeKind.Vector || type.scalar != ScalarKind.I32 || type.rows != rows) {
		return name + " takes a constant offset of " + String(rows) + " i32 for a " +
			shape.toString() + " texture, as WGSL's";
	}
	const parts = offsetParts(o[base]);
	let inRange = parts.length == rows;
	for (const part of parts) {
		if (part < OFFSET_MIN || part > OFFSET_MAX) { inRange = false; }
	}
	return inRange ? "" : name + " takes a constant offset in [-8, 7], as WGSL's";
}

function multisampleError(e: ShaderExpr): string {
	const name = e.intrinsic.toString();
	const o = e.operands;
	const multisampled = o.length > 0 && o[0].type.kind == ShaderTypeKind.Texture &&
		o[0].type.shape == TextureShape.Multisampled2d;
	if (e.intrinsic == Intrinsic.TextureNumSamples) {
		return o.length == 1 && multisampled ? "" :
			name + " takes one multisampled texture, as WGSL's";
	}
	if (!multisampled) { return ""; }
	if (e.intrinsic == Intrinsic.TextureDimensions && o.length != 1) {
		return name + " of a multisampled texture takes no level, as WGSL's";
	}
	if (e.intrinsic == Intrinsic.TextureLoad &&
		(o.length != 3 || o[2].type.kind != ShaderTypeKind.Scalar ||
		o[2].type.scalar != ScalarKind.I32 && o[2].type.scalar != ScalarKind.U32)) {
		return name + " of a multisampled texture takes coordinates and an i32 or u32 sample " +
			"index, as WGSL's";
	}
	return "";
}

function loadLevelError(e: ShaderExpr): string {
	const o = e.operands.filter((x) => x.type.kind != ShaderTypeKind.Sampler);
	const t = o.length > 0 ? o[0].type : new ShaderType();
	const at = isArrayTexture(t) ? 3 : 2;
	if (t.kind != ShaderTypeKind.Texture || t.shape == TextureShape.Multisampled2d ||
		o.length <= at || !hasCallOrEffect(o[at])) {
		return "";
	}
	return "TextureLoad's level calls a function or writes, and the bounds check reads it " +
		"twice; bind the level to a const first";
}

function storageTexelError(e: ShaderExpr): string {
	const o = e.operands;
	if (o.length == 0 || o[0].type.kind != ShaderTypeKind.StorageTexture) { return ""; }
	const texel = e.intrinsic == Intrinsic.TextureStore ? o[o.length - 1].type : e.type;
	const wanted = texelScalar(o[0].type.format);
	if (texel.kind == ShaderTypeKind.Vector && texel.rows == 4 && texel.scalar == wanted) {
		return "";
	}
	return e.intrinsic.toString() + " of a " + o[0].type.format.toString() +
		" storage texture takes a vec4 of " + wanted.toString() + ", as WGSL's";
}

function arrayLengthError(m: ShaderModule, e: ShaderExpr): string {
	const o = e.operands;
	const buffer = o.length == 1 && o[0].kind == ExprKind.Resource && o[0].index >= 0 &&
		o[0].index < m.resources.length &&
		m.resources[o[0].index].kind == ResourceKind.StorageBuffer;
	if (!buffer) {
		return "ArrayLength takes one storage buffer, as WGSL's takes a runtime-sized array";
	}
	const count = e.type.kind == ShaderTypeKind.Scalar &&
		(e.type.scalar == ScalarKind.U32 || e.type.scalar == ScalarKind.I32);
	return count ? "" : "ArrayLength gives a u32 or an i32 count";
}

function uniformLoadError(e: ShaderExpr): string {
	const o = e.operands;
	if (o.length != 1 || rootOf(o[0]).kind != ExprKind.Workgroup) {
		return "WorkgroupUniformLoad takes a workgroup variable, as WGSL's takes a " +
			"ptr<workgroup, T>";
	}
	const plain = o[0].type.kind == ShaderTypeKind.Scalar ||
		o[0].type.kind == ShaderTypeKind.Vector;
	return plain && e.type.kind == o[0].type.kind && e.type.scalar == o[0].type.scalar ? "" :
		"WorkgroupUniformLoad loads a scalar or a vector";
}

function explicitSampleError(e: ShaderExpr): string {
	const name = e.intrinsic.toString();
	const o = e.operands;
	if (o.length < 3 || o[0].type.kind != ShaderTypeKind.Texture ||
		o[1].type.kind != ShaderTypeKind.Sampler) {
		return name + " takes a texture, a sampler and coordinates first";
	}
	const t = o[0].type;
	if (t.shape == TextureShape.D1 && e.intrinsic != Intrinsic.TextureSampleLevel) {
		return name + " of a D1 texture: WGSL samples it with textureSample and " +
			"textureSampleLevel only";
	}
	const color = !isDepthShape(t.shape) && t.shape != TextureShape.Multisampled2d;
	const depthLevel = isDepthShape(t.shape) && e.intrinsic == Intrinsic.TextureSampleLevel;
	if (!depthLevel && (!color || t.scalar != ScalarKind.F32)) {
		return name + " of a " + t.shape.toString() + " texture of " + t.scalar.toString() +
			": it samples a float color texture here";
	}
	const base = sampleBase(e);
	if (o.length != base && o.length != base + 1) {
		return name + " takes a texture, a sampler, coordinates, a layer of an array, and " +
			(e.intrinsic == Intrinsic.TextureSampleGrad ? "two derivatives" : "a level or bias") +
			", as WGSL's";
	}
	const level = o[base - 1].type;
	if (depthLevel && (level.kind != ShaderTypeKind.Scalar ||
		level.scalar != ScalarKind.I32 && level.scalar != ScalarKind.U32)) {
		return name + " of a " + t.shape.toString() +
			" texture takes an i32 or u32 level, as WGSL's";
	}
	return "";
}

function sampleError(m: ShaderModule, e: ShaderExpr): string {
	const name = e.intrinsic.toString();
	const o = e.operands;
	const typed = o.length >= 2 && o[0].type.kind == ShaderTypeKind.Texture &&
		o[1].type.kind == ShaderTypeKind.Sampler;
	if (isExplicitSample(e.intrinsic)) {
		return typed && isComparisonSampler(m, o[1]) ?
			name + " through a comparison sampler, which needs a depth reference" : "";
	}
	const compare = e.intrinsic != Intrinsic.TextureSample;
	const base = typed ? sampleBase(e) : 0;
	if (!typed || o.length != base && o.length != base + 1) {
		return compare ? name +
			" takes a texture, a sampler, coordinates, for an array texture a " +
			"layer, a depth reference, and an optional constant offset" :
			name + " takes a texture, a sampler, coordinates and, for an array texture, a layer, " +
			"and an optional constant offset";
	}
	if (compare) {
		if (!isComparisonSampler(m, o[1])) {
			return name + " through a sampler that is no comparison sampler binding";
		}
		return isDepthShape(o[0].type.shape) ? "" :
			name + " of a " + o[0].type.shape.toString() + " texture, which holds no depth";
	}
	if (o[0].type.shape == TextureShape.Multisampled2d) {
		return name + " of a multisampled texture";
	}
	return isComparisonSampler(m, o[1]) ?
		name + " through a comparison sampler, which needs a depth reference" : "";
}

function bitsOperands(e: ShaderExpr): ShaderType[] {
	const x = e.operands.length > 0 ? e.operands[0].type : new ShaderType();
	const u = scalarType(ScalarKind.U32);
	return match (e.intrinsic) {
		Intrinsic.ExtractBits => [x, u, u],
		Intrinsic.InsertBits => [x, x, u, u],
		Intrinsic.Pack4x8Unorm | Intrinsic.Pack4x8Snorm => [vectorType(ScalarKind.F32, 4)],
		Intrinsic.Pack2x16Unorm | Intrinsic.Pack2x16Snorm | Intrinsic.Pack2x16Float =>
			[vectorType(ScalarKind.F32, 2)],
		Intrinsic.Unpack4x8Unorm | Intrinsic.Unpack4x8Snorm | Intrinsic.Unpack2x16Unorm |
			Intrinsic.Unpack2x16Snorm | Intrinsic.Unpack2x16Float => [u],
		Intrinsic.CountOneBits | Intrinsic.ReverseBits | Intrinsic.FirstLeadingBit |
			Intrinsic.FirstTrailingBit | Intrinsic.CountLeadingZeros |
			Intrinsic.CountTrailingZeros => [x],
		_ => {
			throw new Error("internal: the operands of intrinsic " + e.intrinsic.toString());
		},
	};
}

function bitsResult(e: ShaderExpr): ShaderType {
	return match (e.intrinsic) {
		Intrinsic.Pack4x8Unorm | Intrinsic.Pack4x8Snorm | Intrinsic.Pack2x16Unorm |
			Intrinsic.Pack2x16Snorm | Intrinsic.Pack2x16Float => scalarType(ScalarKind.U32),
		Intrinsic.Unpack4x8Unorm | Intrinsic.Unpack4x8Snorm => vectorType(ScalarKind.F32, 4),
		Intrinsic.Unpack2x16Unorm | Intrinsic.Unpack2x16Snorm | Intrinsic.Unpack2x16Float =>
			vectorType(ScalarKind.F32, 2),
		_ => bitsOperands(e)[0],
	};
}

function bitsError(e: ShaderExpr): string {
	const name = e.intrinsic.toString();
	const want = bitsOperands(e);
	if (e.operands.length != want.length) {
		return name + " takes " + String(want.length) + " operands, as WGSL's";
	}
	for (let i = 0; i < want.length; i++) {
		if (!sameShaderType(e.operands[i].type, want[i])) {
			return name + ": operand " + String(i) + " is not the type WGSL's takes";
		}
	}
	if (isBitsOnIntegers(e.intrinsic) && !isIntegral(want[0])) {
		return name + " takes an i32 or u32 scalar or vector, as WGSL's";
	}
	if (!sameShaderType(e.type, bitsResult(e))) {
		return name + " returns another type than WGSL's";
	}
	return "";
}

// Bitcast keeps its operand's shape and changes its scalar; ldexp scales an f32 shape by an i32
// one.
function mixedMathError(e: ShaderExpr): string {
	const name = e.intrinsic.toString();
	const o = e.operands;
	const first = o.length > 0 ? o[0].type : new ShaderType();
	if (e.intrinsic == Intrinsic.Bitcast) {
		if (o.length != 1 || !isNumericShape(first) || !isNumericShape(e.type) ||
			!sameShape(first, e.type) || first.scalar == e.type.scalar) {
			return name +
				" takes one i32, u32 or f32 scalar or vector and answers the same shape " +
				"of another scalar";
		}
		return "";
	}
	if (o.length != 2 || !isNumericShape(first) || first.scalar != ScalarKind.F32 ||
		!isNumericShape(o[1].type) || o[1].type.scalar != ScalarKind.I32 ||
		!sameShape(first, o[1].type) || !sameShaderType(e.type, first)) {
		return name + " takes an f32 scalar or vector and an i32 of its shape, as WGSL's";
	}
	return "";
}

// modf and frexp take an f32 scalar or vector and answer the predeclared result of its width.
function splitError(e: ShaderExpr): string {
	const name = e.intrinsic.toString();
	const o = e.operands;
	const want = e.intrinsic == Intrinsic.Modf ?
		ShaderTypeKind.ModfResult : ShaderTypeKind.FrexpResult;
	if (o.length != 1 || !isNumericShape(o[0].type) || o[0].type.scalar != ScalarKind.F32 ||
		e.type.kind != want || e.type.rows != o[0].type.rows) {
		return name + " takes an f32 scalar or vector and answers the predeclared result of its " +
			"width, as WGSL's";
	}
	return "";
}

function atomicError(e: ShaderExpr): string {
	return e.operands.length > 0 && e.operands[0].type.kind == ShaderTypeKind.Atomic ? "" :
		e.intrinsic.toString() + " works on an atomic, as WGSL's";
}

export function intrinsicFaults(m: ShaderModule, e: ShaderExpr): string[] {
	const op = e.intrinsic;
	if (isExplicitSample(op)) {
		return [explicitSampleError(e), sampleError(m, e), offsetError(e)];
	}
	if (isSampling(op)) { return [sampleError(m, e), offsetError(e)]; }
	if (isBitsOp(op)) { return [bitsError(e)]; }
	if (isAtomic(op)) { return [atomicError(e)]; }
	return match (op) {
		Intrinsic.ArrayLength => [arrayLengthError(m, e)],
		Intrinsic.WorkgroupUniformLoad => [uniformLoadError(e)],
		Intrinsic.TextureLoad => [multisampleError(e), storageTexelError(e), loadLevelError(e)],
		Intrinsic.TextureStore => [storageTexelError(e)],
		Intrinsic.TextureDimensions | Intrinsic.TextureNumSamples => [multisampleError(e)],
		Intrinsic.Bitcast | Intrinsic.Ldexp => [mixedMathError(e)],
		Intrinsic.Modf | Intrinsic.Frexp => [splitError(e)],
		_ => [],
	};
}
