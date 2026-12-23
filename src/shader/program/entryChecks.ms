import {
	Node,
	NodeKind,
	TypeKind,
	getType,
	getTypeImpl,
	sameType,
	stringValue,
	typeKind,
} from "std/meta";
import { Vec2f, Vec2i, Vec2u, Vec3f, Vec3i, Vec3u, Vec4f, Vec4i, Vec4u } from "../std";

export macro oneProgram(product: Node, entry: Node): Node {
	const named = stringValue(product);
	function refuseFeatures(fields: Node | null): void {
		if (fields == null || fields.kind != NodeKind.TypeObject) { return; }
		for (let f = 0; f < fields.typExprFieldNames.length; f++) {
			for (const d of fields.typExprFieldDecorators[f]) {
				if (d.macroName == "feature") {
					error(named + " builds one program, so '" + fields.typExprFieldNames[f] +
						"' cannot be @feature; a program family is a row of " +
						"src/void3d/programKeys.txt", d);
				}
			}
		}
	}
	const signature = getType(entry);
	if (signature == null || signature.kind != NodeKind.TypeFunction) {
		error(named + ": this is not a shader entry", entry);
	}
	for (const t of signature.typExprParams) { refuseFeatures(getTypeImpl(t)); }
	refuseFeatures(getTypeImpl(signature.typExprReturn));
	return product;
}

export macro vertexFormats(vertex: Node, fragment: Node): Node {
	function formatOf(t: Node, at: Node): string {
		const kind = typeKind(t);
		if (kind == TypeKind.Float32) { return "float32 4"; }
		const impl = getTypeImpl(t);
		if (sameType(impl, getTypeImpl(Vec2f))) { return "float32x2 8"; }
		if (sameType(impl, getTypeImpl(Vec3f))) { return "float32x3 12"; }
		if (sameType(impl, getTypeImpl(Vec4f))) { return "float32x4 16"; }
		if (kind == TypeKind.Uint32) { return "uint32 4"; }
		const integer = kind == TypeKind.Int32 ||
			sameType(impl, getTypeImpl(Vec2i)) || sameType(impl, getTypeImpl(Vec3i)) ||
			sameType(impl, getTypeImpl(Vec4i)) || sameType(impl, getTypeImpl(Vec2u)) ||
			sameType(impl, getTypeImpl(Vec3u)) || sameType(impl, getTypeImpl(Vec4u));
		if (integer) {
			error("shaderProgram: an int32 or integer vector vertex attribute has no door vertex " +
				"format (src/gpu/doorGpu.ms formatBytes); take uint32, float32 or a ./std float " +
				"vector", at);
		}
		error("shaderProgram: a vertex attribute is uint32, float32 or a ./std float vector of it",
			at);
	}

	const signature = getType(vertex);
	let text = "";
	for (const t of signature.typExprParams) {
		const fields = getTypeImpl(t);
		if (fields == null || fields.kind != NodeKind.TypeObject) { continue; }
		let bindings = false;
		for (const decorators of fields.typExprFieldDecorators) {
			for (const d of decorators) {
				if (d.macroName == "binding") { bindings = true; }
			}
		}
		if (bindings) { continue; }
		for (let f = 0; f < fields.typExprFieldNames.length; f++) {
			let builtin = false;
			for (const d of fields.typExprFieldDecorators[f]) {
				if (d.macroName == "builtin") { builtin = true; }
			}
			if (builtin) { continue; }
			text = text + fields.typExprFieldNames[f] + " " +
				formatOf(fields.typExprFieldTypes[f], vertex) + "\n";
		}
	}
	return { kind: NodeKind.StringLiteral, line: vertex.line, column: vertex.column, value: text };
}
