import { DeclKind, Node, NodeKind, bindSym, createNodeAt } from "std/meta";
import { glslComputeIr, glslIr, glslLinkedIr, glslSegmentIr } from "../emit";
import { oneProgram, vertexFormats } from "./entryChecks";
import { shaderBuild } from "./build";

function splicedBuild(
	at: Node,
	base: string,
	product: string,
	build: Node | null,
	ir: Node | null,
	linked: Node | null,
	formats: Node | null,
	one: Node | null,
	segment: Node | null,
	vertex: Node,
	fragment: Node,
	effects: Node[],
): Node | null {
	if (build == null) { return null; }
	if (ir == null) { return null; }
	if (linked == null) { return null; }
	if (segment == null) { return null; }
	const program = product == "shaderProgram" || product == "materialProgram";
	let formatsArg: Node = createNodeAt(NodeKind.StringLiteral, { value: "" }, at.location);
	let productArg: Node = createNodeAt(NodeKind.StringLiteral, { value: product }, at.location);
	if (program) {
		if (formats == null) { return null; }
		if (one == null) { return null; }
		for (const entry of [vertex, fragment]) {
			productArg = createNodeAt(
				NodeKind.CallExpr,
				{ callee: one, arguments: [productArg, entry] },
				at.location,
			);
		}
		for (const e of effects) {
			productArg = createNodeAt(
				NodeKind.CallExpr,
				{ callee: one, arguments: [productArg, e] },
				e.location,
			);
		}
		formatsArg = createNodeAt(NodeKind.CallExpr, { callee: formats, arguments: [vertex, fragment] },
			at.location);
	}
	const lowered: Node[] = [];
	for (const e of effects) {
		lowered.push(
			createNodeAt(NodeKind.CallExpr, { callee: segment, arguments: [e] }, e.location),
		);
	}
	const args: Node[] = [
		createNodeAt(NodeKind.StringLiteral, { value: base }, at.location),
		createNodeAt(NodeKind.CallExpr, { callee: ir, arguments: [vertex] }, at.location),
		createNodeAt(NodeKind.CallExpr, { callee: linked, arguments: [fragment, vertex] }, at.location),
		formatsArg,
		productArg,
		createNodeAt(NodeKind.ArrayLiteral, { elements: lowered }, at.location),
		createNodeAt(NodeKind.StringLiteral, { value: "" }, at.location),
	];
	const declaration: Node = createNodeAt(NodeKind.VariableDecl, {
		declName: program ? base : base + "Module",
		declType: program ? "int32" : "",
		initializer: createNodeAt(NodeKind.CallExpr, { callee: build, arguments: args }, at.location),
		declKind: DeclKind.Const,
		nameLocation: at.location,
	}, at.location);
	return createNodeAt(NodeKind.SpliceMany, { spliceNodes: [declaration] }, at.location);
}

export macro shaderProgram(name: Node, vertex: Node, fragment: Node): Node {
	if (name.kind != NodeKind.Identifier) {
		error("shaderProgram: the first argument names the program it declares", name);
	}
	const spliced = splicedBuild(name, name.name, "shaderProgram", bindSym("shaderBuild"),
		bindSym("glslIr"), bindSym("glslLinkedIr"), bindSym("vertexFormats"), bindSym("oneProgram"),
		bindSym("glslSegmentIr"), vertex, fragment, []);
	if (spliced == null) { error("shaderProgram: a macro it expands to is not in scope", name); }
	return spliced;
}

export macro materialProgram(name: Node, vertex: Node, fragment: Node, effects: Node): Node {
	if (name.kind != NodeKind.Identifier) {
		error("materialProgram: the first argument names the program it declares", name);
	}
	if (effects.kind != NodeKind.ArrayLiteral) {
		error("materialProgram: the fourth argument is an array of segments", effects);
	}
	const spliced = splicedBuild(name, name.name, "materialProgram", bindSym("shaderBuild"),
		bindSym("glslIr"), bindSym("glslLinkedIr"), bindSym("vertexFormats"), bindSym("oneProgram"),
		bindSym("glslSegmentIr"), vertex, fragment, effects.elements);
	if (spliced == null) { error("materialProgram: a macro it expands to is not in scope", name); }
	return spliced;
}

export macro materialModule(name: Node, vertex: Node, fragment: Node, effects: Node): Node {
	if (name.kind != NodeKind.Identifier) {
		error("materialModule: the first argument names the program it declares", name);
	}
	if (effects.kind != NodeKind.ArrayLiteral) {
		error("materialModule: the fourth argument is an array of segments", effects);
	}
	const spliced = splicedBuild(name, name.name, "materialModule", bindSym("shaderBuild"),
		bindSym("glslIr"), bindSym("glslLinkedIr"), null, null, bindSym("glslSegmentIr"), vertex,
		fragment, effects.elements);
	if (spliced == null) { error("materialModule: a macro it expands to is not in scope", name); }
	return spliced;
}

export macro shaderModule(name: Node, vertex: Node, fragment: Node): Node {
	if (name.kind != NodeKind.Identifier) {
		error("shaderModule: the first argument names the program it declares", name);
	}
	const spliced = splicedBuild(name, name.name, "shaderModule", bindSym("shaderBuild"),
		bindSym("glslIr"), bindSym("glslLinkedIr"), null, null, bindSym("glslSegmentIr"), vertex,
		fragment, []);
	if (spliced == null) { error("shaderModule: a macro it expands to is not in scope", name); }
	return spliced;
}

// The workgroup size is written beside the kernel, as glslCompute takes it.
export macro shaderCompute(name: Node, kernel: Node, workgroupSize: Node): Node {
	function literal(text: string): Node {
		return { kind: NodeKind.StringLiteral, line: name.line, column: name.column, value: text };
	}
	function called(callee: Node | null, args: Node[]): Node {
		if (callee == null) {
			error("shaderCompute: a macro it expands to is not in scope", name);
		}
		return {
			kind: NodeKind.CallExpr,
			line: name.line,
			column: name.column,
			callee,
			arguments: args,
		};
	}
	if (name.kind != NodeKind.Identifier) {
		error("shaderCompute: the first argument names the program it declares", name);
	}
	const base = name.name;
	return {
		kind: NodeKind.SpliceMany,
		line: name.line,
		column: name.column,
		spliceNodes: [
			{
				kind: NodeKind.VariableDecl,
				line: name.line,
				column: name.column,
				declName: base,
				declType: "int32",
				initializer: called(bindSym("shaderBuild"), [
					literal(base),
					called(bindSym("glslComputeIr"), [kernel, workgroupSize]),
					literal(""),
					literal(""),
					called(bindSym("oneProgram"), [literal("shaderCompute"), kernel]),
					{
						kind: NodeKind.ArrayLiteral,
						line: name.line,
						column: name.column,
						elements: [],
					},
					literal(""),
				]),
				declKind: DeclKind.Const,
				nameLocation: { line: name.line, column: name.column },
			},
		],
	};
}
