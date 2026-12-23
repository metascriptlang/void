import {
	ArrayAccessData,
	ArrayLiteralData,
	BinaryExprData,
	BooleanLiteralData,
	CallExprData,
	ConditionalExprData,
	FunctionDeclData,
	IdentifierData,
	MemberExprData,
	Node,
	NodeKind,
	ObjectLiteralData,
	SymbolKind,
	TypeAssertionData,
	TypeKind,
	UnaryExprData,
	floatValue,
	getImpl,
	getType,
	intValue,
	symKind,
	typeKind,
} from "std/meta";
import {
	ExprKind,
	ScalarKind,
	ShaderExpr,
	ShaderTypeKind,
	UnaryOp,
	exprOf,
	literal,
	saturatingToInt,
	scalarType,
	zeroOf,
} from "../ir";
import { builtinCall } from "./builtinCalls";
import { use } from "./featureReads";
import { memberOf, swizzleOf } from "./fieldAccess";
import { interfaceRead } from "./interfaceReads";
import { Lowering, ReadKind, indexOfKey } from "./lowering";
import { armOf, checkedOperator, isIntegerScalar, operation } from "./operators";
import { fail } from "./refusal";
import { declKey, declaration, workgroupOf } from "./scope";
import { isInterface } from "./stageEntry";
import { inVocabulary, objectFields } from "./typeNodes";
import {
	glslType,
	isAuthorStruct,
	kindOf,
	looseType,
	matrixColumns,
	valueType,
} from "./valueTypes";

function number(n: Node): ShaderExpr {
	const kind = kindOf(n);
	if (kind == TypeKind.Float32 || kind == TypeKind.Float64) {
		return literal(scalarType(ScalarKind.F32), floatValue(n));
	}
	const scalar = kind == TypeKind.Uint32 ? ScalarKind.U32 : ScalarKind.I32;
	return literal(scalarType(scalar), intValue(n) as float64);
}

export @comptime function identifier(this l: Lowering, n: Node): ShaderExpr {
	const name = (n as IdentifierData).name;
	const kind = symKind(n);
	const scope = l.scope;
	const param = kind == SymbolKind.Parameter ? scope.paramNames.indexOf(name) : -1;
	if (param >= 0) {
		return exprOf(ExprKind.Param, scope.current.params[param].type, param as int32, []);
	}
	if (kind == SymbolKind.Variable && n.resolvedSym != null) {
		const key = declKey(n.resolvedSym.modulePath, declaration(n));
		const own = indexOfKey(scope.localIndices, key);
		if (own >= 0) { return exprOf(ExprKind.Local, scope.current.locals[own].type, own, []); }
		const c = indexOfKey(l.constants, key);
		if (c >= 0) { return exprOf(ExprKind.Constant, l.module.constants[c].type, c, []); }
		const w = l.workgroupOf(n);
		if (w >= 0) { return exprOf(ExprKind.Workgroup, l.module.workgroups[w].type, w, []); }
	}
	fail(n, "'" + name + "' has no GLSL form yet");
}

@comptime function binary(this l: Lowering, n: Node): ShaderExpr {
	const operator = l.checkedOperator(n);
	const both = n as BinaryExprData;
	const left = l.lower(both.left);
	const right = l.lower(both.right);
	return l.operation(n, operator, left, right);
}

@comptime function unary(this l: Lowering, n: Node): ShaderExpr {
	const written = n as UnaryExprData;
	const op = written.unaryOp;
	const kind = kindOf(written.operand);
	const spelled = op == "!" && kind == TypeKind.Boolean ||
		op == "~" && isIntegerScalar(written.operand) || op == "-" && kind != TypeKind.Uint32;
	if (!spelled) { fail(n, "unary '" + op + "' has no GLSL form yet"); }
	let e = exprOf(ExprKind.Unary, l.looseType(getType(n)), -1, [l.lower(written.operand)]);
	e.unary = op == "-" ? UnaryOp.Negate : UnaryOp.Not;
	return e;
}

@comptime function conditional(this l: Lowering, n: Node): ShaderExpr {
	const written = n as ConditionalExprData;
	if (kindOf(written.ternaryCondition) != TypeKind.Boolean) {
		fail(n, "a shader condition is a boolean");
	}
	const test = l.lower(written.ternaryCondition);
	const type = l.looseType(getType(n));
	const yes = armOf(l.lower(written.ternaryConsequent), type);
	const no = armOf(l.lower(written.ternaryAlternate), type);
	return exprOf(ExprKind.Conditional, type, -1, [test, yes, no]);
}

@comptime function element(this l: Lowering, n: Node): ShaderExpr {
	const access = n as ArrayAccessData;
	const array = l.lower(l.indexed(access.array));
	const index = l.lower(access.index);
	return exprOf(ExprKind.Index, l.looseType(getType(n)), -1, [array, index]);
}

export function indexed(this l: Lowering, array: Node): Node {
	return l.matrixColumns(array) ? (array as MemberExprData).object : array;
}

@comptime function arrayLiteral(this l: Lowering, n: Node): ShaderExpr {
	let elements: ShaderExpr[] = [];
	for (const e of (n as ArrayLiteralData).elements) { elements.push(l.lower(e)); }
	const made = l.valueType(getType(n), n);
	if (made.kind == ShaderTypeKind.Array && elements.length < made.length) {
		const left = made.element[0];
		if (left.kind != ShaderTypeKind.Scalar && left.kind != ShaderTypeKind.Vector) {
			fail(n, "write all " + String(made.length) + " elements: only a number or a " +
				"vector left out of a literal is zero on the GPU");
		}
		while (elements.length < made.length) { elements.push(zeroOf(left)); }
	}
	return exprOf(ExprKind.Construct, made, -1, elements);
}

@comptime function conversion(this l: Lowering, n: Node): ShaderExpr {
	const value = (n as TypeAssertionData).asExpr;
	const from = kindOf(value);
	const to = kindOf(n);
	const exact = (from == TypeKind.Float32 || from == TypeKind.Int32) &&
		(to == TypeKind.Float32 || to == TypeKind.Int32) ||
		from == TypeKind.Uint32 && to == TypeKind.Float32;
	if (exact) {
		const type = l.glslType(getType(n), n);
		const operand = l.lower(value);
		return from == TypeKind.Float32 && operand.kind != ExprKind.Literal ?
			saturatingToInt(operand, type.scalar) :
			exprOf(ExprKind.Convert, type, -1, [operand]);
	}
	if (to == TypeKind.Uint32 && value.kind == NodeKind.NumberLiteral &&
		from != TypeKind.Float32 && from != TypeKind.Float64 && intValue(value) >= 0) {
		return exprOf(ExprKind.Convert, scalarType(ScalarKind.U32), -1,
			[literal(scalarType(ScalarKind.I32), intValue(value) as float64)]);
	}
	fail(n, "'as' converts float32 and int32 both ways, uint32 to float32 and a " +
		"non-negative literal to uint32 in a shader; int32 and uint32 convert by " +
		"their bits through vec2i/vec2u");
}

@comptime function construction(this l: Lowering, n: Node): ShaderExpr {
	const written = n as ObjectLiteralData;
	const t = getType(n);
	const type = l.valueType(t, n);
	const fields = objectFields(t)!;
	let args: ShaderExpr[] = [];
	for (let f = 0; f < fields.typExprFieldNames.length; f++) {
		const name = fields.typExprFieldNames[f];
		const k = written.keys.indexOf(name);
		if (k < 0) {
			fail(n, "the literal leaves out field '" + name +
				"', and GLSL constructs a struct from every field");
		}
		const kind = typeKind(fields.typExprFieldTypes[f]);
		if (!l.isAuthorStruct(t) && kind != TypeKind.Float32 && kind != TypeKind.Int32 &&
			kind != TypeKind.Uint32 && kind != TypeKind.Boolean) {
			fail(n, "a ./std matrix is built with its constructor, as mat4x4f(...)");
		}
		args.push(l.lower(written.properties[k]));
	}
	return exprOf(ExprKind.Construct, type, -1, args);
}

@comptime function helperCall(this l: Lowering, n: Node, callee: Node, impl: Node): ShaderExpr {
	const key = declKey(callee.resolvedSym!.modulePath, impl);
	const f = callee.kind == NodeKind.Identifier ? indexOfKey(l.functions, key) : -1;
	if (f < 0) { fail(n, "method calls have no GLSL form yet"); }
	l.use(ReadKind.Function, f, n);
	let args: ShaderExpr[] = [];
	for (const a of (n as CallExprData).arguments) {
		if (!l.entry.isInterface(getType(a))) { args.push(l.lower(a)); }
	}
	return exprOf(ExprKind.Call, l.module.functions[f].result, f, args);
}

@comptime function call(this l: Lowering, n: Node): ShaderExpr {
	const written = n as CallExprData;
	const callee = written.callee;
	const impl = getImpl(callee);
	if (callee.resolvedSym == null || impl == null || impl.kind != NodeKind.FunctionDecl) {
		fail(n, "a shader calls only functions");
	}
	if (!l.types.inVocabulary(callee.resolvedSym.modulePath)) {
		return l.helperCall(n, callee, impl);
	}
	const name = (impl as FunctionDeclData).fnName;
	if (callee.kind == NodeKind.MemberExpr) {
		if (!name.startsWith("get_")) { fail(n, "method calls have no GLSL form yet"); }
		return swizzleOf(l.lower((callee as MemberExprData).object), name.replace("get_", ""), n,
			l.looseType(getType(n)));
	}
	let args: ShaderExpr[] = [];
	for (const a of written.arguments) { args.push(l.lower(a)); }
	return l.builtinCall(n, name, args);
}

export @comptime function lower(this l: Lowering, n: Node): ShaderExpr {
	match (n.kind) {
		NodeKind.NumberLiteral => { return number(n); },
		NodeKind.BooleanLiteral => {
			const value = (n as BooleanLiteralData).boolValue ? 1.0 : 0.0;
			return literal(scalarType(ScalarKind.Bool), value);
		},
		NodeKind.Identifier => { return l.identifier(n); },
		NodeKind.BinaryExpr => { return l.binary(n); },
		NodeKind.UnaryExpr => { return l.unary(n); },
		NodeKind.ConditionalExpr => { return l.conditional(n); },
		NodeKind.ArrayAccess => { return l.element(n); },
		NodeKind.ArrayLiteral => { return l.arrayLiteral(n); },
		NodeKind.TypeAssertion => { return l.conversion(n); },
		NodeKind.MemberExpr => {
			return l.interfaceRead(n) ?? l.memberOf(l.lower((n as MemberExprData).object), n);
		},
		NodeKind.ObjectLiteral => { return l.construction(n); },
		NodeKind.CallExpr => { return l.call(n); },
		_ => {},
	}
	fail(n, "this expression has no GLSL form yet (node kind " + String(n.kind) + ")");
}
