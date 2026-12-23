import { Node, NodeKind, createNodeAt } from "std/meta";

export function textNode(value: string, at: Node): Node {
	return createNodeAt(NodeKind.StringLiteral, { value: value }, at.location);
}

export function trueNode(at: Node): Node {
	return createNodeAt(NodeKind.BooleanLiteral, { boolValue: true }, at.location);
}

export function integerNode(value: int32, at: Node): Node {
	const size = value < 0 ? -value : value;
	const literal: Node = createNodeAt(NodeKind.NumberLiteral, {
		value: size as number, isFloat: false, intVal: size as int64,
		outOfRangeText: "", isBitPattern: false,
	}, at.location);
	if (value >= 0) { return literal; }
	return createNodeAt(NodeKind.UnaryExpr, { unaryOp: "-", operand: literal }, at.location);
}

export function arrayNode(elements: Node[], at: Node): Node {
	return createNodeAt(NodeKind.ArrayLiteral, { elements: elements }, at.location);
}

export function callNode(callee: Node, args: Node[], at: Node): Node {
	return createNodeAt(NodeKind.CallExpr, { callee: callee, arguments: args }, at.location);
}

export class ObjectFields {
	keys: string[] = [];
	values: Node[] = [];
}

export function addField(o: ObjectFields, key: string, value: Node): void {
	o.keys.push(key);
	o.values.push(value);
}

export function objectNode(o: ObjectFields, at: Node): Node {
	return createNodeAt(
		NodeKind.ObjectLiteral,
		{ properties: o.values, keys: o.keys, keyLocations: [] },
		at.location,
	);
}
