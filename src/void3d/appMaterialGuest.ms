// A Raiser guest's appMaterial: the family as values it can send. Its host links them with
// appMaterialLink.ms, as Heaps' macro serialises a shader that hxsl.SharedShader reads back.

import { DeclKind, Node, NodeKind, bindSym, createNodeAt } from "std/meta";
import { glslSegmentIr } from "../shader/emit";

export struct AppMaterialFamily {
	name: string;
	rows: string[];
	segments: string[];
}

export function guestFamily(name: string, rows: string[], segments: string[]): AppMaterialFamily {
	return { name: name, rows: rows, segments: segments };
}

export macro appMaterial(name: Node, rows: Node, effects: Node): Node {
	if (name.kind != NodeKind.Identifier) {
		error("appMaterial: the first argument names the family it declares", name);
	}
	if (rows.kind != NodeKind.ArrayLiteral || rows.elements.length == 0) {
		error("appMaterial: the second argument lists the program rows it draws in", rows);
	}
	if (effects.kind != NodeKind.ArrayLiteral) {
		error("appMaterial: the third argument is an array of segments", effects);
	}
	const segment = bindSym("glslSegmentIr");
	const family = bindSym("guestFamily");
	if (segment == null || family == null) {
		error("appMaterial: a function it expands to is not in scope", name);
	}
	const texts: Node[] = [];
	for (const e of effects.elements) {
		const text: Node = createNodeAt(NodeKind.CallExpr,
			{ callee: segment, arguments: [e] }, e.location);
		texts.push(text);
	}
	const label: Node = createNodeAt(NodeKind.StringLiteral, { value: name.name }, name.location);
	const segments: Node = createNodeAt(NodeKind.ArrayLiteral,
		{ elements: texts }, effects.location);
	const value: Node = createNodeAt(NodeKind.CallExpr, {
		callee: family,
		arguments: [label, rows, segments],
	}, name.location);
	const declaration: Node = createNodeAt(NodeKind.VariableDecl, {
		declName: name.name,
		declType: "",
		initializer: value,
		declKind: DeclKind.Const,
		nameLocation: name.location,
	}, name.location);
	return createNodeAt(NodeKind.SpliceMany, { spliceNodes: [declaration] }, name.location);
}
