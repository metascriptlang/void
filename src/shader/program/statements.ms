import { DeclKind, Node, NodeKind, bindSym, createNodeAt } from "std/meta";
import { glslComputeIr, glslIr, glslLinkedIr, glslSegmentIr } from "../emit";
import { oneProgram, vertexFormats } from "./entryChecks";
import { shaderBuild } from "./build";
import { arrayNode, callNode, textNode } from "../nodes";

function constantNode(name: string, type: string, initializer: Node, at: Node): Node {
	const declaration: Node = createNodeAt(NodeKind.VariableDecl, {
		declName: name,
		declType: type,
		initializer: initializer,
		declKind: DeclKind.Const,
		nameLocation: at.location,
	}, at.location);
	return createNodeAt(NodeKind.SpliceMany, { spliceNodes: [declaration] }, at.location);
}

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
	let formatsArg = textNode("", at);
	let productArg = textNode(product, at);
	if (program) {
		if (formats == null) { return null; }
		if (one == null) { return null; }
		for (const entry of [vertex, fragment]) {
			productArg = callNode(one, [productArg, entry], at);
		}
		for (const e of effects) { productArg = callNode(one, [productArg, e], e); }
		formatsArg = callNode(formats, [vertex, fragment], at);
	}
	const lowered: Node[] = [];
	for (const e of effects) { lowered.push(callNode(segment, [e], e)); }
	const args: Node[] = [
		textNode(base, at),
		callNode(ir, [vertex], at),
		callNode(linked, [fragment, vertex], at),
		formatsArg,
		productArg,
		arrayNode(lowered, at),
		textNode("", at),
	];
	return program ? constantNode(base, "int32", callNode(build, args, at), at) :
		constantNode(base + "Module", "", callNode(build, args, at), at);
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
	function called(callee: Node | null, args: Node[]): Node {
		if (callee == null) {
			error("shaderCompute: a macro it expands to is not in scope", name);
		}
		return callNode(callee, args, name);
	}
	if (name.kind != NodeKind.Identifier) {
		error("shaderCompute: the first argument names the program it declares", name);
	}
	return constantNode(name.name, "int32", called(bindSym("shaderBuild"), [
		textNode(name.name, name),
		called(bindSym("glslComputeIr"), [kernel, workgroupSize]),
		textNode("", name),
		textNode("", name),
		called(bindSym("oneProgram"), [textNode("shaderCompute", name), kernel]),
		arrayNode([], name),
		textNode("", name),
	]), name);
}
