import {
	IdentifierData,
	MacroInvocationData,
	Node,
	NodeKind,
	TypeObjectData,
	intValue,
} from "std/meta";
import { fail } from "./refusal";

export function decorator(decorators: Node[], name: string): Node | null {
	for (const d of decorators) {
		if ((d as MacroInvocationData).macroName == name) { return d; }
	}
	return null;
}

@comptime function argument(d: Node): Node {
	const written = d as MacroInvocationData;
	if (written.macroArgs.length != 1) { fail(d, "@" + written.macroName + " takes one argument"); }
	return written.macroArgs[0];
}

export @comptime function argumentName(d: Node): string {
	const a = argument(d);
	if (a.kind != NodeKind.Identifier) {
		fail(d, "@" + (d as MacroInvocationData).macroName + " takes a name");
	}
	return (a as IdentifierData).name;
}

export @comptime function argumentNumber(d: Node): int32 {
	const a = argument(d);
	if (a.kind != NodeKind.NumberLiteral) {
		fail(d, "@" + (d as MacroInvocationData).macroName + " takes a number");
	}
	return intValue(a) as int32;
}

function everyDecorated(fields: TypeObjectData, name: string): boolean {
	for (const decorators of fields.typExprFieldDecorators) {
		if (decorator(decorators, name) == null) { return false; }
	}
	return true;
}

export function hasDecorator(fields: TypeObjectData, name: string): boolean {
	for (const decorators of fields.typExprFieldDecorators) {
		if (decorator(decorators, name) != null) { return true; }
	}
	return false;
}

export @comptime function hasPosition(fields: TypeObjectData): boolean {
	for (const decorators of fields.typExprFieldDecorators) {
		const builtin = decorator(decorators, "builtin");
		if (builtin != null && argumentName(builtin) == "position") { return true; }
	}
	return false;
}

export function isProgramKey(fields: TypeObjectData): boolean {
	return fields.typExprFieldNames.length > 0 && everyDecorated(fields, "feature");
}

export function isStageInput(fields: TypeObjectData): boolean {
	return !hasDecorator(fields, "binding") && !isProgramKey(fields);
}
