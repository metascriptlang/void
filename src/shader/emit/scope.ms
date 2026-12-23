import {
	DeclKind,
	IdentifierData,
	Node,
	NodeKind,
	SymbolKind,
	VariableDeclData,
	getImpl,
	symKind,
} from "std/meta";
import { ShaderExpr, ShaderType } from "../ir";
import { checkName } from "./claims";
import { Lowering, indexOfKey } from "./lowering";
import { shaderField } from "./members";
import { fail } from "./refusal";

// The macro VM's nodes carry their position flat, and their `location` is nil.
interface FlatPosition {
	line: int32;
	column: int32;
}

export function declKey(module: string, decl: Node): string {
	const at = decl as FlatPosition;
	return module + ":" + String(at.line) + ":" + String(at.column);
}

export @comptime function declaration(n: Node): Node {
	const decl = getImpl(n);
	if (decl == null) { fail(n, "'" + (n as IdentifierData).name + "' has no declaration"); }
	return decl;
}

export @comptime function workgroupOf(this l: Lowering, n: Node): int32 {
	if (n.kind != NodeKind.Identifier || symKind(n) != SymbolKind.Variable ||
		n.resolvedSym == null) {
		return -1;
	}
	return indexOfKey(l.workgroups, declKey(n.resolvedSym.modulePath, declaration(n)));
}

export @comptime function local(
	this l: Lowering,
	n: Node,
	type: ShaderType,
	value: ShaderExpr,
): int32 {
	const written = n as VariableDeclData;
	// A local of a macro's quote is renamed `name$q1`, which no shader language spells.
	const name = written.declName.split("$").join("_");
	checkName(name, n);
	const index = l.scope.current.locals.length as int32;
	l.scope.current.locals.push(shaderField(name, type));
	l.scope.localIndices.push({ key: declKey(l.scope.module, n), index: index });
	if (written.declKind == DeclKind.Const) {
		l.scope.constLocals.push({ index: index, value: value });
	}
	return index;
}
