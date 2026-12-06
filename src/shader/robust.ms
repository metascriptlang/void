// Tint's robustness transform (dawn da6952f30, src/tint/lang/core/ir/transform/robustness.cc,
// ClampAccessIndices), for the accesses a driver does not bound: an index into a storage
// buffer's runtime array becomes min(u32(index), arrayLength - 1), reads and writes alike, so
// a shader stays inside its binding on every backend, Metal's included.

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
	ShaderTypeKind,
	BinaryOp,
	scalarType,
} from "./ir";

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
	let one = u32Expr(ExprKind.Literal, []);
	one.value = 1.0;
	let last = u32Expr(ExprKind.Binary, [length, one]);
	last.binary = BinaryOp.Sub;
	return last;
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
	const array = e.operands.length == 2 ? e.operands[0] : new ShaderExpr();
	if (e.kind == ExprKind.Index && array.kind == ExprKind.Resource &&
		m.resources[array.index].kind == ResourceKind.StorageBuffer) {
		let min = u32Expr(ExprKind.Intrinsic, [asU32(c.operands[1]), lastIndex(c.operands[0])]);
		min.intrinsic = Intrinsic.Min;
		c.operands[1] = min;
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

// A module whose functions clamp their storage indices; everything else is shared with `m`,
// which is left as it was.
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
