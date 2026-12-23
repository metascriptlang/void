import { Node, NodeKind, bindSym, getType, getTypeImpl, sameType } from "std/meta";
import { glslStage } from "./stage";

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
	function fieldsAt(t: Node | null, at: Node): Node {
		const fields = t == null ? null : getTypeImpl(t);
		if (fields == null || fields.kind != NodeKind.TypeObject) {
			error("glslLinked: the stage interface is not a struct", at);
		}
		return fields;
	}

	function isVarying(fields: Node, f: number): boolean {
		for (const d of fields.typExprFieldDecorators[f]) {
			if (d.macroName == "builtin") { return false; }
		}
		return true;
	}

	function varyingNames(t: Node | null, at: Node): string[] {
		const fields = fieldsAt(t, at);
		let names: string[] = [];
		for (let f = 0; f < fields.typExprFieldNames.length; f++) {
			if (isVarying(fields, f)) { names.push(fields.typExprFieldNames[f]); }
		}
		return names;
	}

	function varyingFeatures(t: Node | null, at: Node): string[] {
		const fields = fieldsAt(t, at);
		let gates: string[] = [];
		for (let f = 0; f < fields.typExprFieldNames.length; f++) {
			if (!isVarying(fields, f)) { continue; }
			let gate = "";
			for (const d of fields.typExprFieldDecorators[f]) {
				if (d.macroName == "feature") {
					gate = d.macroArgs.map((a) => a.kind == NodeKind.Identifier ? a.name : "?").join(" || ");
				}
			}
			gates.push(gate);
		}
		return gates;
	}

	function varyingTypes(t: Node | null, at: Node): Node[] {
		const fields = fieldsAt(t, at);
		let types: Node[] = [];
		for (let f = 0; f < fields.typExprFieldNames.length; f++) {
			if (isVarying(fields, f)) { types.push(fields.typExprFieldTypes[f]); }
		}
		return types;
	}

	const fragmentSignature = getType(fragment);
	const vertexSignature = getType(vertex);
	if (fragmentSignature == null || fragmentSignature.kind != NodeKind.TypeFunction ||
		vertexSignature == null || vertexSignature.kind != NodeKind.TypeFunction) {
		error("glslLinked: both stages must be functions", fragment);
	}
	let input: Node | null = null;
	for (const t of fragmentSignature.typExprParams) {
		const fields = getTypeImpl(t);
		if (fields == null || fields.kind != NodeKind.TypeObject) { continue; }
		let bindings = false;
		let features = 0;
		for (const decorators of fields.typExprFieldDecorators) {
			for (const d of decorators) {
				if (d.macroName == "binding") { bindings = true; }
				if (d.macroName == "feature") { features += 1; }
			}
		}
		if (!bindings && features < fields.typExprFieldNames.length) { input = t; }
	}
	const reads = input == null ? [] : varyingNames(input, fragment);
	const writes = varyingNames(vertexSignature.typExprReturn, vertex);
	const readTypes = input == null ? [] : varyingTypes(input, fragment);
	const writeTypes = varyingTypes(vertexSignature.typExprReturn, vertex);
	const readGates = input == null ? [] : varyingFeatures(input, fragment);
	const writeGates = varyingFeatures(vertexSignature.typExprReturn, vertex);
	for (let i = 0; i < reads.length || i < writes.length; i++) {
		const read = i < reads.length ? reads[i] : "";
		const written = i < writes.length ? writes[i] : "";
		if (read == "") {
			error("glslLinked: the fragment input does not declare varying '" + written +
				"' of the vertex output; every varying is declared, read or not", fragment);
		}
		if (read != written) {
			error("glslLinked: varying " + String(i) + " is '" + read +
				"' in the fragment input and '" + written +
				"' in the vertex output; they match by name, type and order", fragment);
		}
		if (!sameType(readTypes[i], writeTypes[i])) {
			error("glslLinked: varying '" + read + "' has another type in the vertex output",
				fragment);
		}
		if (readGates[i] != writeGates[i]) {
			error("glslLinked: varying '" + read + "' is declared under another @feature in the " +
				"vertex output", fragment);
		}
	}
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
