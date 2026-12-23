import { Access, ScalarKind, ShaderTypeKind, indexCount } from "./shaderType";
import {
	Intrinsic,
	isAtomic,
	isBitsOp,
	isComputeOnly,
	isExplicitSample,
	isFragmentOnly,
	isMixedMath,
	isSampling,
} from "./intrinsic";
import { ExprKind, ShaderExpr, isShift, isUniformLoad, rootOf } from "./expression";
import { ShaderStmt, StmtKind } from "./statement";
import { ResourceKind, ShaderFunction } from "./module";
import {
	arrayLengthError,
	bitsError,
	explicitSampleError,
	loadLevelError,
	mixedMathError,
	multisampleError,
	offsetError,
	sampleError,
	splitError,
	storageTexelError,
	uniformLoadError,
} from "./intrinsicErrors";
import { Checker, conditionErrors, holdsAtomic, inRange, noted } from "./checker";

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
	const fault = literalError(e);
	if (fault != "") { c.errors.push(owner + ": " + fault); }
	for (const o of e.operands) { constantErrors(c, o, owner); }
}

function exprErrors(c: Checker, e: ShaderExpr, f: ShaderFunction, owner: string): void {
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
		_ => {},
	}
	if (e.kind == ExprKind.Intrinsic && isFragmentOnly(e.intrinsic)) {
		noted(c.fragmentOnly[c.current], e.intrinsic.toString());
	}
	if (e.kind == ExprKind.Intrinsic && isComputeOnly(e.intrinsic)) {
		noted(c.computeOnly[c.current], e.intrinsic.toString());
	}
	const fault = literalError(e);
	if (fault != "") { c.errors.push(owner + ": " + fault); }
	const literalIndex = e.kind == ExprKind.Index && e.operands.length == 2 &&
		e.operands[1].kind == ExprKind.Literal;
	const count = literalIndex ? indexCount(e.operands[0].type) : 0;
	if (count > 0 && (e.operands[1].value < 0.0 || e.operands[1].value >= (count as float64))) {
		c.errors.push(owner + ": index " + String(e.operands[1].value) + " is outside the " +
			String(count) + " elements it indexes");
	}
	if (e.kind == ExprKind.Construct && e.type.kind == ShaderTypeKind.Array &&
		e.operands.length != e.type.length) {
		c.errors.push(owner + ": an array of " + String(e.type.length) + " elements built from " +
			String(e.operands.length));
	}
	if (e.type.kind == ShaderTypeKind.RuntimeArray && e.kind != ExprKind.Resource) {
		c.errors.push(owner + ": a runtime array is read only through its storage buffer");
	}
	const shift = e.kind == ExprKind.Binary && isShift(e.binary);
	if (shift && (e.operands.length != 2 || e.operands[1].type.scalar != ScalarKind.U32)) {
		c.errors.push(owner + ": a shift amount is a u32, as WGSL's");
	}
	if (e.kind == ExprKind.Intrinsic && isExplicitSample(e.intrinsic)) {
		const error = explicitSampleError(e);
		if (error != "") { c.errors.push(owner + ": " + error); }
	}
	if (e.kind == ExprKind.Intrinsic && e.intrinsic == Intrinsic.ArrayLength) {
		const error = arrayLengthError(m, e);
		if (error != "") { c.errors.push(owner + ": " + error); }
	}
	if (isUniformLoad(e)) {
		c.uniformLoads += 1;
		const error = uniformLoadError(e);
		if (error != "") { c.errors.push(owner + ": " + error); }
	}
	if (e.kind == ExprKind.Intrinsic && (e.intrinsic == Intrinsic.TextureLoad ||
		e.intrinsic == Intrinsic.TextureDimensions || e.intrinsic == Intrinsic.TextureNumSamples)) {
		const error = multisampleError(e);
		if (error != "") { c.errors.push(owner + ": " + error); }
	}
	if (e.kind == ExprKind.Intrinsic && (e.intrinsic == Intrinsic.TextureLoad ||
		e.intrinsic == Intrinsic.TextureStore)) {
		const error = storageTexelError(e);
		if (error != "") { c.errors.push(owner + ": " + error); }
	}
	if (e.kind == ExprKind.Intrinsic && e.intrinsic == Intrinsic.TextureLoad) {
		const error = loadLevelError(e);
		if (error != "") { c.errors.push(owner + ": " + error); }
	}
	if (e.kind == ExprKind.Intrinsic && isSampling(e.intrinsic)) {
		const error = sampleError(m, e);
		if (error != "") { c.errors.push(owner + ": " + error); }
		const offset = offsetError(e);
		if (offset != "") { c.errors.push(owner + ": " + offset); }
	}
	if (e.kind == ExprKind.Intrinsic && isBitsOp(e.intrinsic)) {
		const error = bitsError(e);
		if (error != "") { c.errors.push(owner + ": " + error); }
	}
	if (e.kind == ExprKind.Intrinsic && isMixedMath(e.intrinsic)) {
		const error = mixedMathError(e);
		if (error != "") { c.errors.push(owner + ": " + error); }
	}
	if (e.kind == ExprKind.Intrinsic &&
		(e.intrinsic == Intrinsic.Modf || e.intrinsic == Intrinsic.Frexp)) {
		const error = splitError(e);
		if (error != "") { c.errors.push(owner + ": " + error); }
	}
	const atomic = e.kind == ExprKind.Intrinsic && isAtomic(e.intrinsic);
	if (atomic && (e.operands.length == 0 || e.operands[0].type.kind != ShaderTypeKind.Atomic)) {
		c.errors.push(owner + ": " + e.intrinsic.toString() + " works on an atomic, as WGSL's");
	}
	for (let i = 0; i < e.operands.length; i++) {
		const o = e.operands[i];
		const place = atomic && i == 0 || o.type.kind == ShaderTypeKind.Struct ||
			o.type.kind == ShaderTypeKind.Array || o.type.kind == ShaderTypeKind.RuntimeArray;
		if (!place && holdsAtomic(m, o.type)) {
			c.errors.push(owner + ": an atomic is read and written only through atomic " +
				"operations, as WGSL's");
		}
		if (o.type.kind == ShaderTypeKind.Void && o.kind != ExprKind.Literal) {
			c.errors.push(owner +
				": an operand has type void, and only a call statement has no value");
		}
		exprErrors(c, o, f, owner);
	}
}

export function stmtErrors(c: Checker, s: ShaderStmt, f: ShaderFunction, owner: string): void {
	const loadsBefore = c.uniformLoads;
	if (s.expr.type.kind == ShaderTypeKind.Void && s.expr.kind != ExprKind.Literal &&
		s.kind != StmtKind.Call) {
		c.errors.push(owner + ": a " + s.kind.toString() + " statement holds an expression of " +
			"type void, and only a call statement has no value");
	}
	exprErrors(c, s.expr, f, owner);
	exprErrors(c, s.target, f, owner);
	const loads = c.uniformLoads - loadsBefore;
	if (loads > 0 && !(loads == 1 && s.kind == StmtKind.Let && isUniformLoad(s.expr))) {
		c.errors.push(owner +
			": a WorkgroupUniformLoad is the initializer of a const or let of its " +
			"own, because the barriers around it sit between two statements");
	}
	if (s.kind == StmtKind.For) {
		for (const inner of s.init.concat(s.update)) {
			if (isUniformLoad(inner.expr)) {
				c.errors.push(owner + ": a WorkgroupUniformLoad is no part of a for header");
			}
		}
	}
	const root = rootOf(s.target);
	if (s.kind == StmtKind.Assign && root.kind == ExprKind.Resource &&
		root.index >= 0 && root.index < c.module.resources.length) {
		const r = c.module.resources[root.index];
		if (r.kind == ResourceKind.StorageBuffer && r.access != Access.ReadWrite) {
			c.errors.push(owner + ": a write to storage buffer '" + r.name +
				"', whose access is " + r.access.toString().toLowerCase() + ", not read_write");
		}
	}
	if (holdsAtomic(c.module, s.expr.type) || holdsAtomic(c.module, s.target.type)) {
		c.errors.push(owner + ": an atomic is read and written only through atomic operations, " +
			"as WGSL's");
	}
	if (s.kind == StmtKind.Let) {
		inRange(c, s.local, f.locals.length as int32, "local", owner);
	}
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
