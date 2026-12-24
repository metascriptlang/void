import {
	ExprKind,
	Intrinsic,
	ScalarKind,
	ShaderExpr,
	ShaderStage,
	ShaderType,
	ShaderTypeKind,
	TexelFormat,
	TextureShape,
	hasOffset,
	isArrayTexture,
	isDepthShape,
	offsetOf,
	scalarType,
	vectorType,
} from "../ir";
import { withoutSamplers } from "../irWalk";
import { Capability, Op } from "./instructions";
import { Spirv, declared, fail, intConstant, need, scalarTypeId } from "./spirv";
import { typeId } from "./types";
import { emit, typed } from "./code";
import { rowsOf, scalarConstant } from "./constants";
import { converted } from "./operators";

const IMAGE_BIAS = 1;
const IMAGE_LOD = 2;
const IMAGE_GRAD = 4;
const IMAGE_CONST_OFFSET = 8;
const IMAGE_SAMPLE = 64;

function handle(this p: Spirv, e: ShaderExpr): int32 {
	if (e.kind != ExprKind.Resource) {
		return p.fail("a texture or sampler that is no resource binding");
	}
	return p.typed(Op.Load, p.typeId(e.type), [p.resourceVars[e.index]]);
}

function sampledImage(this p: Spirv, texture: ShaderExpr, sampler: ShaderExpr): int32 {
	const image = p.handle(texture);
	const s = p.handle(sampler);
	const imageType = p.typeId(texture.type);
	const type = p.declared("si" + String(imageType), Op.TypeSampledImage, [imageType]);
	return p.typed(Op.SampledImage, type, [image, s]);
}

function coordinates(this p: Spirv, at: ShaderExpr, layered: boolean, layer: ShaderExpr): int32 {
	const c = p.value(at);
	if (!layered) { return c; }
	const s = at.type.scalar;
	const l = p.converted(layer.type, scalarType(s), p.value(layer));
	return p.typed(Op.CompositeConstruct, p.typeId(vectorType(s, rowsOf(at.type) + 1)), [c, l]);
}

function texel(this p: Spirv, t: ShaderType, wanted: ShaderType): int32 {
	return p.typeId(isDepthShape(t.shape) ? vectorType(ScalarKind.F32, 4) : wanted);
}

function depthTexel(this p: Spirv, t: ShaderType, e: ShaderExpr, fetched: int32): int32 {
	if (!isDepthShape(t.shape)) { return fetched; }
	return p.typed(Op.CompositeExtract, p.typeId(e.type), [fetched, 0]);
}

// The image operands of a sample: their mask, then one id per bit in the order of the bits, the
// constant offset's last. The offset of a sample is a constant composite, as the image operand
// needs.
function imageOperands(this p: Spirv, e: ShaderExpr, mask: int32, ids: int32[]): int32[] {
	if (!hasOffset(e)) { return mask == 0 ? [] : [mask].concat(ids); }
	return [mask | IMAGE_CONST_OFFSET].concat(ids).concat([p.value(offsetOf(e))]);
}

export function sample(this p: Spirv, e: ShaderExpr): int32 {
	const op = e.intrinsic;
	const o = e.operands;
	const t = o[0].type;
	const layered = isArrayTexture(t);
	const next = layered ? 4 : 3;
	const image = p.sampledImage(o[0], o[1]);
	const at = p.coordinates(o[2], layered, o[layered ? 3 : 2]);
	const type = p.texel(t, e.type);
	const explicit = (mask: int32, ids: int32[]) => p.typed(Op.ImageSampleExplicitLod, type,
		[image, at].concat(p.imageOperands(e, mask, ids)));
	const implicit = (mask: int32, ids: int32[]) => p.typed(Op.ImageSampleImplicitLod, type,
		[image, at].concat(p.imageOperands(e, mask, ids)));
	const fetched = match (op) {
		Intrinsic.TextureSample => p.stage == ShaderStage.Fragment ? implicit(0, []) :
			explicit(IMAGE_LOD, [p.scalarConstant(ScalarKind.F32, 0.0)]),
		Intrinsic.TextureSampleLevel => explicit(IMAGE_LOD,
			[p.converted(o[next].type, scalarType(ScalarKind.F32), p.value(o[next]))]),
		Intrinsic.TextureSampleBias => implicit(IMAGE_BIAS, [p.value(o[next])]),
		Intrinsic.TextureSampleGrad => explicit(IMAGE_GRAD,
			[p.value(o[next]), p.value(o[next + 1])]),
		_ => p.fail(op.toString() + " is no sample"),
	};
	return p.depthTexel(t, e, fetched);
}

export function compare(this p: Spirv, e: ShaderExpr): int32 {
	const o = e.operands;
	const level = e.intrinsic == Intrinsic.TextureSampleCompareLevel;
	const layered = o[0].type.shape == TextureShape.Depth2dArray;
	const image = p.sampledImage(o[0], o[1]);
	const located = p.coordinates(o[2], layered, o[3]);
	const reference = p.value(o[layered ? 4 : 3]);
	// Adreno's Vulkan compiler can read Dref from the coordinate instead of the operand (wgpu PR
	// 11319); keep it there too, as glslang (GlslangToSpv.cpp:8313-8322) and ANGLE's OutputSPIRV do.
	const rows = rowsOf(o[2].type) + (layered ? 1 : 0);
	const at = p.typed(Op.CompositeConstruct, p.typeId(vectorType(ScalarKind.F32, rows + 1)),
		[located, reference]);
	const type = p.scalarTypeId(ScalarKind.F32);
	if (!level && p.stage == ShaderStage.Fragment) {
		return p.typed(Op.ImageSampleDrefImplicitLod, type,
			[image, at, reference].concat(p.imageOperands(e, 0, [])));
	}
	return p.typed(Op.ImageSampleDrefExplicitLod, type, [image, at, reference].concat(
		p.imageOperands(e, IMAGE_LOD, [p.scalarConstant(ScalarKind.F32, 0.0)])));
}

export function texelLoad(this p: Spirv, e: ShaderExpr): int32 {
	const o = withoutSamplers(e.operands);
	const t = o[0].type;
	const layered = isArrayTexture(t);
	if (t.kind == ShaderTypeKind.StorageTexture) {
		if (t.format == TexelFormat.Bgra8unorm) {
			p.need(Capability.StorageImageReadWithoutFormat);
		}
		const image = p.handle(o[0]);
		const at = p.coordinates(o[1], layered, o[layered ? 2 : 1]);
		return p.typed(Op.ImageRead, p.typeId(e.type), [image, at]);
	}
	if (t.kind != ShaderTypeKind.Texture) {
		return p.fail("TextureLoad of a " + t.kind.toString());
	}
	if (o.length < (layered ? 4 : 3)) {
		return p.fail("TextureLoad of a sampled texture takes a level");
	}
	const image = p.handle(o[0]);
	const at = p.coordinates(o[1], layered, o[layered ? 2 : 1]);
	const extra = p.value(o[layered ? 3 : 2]);
	const operand = t.shape == TextureShape.Multisampled2d ? IMAGE_SAMPLE : IMAGE_LOD;
	const fetched = p.typed(Op.ImageFetch, p.texel(t, e.type), [image, at, operand, extra]);
	return p.depthTexel(t, e, fetched);
}

export function texelStore(this p: Spirv, e: ShaderExpr): int32 {
	const o = e.operands;
	const t = o[0].type;
	if (t.kind != ShaderTypeKind.StorageTexture) {
		return p.fail("TextureStore to a " + t.kind.toString());
	}
	const layered = isArrayTexture(t);
	if (t.format == TexelFormat.Bgra8unorm) { p.need(Capability.StorageImageWriteWithoutFormat); }
	const image = p.handle(o[0]);
	const at = p.coordinates(o[1], layered, o[layered ? 2 : 1]);
	const written = p.value(o[layered ? 3 : 2]);
	p.emit(Op.ImageWrite, [image, at, written]);
	return 0;
}

function unsignedAs(this p: Spirv, wanted: ShaderType, x: int32): int32 {
	return wanted.scalar == ScalarKind.U32 ? x : p.typed(Op.Bitcast, p.typeId(wanted), [x]);
}

export function dimensions(this p: Spirv, e: ShaderExpr): int32 {
	const o = withoutSamplers(e.operands);
	const t = o[0].type;
	const dims: int32 = t.shape == TextureShape.D3 ? 3 : t.shape == TextureShape.D1 ? 1 : 2;
	if (rowsOf(e.type) != dims || (dims > 1) != (e.type.kind == ShaderTypeKind.Vector)) {
		return p.fail("TextureDimensions into a " + e.type.kind.toString() + " of " +
			String(rowsOf(e.type)));
	}
	p.need(Capability.ImageQuery);
	const layered = isArrayTexture(t);
	const queried = dims == 1 ? scalarType(ScalarKind.U32) :
		vectorType(ScalarKind.U32, layered ? dims + 1 : dims);
	const image = p.handle(o[0]);
	const lod = t.kind == ShaderTypeKind.Texture && t.shape != TextureShape.Multisampled2d;
	const size = lod ?
		p.typed(Op.ImageQuerySizeLod, p.typeId(queried),
			[image, o.length > 1 ? p.value(o[1]) : p.intConstant(ScalarKind.I32, 0)]) :
		p.typed(Op.ImageQuerySize, p.typeId(queried), [image]);
	const unsigned = vectorType(ScalarKind.U32, dims);
	const kept = !layered ? size : p.typed(Op.VectorShuffle, p.typeId(unsigned),
		dims == 3 ? [size, size, 0, 1, 2] : [size, size, 0, 1]);
	return p.unsignedAs(e.type, kept);
}

export function queriedCount(this p: Spirv, e: ShaderExpr, query: Op): int32 {
	p.need(Capability.ImageQuery);
	const count = p.typed(query, p.typeId(scalarType(ScalarKind.U32)), [p.handle(e.operands[0])]);
	return p.unsignedAs(e.type, count);
}

export function layerCount(this p: Spirv, e: ShaderExpr): int32 {
	const t = e.operands[0].type;
	if (!isArrayTexture(t)) { return p.fail("TextureNumLayers of a " + t.shape.toString()); }
	p.need(Capability.ImageQuery);
	const image = p.handle(e.operands[0]);
	const queried = p.typeId(vectorType(ScalarKind.U32, 3));
	const size = t.kind == ShaderTypeKind.Texture ?
		p.typed(Op.ImageQuerySizeLod, queried, [image, p.intConstant(ScalarKind.I32, 0)]) :
		p.typed(Op.ImageQuerySize, queried, [image]);
	const count = p.typed(Op.CompositeExtract, p.typeId(scalarType(ScalarKind.U32)),
		[size, 2]);
	return p.unsignedAs(e.type, count);
}

export function arrayLength(this p: Spirv, e: ShaderExpr): int32 {
	const count = p.typed(Op.ArrayLength, p.typeId(scalarType(ScalarKind.U32)),
		[p.resourceVars[e.operands[0].index], 0]);
	return p.unsignedAs(e.type, count);
}
