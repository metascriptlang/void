import { MemberExprData, Node, getType } from "std/meta";
import {
	ExprKind,
	ScalarKind,
	ShaderExpr,
	ShaderType,
	ShaderTypeKind,
	exprOf,
	predeclaredMemberType,
	scalarType,
	structType,
} from "../ir";
import { Lowering } from "./lowering";
import { fail } from "./refusal";
import { isAuthorStruct, predeclaredType } from "./typeNodes";
import { looseType, structIndex } from "./valueTypes";

export @comptime function swizzleOf(
	object: ShaderExpr,
	letters: string,
	at: Node,
	type: ShaderType,
): ShaderExpr {
	const colour = "rgba".indexOf(letters.slice(0, 1)) >= 0;
	const set = colour ? "rgba" : "xyzw";
	let e = exprOf(ExprKind.Swizzle, type, -1, [object]);
	e.rgba = colour;
	for (let i = 0; i < letters.length; i++) {
		const c = set.indexOf(letters.slice(i, i + 1));
		if (c < 0) { fail(at, "'" + letters + "' has no GLSL form yet"); }
		e.components.push(c as int32);
	}
	return e;
}

@comptime function predeclaredMember(
	object: ShaderExpr,
	n: Node,
	type: ShaderType,
	name: string,
): ShaderExpr {
	if (type.kind == ShaderTypeKind.Atomic) {
		fail(n, "an atomic is read through atomicLoad and written through atomicStore, " +
			"as WGSL's");
	}
	if (type.kind == ShaderTypeKind.ExchangeResult) {
		const old = name == "oldValue";
		return exprOf(ExprKind.Field, old ? scalarType(type.scalar) :
			scalarType(ScalarKind.Bool), old ? 0 : 1, [object]);
	}
	const member = name == "fract" ? 0 : 1;
	return exprOf(ExprKind.Field, predeclaredMemberType(type, member), member, [object]);
}

export @comptime function memberOf(this l: Lowering, object: ShaderExpr, n: Node): ShaderExpr {
	const read = n as MemberExprData;
	const t = getType(read.object);
	const predeclared = t == null ? null : l.types.predeclaredType(t);
	if (predeclared != null) { return predeclaredMember(object, n, predeclared, read.property); }
	if (t == null || !l.types.isAuthorStruct(t)) {
		return swizzleOf(object, read.property, n, l.looseType(getType(n)));
	}
	const s = l.structIndex(t, n);
	object.type = structType(s);
	const members = l.module.structs[s].members;
	const at = members.findIndex((m) => m.name == read.property);
	return exprOf(ExprKind.Field, members[at].type, at as int32, [object]);
}
