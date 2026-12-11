// Tint's robustness transform (dawn da6952f30, src/tint/lang/core/ir/transform/robustness.cc,
// ClampAccessIndices): every index into a vector, matrix or array becomes min(u32(index), last),
// reads and writes alike, unless its range already fits (integer_range_analysis.cc: literals and
// `% n`), so a shader stays inside what it indexes on every backend, Metal's included. Its
// ClampTextureCallArgs (robustness.cc:357-435) does the same for a texel load: layer, level and
// sample index first, then the coordinates against the size at the clamped level. A literal 0
// always fits and keeps its text.

import {
	ExprKind,
	Intrinsic,
	ResourceKind,
	ScalarKind,
	ShaderCase,
	ShaderExpr,
	ShaderFunction,
	ShaderModule,
	ShaderStmt,
	ShaderType,
	ShaderTypeKind,
	BinaryOp,
	TextureShape,
	indexCount,
	isArrayTexture,
	scalarType,
	vectorType,
} from "./ir";
import { hasCallOrEffect } from "./irWalk";

function u32Expr(kind: ExprKind, operands: ShaderExpr[]): ShaderExpr {
	let e = new ShaderExpr();
	e.kind = kind;
	e.type = scalarType(ScalarKind.U32);
	e.operands = operands;
	return e;
}

function asU32(index: ShaderExpr): ShaderExpr {
	if (index.type.kind == ShaderTypeKind.Scalar && index.type.scalar == ScalarKind.U32) { return index; }
	return u32Expr(ExprKind.Convert, [index]);
}

// The largest index the binding holds: its length less one (WebGPU binds at least one element).
function lastIndex(array: ShaderExpr): ShaderExpr {
	let length = u32Expr(ExprKind.Intrinsic, [array]);
	length.intrinsic = Intrinsic.ArrayLength;
	let last = u32Expr(ExprKind.Binary, [length, u32Literal(1)]);
	last.binary = BinaryOp.Sub;
	return last;
}

function u32Literal(value: int32): ShaderExpr {
	let e = u32Expr(ExprKind.Literal, []);
	e.value = value as float64;
	return e;
}

function minExpr(index: ShaderExpr, last: ShaderExpr): ShaderExpr {
	let min = u32Expr(ExprKind.Intrinsic, [asU32(index), last]);
	min.intrinsic = Intrinsic.Min;
	return min;
}

function knownMax(index: ShaderExpr): float64 {
	if (index.kind == ExprKind.Literal && index.value >= 0.0) { return index.value; }
	const remainder = index.kind == ExprKind.Binary && index.binary == BinaryOp.Mod &&
		index.type.kind == ShaderTypeKind.Scalar && index.type.scalar == ScalarKind.U32 &&
		index.operands[1].kind == ExprKind.Literal && index.operands[1].value >= 1.0;
	return remainder ? index.operands[1].value - 1.0 : -1.0;
}

function u32Like(t: ShaderType): ShaderType {
	return t.kind == ShaderTypeKind.Vector ? vectorType(ScalarKind.U32, t.rows) :
		scalarType(ScalarKind.U32);
}

function asU32Like(e: ShaderExpr): ShaderExpr {
	if (e.type.scalar == ScalarKind.U32) { return e; }
	return node(ExprKind.Convert, u32Like(e.type), [e]);
}

function node(kind: ExprKind, t: ShaderType, operands: ShaderExpr[]): ShaderExpr {
	let e = new ShaderExpr();
	e.kind = kind;
	e.type = t;
	e.operands = operands;
	return e;
}

function intrinsicOf(op: Intrinsic, t: ShaderType, operands: ShaderExpr[]): ShaderExpr {
	let e = node(ExprKind.Intrinsic, t, operands);
	e.intrinsic = op;
	return e;
}

function lastOf(count: ShaderExpr): ShaderExpr {
	let one = u32Literal(1);
	if (count.type.kind == ShaderTypeKind.Vector) {
		let ones: ShaderExpr[] = [];
		for (let i = 0; i < count.type.rows; i++) { ones.push(u32Literal(1)); }
		one = node(ExprKind.Construct, count.type, ones);
	}
	let last = node(ExprKind.Binary, count.type, [count, one]);
	last.binary = BinaryOp.Sub;
	return last;
}

function below(x: ShaderExpr, last: ShaderExpr): ShaderExpr {
	return intrinsicOf(Intrinsic.Min, last.type, [asU32Like(x), last]);
}

function countOf(op: Intrinsic, texture: ShaderExpr): ShaderExpr {
	return intrinsicOf(op, scalarType(ScalarKind.U32), [texture]);
}

function isZero(e: ShaderExpr): boolean {
	return e.kind == ExprKind.Literal && e.value == 0.0;
}

function copyOf(e: ShaderExpr): ShaderExpr {
	let c = node(e.kind, e.type, e.operands.map((o) => copyOf(o)));
	c.intrinsic = e.intrinsic;
	c.value = e.value;
	c.index = e.index;
	c.member = e.member;
	c.unary = e.unary;
	c.binary = e.binary;
	c.components = e.components;
	c.rgba = e.rgba;
	return c;
}

function clampTexel(c: ShaderExpr): void {
	let at: int32[] = [];
	for (let i = 0; i < c.operands.length; i++) {
		if (c.operands[i].type.kind != ShaderTypeKind.Sampler) { at.push(i); }
	}
	const texture = c.operands[at[0]];
	const t = texture.type;
	let sizeOperands = [texture];
	for (const o of c.operands) {
		if (o.type.kind == ShaderTypeKind.Sampler) { sizeOperands.push(o); }
	}
	let next = 2;
	if (isArrayTexture(t)) {
		const layer = c.operands[at[next]];
		if (!isZero(layer)) {
			c.operands[at[next]] = below(layer, lastOf(countOf(Intrinsic.TextureNumLayers, texture)));
		}
		next += 1;
	}
	if (t.kind == ShaderTypeKind.Texture && t.shape == TextureShape.Multisampled2d) {
		const sample = c.operands[at[next]];
		if (!isZero(sample)) {
			const samples = intrinsicOf(Intrinsic.TextureNumSamples,
				scalarType(ScalarKind.I32), [texture]);
			c.operands[at[next]] = below(sample, lastOf(asU32Like(samples)));
		}
	} else if (t.kind == ShaderTypeKind.Texture) {
		const level = c.operands[at[next]];
		if (hasCallOrEffect(level)) {
			throw new Error("internal: a texel load whose level calls a function passed irErrors");
		}
		if (!isZero(level)) {
			c.operands[at[next]] = t.shape == TextureShape.D1 ? below(level, u32Literal(0)) :
				below(level, lastOf(countOf(Intrinsic.TextureNumLevels, texture)));
		}
		sizeOperands.push(copyOf(c.operands[at[next]]));
	}
	const coordinate = c.operands[at[1]];
	const size = intrinsicOf(Intrinsic.TextureDimensions, u32Like(coordinate.type),
		sizeOperands);
	c.operands[at[1]] = below(coordinate, lastOf(size));
}

function clampDimensionsLevel(c: ShaderExpr): void {
	let at: int32[] = [];
	for (let i = 0; i < c.operands.length; i++) {
		if (c.operands[i].type.kind != ShaderTypeKind.Sampler) { at.push(i); }
	}
	if (at.length < 2) { return; }
	const texture = c.operands[at[0]];
	const level = c.operands[at[1]];
	if (texture.type.kind != ShaderTypeKind.Texture || isZero(level)) { return; }
	c.operands[at[1]] = texture.type.shape == TextureShape.D1 ? below(level, u32Literal(0)) :
		below(level, lastOf(countOf(Intrinsic.TextureNumLevels, texture)));
}

function clampedExpr(m: ShaderModule, e: ShaderExpr): ShaderExpr {
	let c = new ShaderExpr();
	c.kind = e.kind;
	c.type = e.type;
	c.value = e.value;
	c.index = e.index;
	c.member = e.member;
	c.unary = e.unary;
	c.binary = e.binary;
	c.intrinsic = e.intrinsic;
	c.components = e.components;
	c.rgba = e.rgba;
	c.operands = e.operands.map((o) => clampedExpr(m, o));
	if (e.kind == ExprKind.Intrinsic && e.intrinsic == Intrinsic.TextureLoad) {
		clampTexel(c);
		return c;
	}
	if (e.kind == ExprKind.Intrinsic && e.intrinsic == Intrinsic.TextureDimensions) {
		clampDimensionsLevel(c);
		return c;
	}
	if (e.kind != ExprKind.Index) { return c; }
	const base = c.operands[0];
	const count = indexCount(base.type);
	if (count > 0) {
		const max = knownMax(c.operands[1]);
		if (max < 0.0 || max > ((count - 1) as float64)) {
			c.operands[1] = minExpr(c.operands[1], u32Literal(count - 1));
		}
	} else if (base.kind == ExprKind.Resource &&
		m.resources[base.index].kind == ResourceKind.StorageBuffer) {
		c.operands[1] = minExpr(c.operands[1], lastIndex(base));
	}
	return c;
}

function clampedStmts(m: ShaderModule, stmts: ShaderStmt[]): ShaderStmt[] {
	return stmts.map((s) => {
		let c = new ShaderStmt();
		c.kind = s.kind;
		c.local = s.local;
		c.assign = s.assign;
		c.target = clampedExpr(m, s.target);
		c.expr = clampedExpr(m, s.expr);
		c.condition = s.condition;
		c.init = clampedStmts(m, s.init);
		c.update = clampedStmts(m, s.update);
		c.body = clampedStmts(m, s.body);
		c.otherwise = clampedStmts(m, s.otherwise);
		c.cases = s.cases.map((k) => {
			let arm = new ShaderCase();
			arm.labels = k.labels;
			arm.isDefault = k.isDefault;
			arm.body = clampedStmts(m, k.body);
			return arm;
		});
		return c;
	});
}

// A module whose functions clamp their indices; everything else is shared with `m`, which is
// left as it was.
export function robust(m: ShaderModule): ShaderModule {
	let out = new ShaderModule();
	out.features = m.features;
	out.structs = m.structs;
	out.constants = m.constants;
	out.resources = m.resources;
	out.ios = m.ios;
	out.entries = m.entries;
	out.declarations = m.declarations;
	out.workgroups = m.workgroups;
	out.privates = m.privates;
	out.functions = m.functions.map((f) => {
		let c = new ShaderFunction();
		c.name = f.name;
		c.params = f.params;
		c.locals = f.locals;
		c.result = f.result;
		c.condition = f.condition;
		c.body = clampedStmts(m, f.body);
		return c;
	});
	return out;
}
