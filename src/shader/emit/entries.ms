import { Node, NodeKind, bindSym, getType, getTypeImpl } from "std/meta";
import { glslStage } from "./stage";
import { refuseUnpairedVaryings } from "./varyingPairs";

export macro glsl(entry: Node): Node {
	return {
		kind: NodeKind.CallExpr,
		line: entry.line,
		column: entry.column,
		callee: bindSym("glslAs"),
		arguments: [
			entry,
			{ kind: NodeKind.StringLiteral, line: entry.line, column: entry.column, value: "glsl" },
		],
	};
}

export macro glslIr(entry: Node): Node {
	return {
		kind: NodeKind.CallExpr,
		line: entry.line,
		column: entry.column,
		callee: bindSym("glslAs"),
		arguments: [
			entry,
			{ kind: NodeKind.StringLiteral, line: entry.line, column: entry.column, value: "ir" },
		],
	};
}

export macro glslAs(entry: Node, form: Node): Node {
	const signature = getType(entry);
	if (signature == null || signature.kind != NodeKind.TypeFunction) {
		error("glsl: the entry must be a function", entry);
	}
	const output = getTypeImpl(signature.typExprReturn);
	let vertex = false;
	if (output != null && output.kind == NodeKind.TypeObject) {
		for (const decorators of output.typExprFieldDecorators) {
			for (const d of decorators) {
				if (d.macroName == "builtin" && d.macroArgs.length == 1 &&
					d.macroArgs[0].name == "position") { vertex = true; }
			}
		}
	}
	for (const t of signature.typExprParams) {
		const fields = getTypeImpl(t);
		if (vertex || fields == null || fields.kind != NodeKind.TypeObject) { continue; }
		let bindings = false;
		let features = 0;
		let varyings = 0;
		for (const decorators of fields.typExprFieldDecorators) {
			let builtin = false;
			for (const d of decorators) {
				if (d.macroName == "binding") { bindings = true; }
				if (d.macroName == "feature") { features += 1; }
				if (d.macroName == "builtin") { builtin = true; }
			}
			if (!builtin) { varyings += 1; }
		}
		const key = features == fields.typExprFieldNames.length;
		if (!bindings && !key && varyings > 0) {
			error("glsl: a fragment entry that reads varyings is written " +
				"glslLinked(fragment, vertex), so its varyings are checked against the vertex " +
				"outputs", entry);
		}
	}
	return { kind: NodeKind.CallExpr, line: entry.line, column: entry.column,
		callee: bindSym("glslStage"), arguments: [entry, { kind: NodeKind.ArrayLiteral,
			line: entry.line, column: entry.column, elements: [] }, entry, form] };
}

export macro glslLinked(fragment: Node, vertex: Node): Node {
	return {
		kind: NodeKind.CallExpr,
		line: fragment.line,
		column: fragment.column,
		callee: bindSym("glslLinkedAs"),
		arguments: [
			fragment,
			vertex,
			{
				kind: NodeKind.StringLiteral,
				line: fragment.line,
				column: fragment.column,
				value: "glsl",
			},
		],
	};
}

export macro glslLinkedIr(fragment: Node, vertex: Node): Node {
	return {
		kind: NodeKind.CallExpr,
		line: fragment.line,
		column: fragment.column,
		callee: bindSym("glslLinkedAs"),
		arguments: [
			fragment,
			vertex,
			{
				kind: NodeKind.StringLiteral,
				line: fragment.line,
				column: fragment.column,
				value: "ir",
			},
		],
	};
}

export macro glslLinkedAs(fragment: Node, vertex: Node, form: Node): Node {
	refuseUnpairedVaryings(fragment, vertex);
	return { kind: NodeKind.CallExpr, line: fragment.line, column: fragment.column,
		callee: bindSym("glslStage"), arguments: [fragment, { kind: NodeKind.ArrayLiteral,
			line: fragment.line, column: fragment.column, elements: [] }, vertex, form] };
}

export macro glslCompute(entry: Node, workgroupSize: Node): Node {
	return {
		kind: NodeKind.CallExpr,
		line: entry.line,
		column: entry.column,
		callee: bindSym("glslComputeAs"),
		arguments: [
			entry,
			workgroupSize,
			{ kind: NodeKind.StringLiteral, line: entry.line, column: entry.column, value: "glsl" },
		],
	};
}

export macro glslComputeIr(entry: Node, workgroupSize: Node): Node {
	return {
		kind: NodeKind.CallExpr,
		line: entry.line,
		column: entry.column,
		callee: bindSym("glslComputeAs"),
		arguments: [
			entry,
			workgroupSize,
			{ kind: NodeKind.StringLiteral, line: entry.line, column: entry.column, value: "ir" },
		],
	};
}

export macro glslComputeAs(entry: Node, workgroupSize: Node, form: Node): Node {
	if (workgroupSize.kind != NodeKind.ArrayLiteral || workgroupSize.elements.length < 1 ||
		workgroupSize.elements.length > 3) {
		error("glslCompute: the workgroup size is an array of one to three numbers", workgroupSize);
	}
	return { kind: NodeKind.CallExpr, line: entry.line, column: entry.column,
		callee: bindSym("glslStage"), arguments: [entry, workgroupSize, entry, form] };
}

export macro glslSegmentIr(segment: Node): Node {
	return { kind: NodeKind.CallExpr, line: segment.line, column: segment.column,
		callee: bindSym("glslStage"), arguments: [segment,
			{ kind: NodeKind.ArrayLiteral, line: segment.line, column: segment.column,
				elements: [] },
			{ kind: NodeKind.ArrayLiteral, line: segment.line, column: segment.column,
				elements: [] },
			{ kind: NodeKind.StringLiteral, line: segment.line, column: segment.column,
				value: "segment" }] };
}
