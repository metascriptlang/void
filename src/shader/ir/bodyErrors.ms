import { Access, ScalarKind, ShaderTypeKind, indexCount } from "./shaderType";
import { isAtomic, isComputeOnly, isFragmentOnly } from "./intrinsic";
import { ExprKind, ShaderExpr, isShift, isUniformLoad, rootOf } from "./expression";
import { ShaderStmt, StmtKind } from "./statement";
import { ResourceKind, ShaderFunction, ShaderModule } from "./module";
import { intrinsicFaults } from "./intrinsicErrors";
import { Checker, conditionErrors, holdsAtomic, inRange, noted, report } from "./checker";

const ATOMIC_ACCESS = "an atomic is read and written only through atomic operations, as WGSL's";

function literalFault(s: ScalarKind, v: float64): string {
	if (v - v != 0.0) { return "a literal that is not finite"; }
	if (s != ScalarKind.F32 && s != ScalarKind.Bool && v != Math.floor(v)) {
		return "an integer literal with a fraction";
	}
	return "";
}

function literalError(e: ShaderExpr): string {
	const t = e.type;
	const spelled = t.kind == ShaderTypeKind.Scalar || t.kind == ShaderTypeKind.Vector;
	if (e.kind != ExprKind.Literal || !spelled) { return ""; }
	return literalFault(t.scalar, e.value);
}

export function constantErrors(c: Checker, e: ShaderExpr, owner: string): void {
	report(c, owner, literalError(e));
	for (const o of e.operands) { constantErrors(c, o, owner); }
}

function referenceErrors(c: Checker, e: ShaderExpr, f: ShaderFunction, owner: string): void {
	const m = c.module;
	match (e.kind) {
		ExprKind.Local => inRange(c, e.index, f.locals.length as int32, "local", owner),
		ExprKind.Param => inRange(c, e.index, f.params.length as int32, "parameter", owner),
		ExprKind.Constant => inRange(c, e.index, m.constants.length as int32, "constant", owner),
		ExprKind.Io => inRange(c, e.index, m.ios.length as int32, "io", owner),
		ExprKind.Resource | ExprKind.BlockMember =>
			inRange(c, e.index, m.resources.length as int32, "resource", owner),
		ExprKind.Call => {
			inRange(c, e.index, m.functions.length as int32, "function", owner);
			if (e.index >= 0 && e.index < m.functions.length) {
				c.callees[c.current].push(e.index);
			}
		},
		ExprKind.Workgroup =>
			inRange(c, e.index, m.workgroups.length as int32, "workgroup variable", owner),
		ExprKind.Private =>
			inRange(c, e.index, m.privates.length as int32, "private variable", owner),
		ExprKind.Literal | ExprKind.Unary | ExprKind.Binary | ExprKind.Conditional |
			ExprKind.Intrinsic | ExprKind.Construct | ExprKind.Convert | ExprKind.Field |
			ExprKind.Swizzle | ExprKind.Index => {},
	}
}

function indexError(e: ShaderExpr): string {
	const literalIndex = e.kind == ExprKind.Index && e.operands.length == 2 &&
		e.operands[1].kind == ExprKind.Literal;
	const count = literalIndex ? indexCount(e.operands[0].type) : 0;
	if (count > 0 && (e.operands[1].value < 0.0 || e.operands[1].value >= (count as float64))) {
		return "index " + String(e.operands[1].value) + " is outside the " + String(count) +
			" elements it indexes";
	}
	return "";
}

function arrayError(e: ShaderExpr): string {
	if (e.kind == ExprKind.Construct && e.type.kind == ShaderTypeKind.Array &&
		e.operands.length != e.type.length) {
		return "an array of " + String(e.type.length) + " elements built from " +
			String(e.operands.length);
	}
	return e.type.kind == ShaderTypeKind.RuntimeArray && e.kind != ExprKind.Resource ?
		"a runtime array is read only through its storage buffer" : "";
}

function shiftError(e: ShaderExpr): string {
	const shift = e.kind == ExprKind.Binary && isShift(e.binary);
	return shift && (e.operands.length != 2 || e.operands[1].type.scalar != ScalarKind.U32) ?
		"a shift amount is a u32, as WGSL's" : "";
}

function intrinsicErrors(c: Checker, e: ShaderExpr, owner: string): void {
	if (isFragmentOnly(e.intrinsic)) {
		noted(c.fragmentOnly[c.current], e.intrinsic.toString());
	}
	if (isComputeOnly(e.intrinsic)) { noted(c.computeOnly[c.current], e.intrinsic.toString()); }
	for (const fault of intrinsicFaults(c.module, e)) { report(c, owner, fault); }
}

function operandErrors(c: Checker, e: ShaderExpr, i: int32, owner: string): void {
	const o = e.operands[i];
	const place = i == 0 && e.kind == ExprKind.Intrinsic && isAtomic(e.intrinsic) ||
		o.type.kind == ShaderTypeKind.Struct || o.type.kind == ShaderTypeKind.Array ||
		o.type.kind == ShaderTypeKind.RuntimeArray;
	if (!place && holdsAtomic(c.module, o.type)) { report(c, owner, ATOMIC_ACCESS); }
	if (o.type.kind == ShaderTypeKind.Void && o.kind != ExprKind.Literal) {
		report(c, owner, "an operand has type void, and only a call statement has no value");
	}
}

function exprErrors(c: Checker, e: ShaderExpr, f: ShaderFunction, owner: string): void {
	referenceErrors(c, e, f, owner);
	report(c, owner, literalError(e));
	report(c, owner, indexError(e));
	report(c, owner, arrayError(e));
	report(c, owner, shiftError(e));
	if (e.kind == ExprKind.Intrinsic) { intrinsicErrors(c, e, owner); }
	if (isUniformLoad(e)) { c.uniformLoads += 1; }
	for (let i = 0; i < e.operands.length; i++) {
		operandErrors(c, e, i, owner);
		exprErrors(c, e.operands[i], f, owner);
	}
}

function uniformLoadErrors(c: Checker, s: ShaderStmt, loads: int32, owner: string): void {
	if (loads > 0 && !(loads == 1 && s.kind == StmtKind.Let && isUniformLoad(s.expr))) {
		report(c, owner, "a WorkgroupUniformLoad is the initializer of a const or let of its " +
			"own, because the barriers around it sit between two statements");
	}
	if (s.kind != StmtKind.For) { return; }
	for (const inner of s.init.concat(s.update)) {
		if (isUniformLoad(inner.expr)) {
			report(c, owner, "a WorkgroupUniformLoad is no part of a for header");
		}
	}
}

function storageWriteError(m: ShaderModule, s: ShaderStmt): string {
	const root = rootOf(s.target);
	if (s.kind != StmtKind.Assign || root.kind != ExprKind.Resource || root.index < 0 ||
		root.index >= m.resources.length) {
		return "";
	}
	const r = m.resources[root.index];
	return r.kind == ResourceKind.StorageBuffer && r.access != Access.ReadWrite ?
		"a write to storage buffer '" + r.name + "', whose access is " +
		r.access.toString().toLowerCase() + ", not read_write" : "";
}

export function stmtErrors(c: Checker, s: ShaderStmt, f: ShaderFunction, owner: string): void {
	const loadsBefore = c.uniformLoads;
	if (s.expr.type.kind == ShaderTypeKind.Void && s.expr.kind != ExprKind.Literal &&
		s.kind != StmtKind.Call) {
		report(c, owner, "a " + s.kind.toString() + " statement holds an expression of type " +
			"void, and only a call statement has no value");
	}
	exprErrors(c, s.expr, f, owner);
	exprErrors(c, s.target, f, owner);
	uniformLoadErrors(c, s, c.uniformLoads - loadsBefore, owner);
	report(c, owner, storageWriteError(c.module, s));
	if (holdsAtomic(c.module, s.expr.type) || holdsAtomic(c.module, s.target.type)) {
		report(c, owner, ATOMIC_ACCESS);
	}
	if (s.kind == StmtKind.Let) { inRange(c, s.local, f.locals.length as int32, "local", owner); }
	if (s.kind == StmtKind.FeatureIf) { conditionErrors(c, s.condition, owner); }
	if (s.kind == StmtKind.Discard) { noted(c.fragmentOnly[c.current], "Discard"); }
	for (const list of [s.init, s.update, s.body, s.otherwise]) {
		for (const inner of list) { stmtErrors(c, inner, f, owner); }
	}
	for (const k of s.cases) {
		for (const label of k.labels) { exprErrors(c, label, f, owner); }
		for (const inner of k.body) { stmtErrors(c, inner, f, owner); }
	}
}
