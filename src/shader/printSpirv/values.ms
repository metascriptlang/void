import { SPEC_PREFIX, specIdOf } from "../specNames";
import {
	ShaderConstant,
	ExprKind,
	Intrinsic,
	ResourceKind,
	ScalarKind,
	ShaderExpr,
	ShaderType,
	ShaderTypeKind,
	isAtomic,
	sameShaderType,
	vectorType,
} from "../ir";
import { componentCompare, isComponentCompare, isMath } from "../spelling";
import { isSquareMatrix } from "../print/shaderPrinter";
import { Decoration, GlslStd, Op, inst } from "./instructions";
import { Spirv, decorate, fail, fresh, nullConstant, scalarTypeId } from "./spirv";
import { typeId } from "./types";
import { ext, typed } from "./code";
import { composite, literalId, rowsOf, splat } from "./constants";
import { extracted, isPlace, load } from "./places";
import { binary, conditional, converted, selected, twoSided, unary } from "./operators";
import { math, upperLeft } from "./math";
import { atomic, storageBarrier, textureBarrier, workgroupBarrier } from "./atomics";
import {
	arrayLength,
	compare,
	dimensions,
	layerCount,
	queriedCount,
	sample,
	texelLoad,
	texelStore,
} from "./textures";

function resourceValue(this p: Spirv, e: ShaderExpr): int32 {
	const r = p.module.resources[e.index];
	if (r.kind == ResourceKind.UniformBlock || r.kind == ResourceKind.StorageBuffer) {
		return p.fail("resource '" + r.name + "' read as a whole");
	}
	return p.typed(Op.Load, p.typeId(e.type), [p.resourceVars[e.index]]);
}

// A flag the pipeline fixes (openFeatures.ms specializedStage), 0.0 until it does.
function specConstant(this p: Spirv, c: ShaderConstant): int32 {
	const id = p.fresh();
	inst(p.globals, Op.SpecConstant, [p.scalarTypeId(ScalarKind.F32), id, 0]);
	p.decorate(id, Decoration.SpecId, [specIdOf(c.name)]);
	return id;
}

function moduleConstant(this p: Spirv, index: int32): int32 {
	if (p.constantValues[index] != 0) { return p.constantValues[index]; }
	const c = p.module.constants[index];
	if (c.name.startsWith(SPEC_PREFIX)) {
		const held = p.specConstant(c);
		p.constantValues[index] = held;
		return held;
	}
	const outer = p.constantOwner;
	p.constantOwner = c.name;
	const id = p.value(c.value);
	p.constantOwner = outer;
	p.constantValues[index] = id;
	return id;
}

function call(this p: Spirv, e: ShaderExpr): int32 {
	const args = e.operands.map((a) => p.value(a));
	const f = p.module.functions[e.index];
	return p.typed(Op.FunctionCall, p.typeId(f.result), [p.functionIds[e.index]].concat(args));
}

function vectorOf(this p: Spirv, t: ShaderType, o: ShaderExpr[], parts: int32[]): int32 {
	const from = o[0].type;
	if (o.length == 1 && from.kind == ShaderTypeKind.Scalar) { return p.splat(t, parts[0]); }
	if (o.length == 1 && from.kind == ShaderTypeKind.Vector && from.rows == t.rows) {
		return p.converted(from, t, parts[0]);
	}
	let components: int32 = 0;
	for (const a of o) { components += rowsOf(a.type); }
	if (components != t.rows) {
		return p.fail("a vector of " + String(t.rows) + " built from " + String(components) +
			" components");
	}
	return p.composite(t, parts);
}

function matrixOf(this p: Spirv, t: ShaderType, o: ShaderExpr[], parts: int32[]): int32 {
	if (o.length == t.columns && !o.some((a) => a.type.kind != ShaderTypeKind.Vector)) {
		return p.composite(t, parts);
	}
	if (o.length != t.columns * t.rows || o.some((a) => a.type.kind != ShaderTypeKind.Scalar)) {
		return p.fail("a matrix built from " + String(o.length) + " operands");
	}
	const column = vectorType(ScalarKind.F32, t.rows);
	let columns: int32[] = [];
	for (let c: int32 = 0; c < t.columns; c++) {
		columns.push(p.composite(column, parts.slice(c * t.rows, (c + 1) * t.rows)));
	}
	return p.composite(t, columns);
}

function construct(this p: Spirv, e: ShaderExpr): int32 {
	const t = e.type;
	const o = e.operands;
	if (o.length == 0) { return p.nullConstant(p.typeId(t)); }
	const parts = o.map((a) => p.value(a));
	if (o.length == 1 && sameShaderType(o[0].type, t)) { return parts[0]; }
	return match (t.kind) {
		ShaderTypeKind.Vector => p.vectorOf(t, o, parts),
		ShaderTypeKind.Matrix => p.matrixOf(t, o, parts),
		ShaderTypeKind.Struct | ShaderTypeKind.Array | ShaderTypeKind.ExchangeResult =>
			p.composite(t, parts),
		_ => p.fail("a Construct of a " + t.kind.toString()),
	};
}

function intrinsic(this p: Spirv, e: ShaderExpr): int32 {
	const op = e.intrinsic;
	const o = e.operands;
	return match (op) {
		Intrinsic.Any => p.typed(Op.Any, p.typeId(e.type), [p.value(o[0])]),
		Intrinsic.All => p.typed(Op.All, p.typeId(e.type), [p.value(o[0])]),
		Intrinsic.Select => p.selected(e),
		Intrinsic.UpperLeft3x3 => p.upperLeft(e),
		Intrinsic.Inverse => isSquareMatrix(e.type) ?
			p.ext(e.type, GlslStd.MatrixInverse, [p.value(o[0])]) :
			p.fail("inverse of a " + e.type.kind.toString() + " that is no square matrix"),
		Intrinsic.WorkgroupBarrier => p.workgroupBarrier(),
		Intrinsic.StorageBarrier => p.storageBarrier(),
		Intrinsic.TextureBarrier => p.textureBarrier(),
		Intrinsic.TextureSample | Intrinsic.TextureSampleLevel | Intrinsic.TextureSampleBias |
			Intrinsic.TextureSampleGrad => p.sample(e),
		Intrinsic.TextureSampleCompare | Intrinsic.TextureSampleCompareLevel => p.compare(e),
		Intrinsic.TextureLoad => p.texelLoad(e),
		Intrinsic.TextureStore => p.texelStore(e),
		Intrinsic.TextureDimensions => p.dimensions(e),
		Intrinsic.TextureNumSamples => p.queriedCount(e, Op.ImageQuerySamples),
		Intrinsic.TextureNumLevels => p.queriedCount(e, Op.ImageQueryLevels),
		Intrinsic.TextureNumLayers => p.layerCount(e),
		Intrinsic.ArrayLength => p.arrayLength(e),
		Intrinsic.WorkgroupUniformLoad => p.value(o[0]),
		_ => isMath(op) ? p.math(e) : isAtomic(op) ? p.atomic(e) :
			isComponentCompare(op) ? p.twoSided(e, componentCompare(op)) :
			p.fail(op.toString() + " is not printed yet"),
	};
}

export function valueOf(this p: Spirv, e: ShaderExpr): int32 {
	if (p.error != "") { return 0; }
	return match (e.kind) {
		ExprKind.Literal => p.literalId(e.type, e.value),
		ExprKind.Local | ExprKind.Param | ExprKind.Io | ExprKind.Workgroup | ExprKind.Private |
			ExprKind.BlockMember => p.load(e),
		ExprKind.Resource => p.resourceValue(e),
		ExprKind.Constant => p.moduleConstant(e.index),
		ExprKind.Unary => p.unary(e),
		ExprKind.Binary => p.binary(e),
		ExprKind.Conditional => p.conditional(e),
		ExprKind.Call => p.call(e),
		ExprKind.Intrinsic => p.intrinsic(e),
		ExprKind.Construct => p.construct(e),
		ExprKind.Convert => p.converted(e.operands[0].type, e.type, p.value(e.operands[0])),
		ExprKind.Field | ExprKind.Swizzle | ExprKind.Index =>
			p.isPlace(e) ? p.load(e) : p.extracted(e),
	};
}
