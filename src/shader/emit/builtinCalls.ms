import { CallExprData, Node, bindSym, getImpl, getType } from "std/meta";
import {
	ExprKind,
	Intrinsic,
	ScalarKind,
	ShaderExpr,
	ShaderFunction,
	ShaderType,
	ShaderTypeKind,
	StmtKind,
	UnaryOp,
	exprOf,
	intrinsicOf,
	isDerivative,
	saturatingToInt,
	stmtOf,
} from "../ir";
import { isComputeOnly } from "../ir/intrinsic";
import { hook } from "../std";
import { withConstantOffset } from "./constantFold";
import { addFunction, use } from "./featureReads";
import { intrinsicNamed } from "./intrinsicNames";
import { Lowering, ReadKind } from "./lowering";
import { shaderField } from "./members";
import { fail } from "./refusal";
import { declKey } from "./scope";
import { vectorAt } from "./typeNodes";
import { isInteger, looseType, valueType } from "./valueTypes";

// A generic function's name is its instance's, so hook is known by where it is declared.
export function hookKey(): string {
	const hooked = bindSym("hook")!;
	return declKey(hooked.resolvedSym!.modulePath, getImpl(hooked)!);
}

@comptime function hookSite(this l: Lowering, n: Node, args: ShaderExpr[]): ShaderExpr {
	if (l.entry.segment) { fail(n, "hook: a segment is no base; an entry calls hook"); }
	const type = l.valueType(getType(n), n);
	if (type.kind != ShaderTypeKind.Struct) {
		fail(n, "hook takes a phase struct, an author struct passed by value");
	}
	const phase = l.module.structs[type.structIndex].name;
	if (l.hookedStructs.includes(type.structIndex)) {
		fail(n, "hook: the base already hooks phase struct '" + phase +
			"'; one hook site per phase struct");
	}
	l.hookedStructs.push(type.structIndex);
	let f = new ShaderFunction();
	f.name = phase;
	f.params = [shaderField("phase", type)];
	f.result = type;
	f.body = [stmtOf(StmtKind.Return, exprOf(ExprKind.Param, type, 0, []), [])];
	const index = l.addFunction(f);
	l.use(ReadKind.Function, index, n);
	return exprOf(ExprKind.Call, type, index, args);
}

function isFloatValue(e: ShaderExpr): boolean {
	return e.type.scalar == ScalarKind.F32 && e.kind != ExprKind.Literal;
}

function constructed(type: ShaderType, args: ShaderExpr[]): ShaderExpr {
	if (!isInteger(type)) { return exprOf(ExprKind.Construct, type, -1, args); }
	const whole = args.length == 1 && args[0].type.kind == type.kind &&
		args[0].type.rows == type.rows;
	if (whole && isFloatValue(args[0])) { return saturatingToInt(args[0], type.scalar); }
	return exprOf(ExprKind.Construct, type, -1,
		args.map((a) => isFloatValue(a) ? saturatingToInt(a, type.scalar) : a));
}

@comptime function refuseOutsideStage(
	this l: Lowering,
	n: Node,
	name: string,
	intrinsic: Intrinsic,
): void {
	const fragment = !l.entry.vertex && !l.entry.compute;
	if (isDerivative(intrinsic) && !fragment) {
		fail(n, name + " exists only in a fragment entry, as WGSL's does");
	}
	if (isComputeOnly(intrinsic) && !l.entry.compute) {
		fail(n, name + " exists only in a compute entry, as WGSL's does");
	}
	const byDerivative = intrinsic == Intrinsic.TextureSample ||
		intrinsic == Intrinsic.TextureSampleBias || intrinsic == Intrinsic.TextureSampleCompare;
	if (byDerivative && !fragment) {
		fail(n, name + " samples only in a fragment entry, as WGSL's does");
	}
	if (intrinsic == Intrinsic.WorkgroupUniformLoad && n != l.uniformLoadSite) {
		fail(n, name + " is the initializer of a const or let of its own, because the " +
			"barriers around it sit between two statements");
	}
}

export @comptime function builtinCall(
	this l: Lowering,
	n: Node,
	name: string,
	args: ShaderExpr[],
): ShaderExpr {
	const callee = (n as CallExprData).callee;
	if (declKey(callee.resolvedSym!.modulePath, getImpl(callee)!) == l.hookKey) {
		return l.hookSite(n, args);
	}
	const type = l.looseType(getType(n));
	const made = l.types.vectorNames.indexOf(name);
	if (made >= 0) { return constructed(vectorAt(l.types, made), args); }
	if (name == "not") {
		let negated = exprOf(ExprKind.Unary, type, -1, args);
		negated.unary = UnaryOp.Not;
		return negated;
	}
	const intrinsic = intrinsicNamed(name);
	if (intrinsic == null) { fail(n, "./std's '" + name + "' has no GLSL spelling"); }
	l.refuseOutsideStage(n, name, intrinsic);
	return l.withConstantOffset(n, name, intrinsicOf(intrinsic, type, args));
}
