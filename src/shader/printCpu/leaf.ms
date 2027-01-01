import { DeclKind, Node, NodeKind, createNodeAt } from "std/meta";
import { ScalarKind, ShaderModule, ShaderType, ShaderTypeKind } from "../ir";
import { callNode, integerNode } from "../nodes";

// One scalar of a shader value: a variable, a literal, or an expression not stored yet.
export class Leaf {
	scalar: ScalarKind = ScalarKind.F32;
	name: string = "";
	value: float64 = 0.0;
	node: Node | null = null;
	fixed: boolean = true;
	varying: int32 = -1;
}

export function literalLeaf(scalar: ScalarKind, value: float64): Leaf {
	const leaf = new Leaf();
	leaf.scalar = scalar;
	leaf.value = value;
	return leaf;
}

export function isLiteral(leaf: Leaf): boolean {
	return leaf.node == null && leaf.name == "";
}

export function namedLeaf(scalar: ScalarKind, name: string, fixed: boolean): Leaf {
	const leaf = literalLeaf(scalar, 0.0);
	leaf.name = name;
	leaf.fixed = fixed;
	return leaf;
}

export function computedLeaf(scalar: ScalarKind, node: Node): Leaf {
	const leaf = literalLeaf(scalar, 0.0);
	leaf.node = node;
	return leaf;
}

export function typeText(scalar: ScalarKind): string {
	return match (scalar) {
		ScalarKind.F32 => "float32",
		ScalarKind.I32 => "int32",
		ScalarKind.U32 => "uint32",
		ScalarKind.Bool => "boolean",
	};
}

export function identifier(name: string, at: Node): Node {
	return createNodeAt(NodeKind.Identifier, { name: name }, at.location);
}

export function binaryNode(operator: string, left: Node, right: Node, at: Node): Node {
	return createNodeAt(NodeKind.BinaryExpr, { operator, left, right }, at.location);
}

export function unaryNode(operator: string, operand: Node, at: Node): Node {
	return createNodeAt(NodeKind.UnaryExpr, { unaryOp: operator, operand }, at.location);
}

export function chosenNode(condition: Node, yes: Node, no: Node, at: Node): Node {
	return createNodeAt(
		NodeKind.ConditionalExpr,
		{ ternaryCondition: condition, ternaryConsequent: yes, ternaryAlternate: no },
		at.location,
	);
}

export function castNode(scalar: ScalarKind, value: Node, at: Node): Node {
	return createNodeAt(
		NodeKind.TypeAssertion,
		{ asExpr: value, asType: typeText(scalar) },
		at.location,
	);
}

export function memberNode(object: Node, property: string, at: Node): Node {
	return createNodeAt(NodeKind.MemberExpr, { object, property, isOptional: false }, at.location);
}

export function elementNode(object: Node, index: Node, at: Node): Node {
	return createNodeAt(NodeKind.ArrayAccess, { array: object, index }, at.location);
}

// Math works in float64, so its result is cast back to the shader's float32.
export function mathNode(name: string, args: Node[], at: Node): Node {
	return castNode(
		ScalarKind.F32,
		callNode(memberNode(identifier("Math", at), name, at), args, at),
		at,
	);
}

export function floatNode(value: float64, at: Node): Node {
	const size = value < 0.0 ? -value : value;
	const literal: Node = createNodeAt(
		NodeKind.NumberLiteral,
		{
			value: size,
			isFloat: true,
			outOfRangeText: "",
			isBitPattern: false,
		},
		at.location,
	);
	return value < 0.0 ? unaryNode("-", literal, at) : literal;
}

export function literalNode(scalar: ScalarKind, value: float64, at: Node): Node {
	return match (scalar) {
		// Two bare literals meet as float64.
		ScalarKind.F32 => castNode(ScalarKind.F32, floatNode(value, at), at),
		ScalarKind.Bool => createNodeAt(
			NodeKind.BooleanLiteral,
			{ boolValue: value != 0.0 },
			at.location,
		),
		ScalarKind.I32 => integerNode(value as int32, at),
		ScalarKind.U32 => castNode(ScalarKind.U32, integerNode(value as int32, at), at),
	};
}

export function variableNode(
	name: string,
	type: string,
	value: Node,
	fixed: boolean,
	at: Node,
): Node {
	return createNodeAt(
		NodeKind.VariableDecl,
		{
			declName: name,
			declType: type,
			initializer: value,
			declKind: fixed ? DeclKind.Const : DeclKind.Let,
			nameLocation: at.location,
		},
		at.location,
	);
}

export function blockNode(statements: Node[], at: Node): Node {
	return createNodeAt(NodeKind.BlockStmt, { statements }, at.location);
}

export function stepNode(expr: Node, at: Node): Node {
	return createNodeAt(NodeKind.ExprStmt, { expr }, at.location);
}

export function returnNode(value: Node, at: Node): Node {
	return createNodeAt(NodeKind.ReturnStmt, { argument: value }, at.location);
}

export function breakNode(label: string, at: Node): Node {
	return createNodeAt(NodeKind.BreakStmt, { breakLabel: label }, at.location);
}

export function flagNode(value: boolean, at: Node): Node {
	return createNodeAt(NodeKind.BooleanLiteral, { boolValue: value }, at.location);
}

export function ifNode(condition: Node, yes: Node[], no: Node[], at: Node): Node {
	return createNodeAt(
		NodeKind.IfStmt,
		{
			condition,
			consequent: blockNode(yes, at),
			alternate: blockNode(no, at),
			thenSharesScope: false,
			elseSharesScope: false,
			endsLoopTest: false,
		},
		at.location,
	);
}

export function loopNode(label: string, body: Node[], again: boolean, at: Node): Node {
	return createNodeAt(
		NodeKind.DoWhileStmt,
		{
			doBody: blockNode(body, at),
			doCondition: flagNode(again, at),
			dwLabel: label,
			dwSwitchWrapper: false,
		},
		at.location,
	);
}

// The scalars a value of type t holds: vectors by lane, matrices by column, structs by member.
export function leafScalars(m: ShaderModule, t: ShaderType): ScalarKind[] {
	const out: ScalarKind[] = [];
	match (t.kind) {
		ShaderTypeKind.Void => {
		},
		ShaderTypeKind.Scalar => {
			out.push(t.scalar);
		},
		ShaderTypeKind.Vector | ShaderTypeKind.Matrix => {
			for (let i = 0; i < t.rows * t.columns; i++) {
				out.push(t.scalar);
			}
		},
		ShaderTypeKind.Array => {
			const one = leafScalars(m, t.element[0]);
			for (let i = 0; i < t.length; i++) {
				for (const s of one) {
					out.push(s);
				}
			}
		},
		ShaderTypeKind.Struct => {
			for (const f of m.structs[t.structIndex].members) {
				for (const s of leafScalars(m, f.type)) {
					out.push(s);
				}
			}
		},
		_ => {
		},
	};
	return out;
}

export function memberLeaf(m: ShaderModule, t: ShaderType, member: int32): int32 {
	let first = 0;
	for (let i = 0; i < member; i++) {
		first += leafScalars(m, m.structs[t.structIndex].members[i].type).length;
	}
	return first;
}
