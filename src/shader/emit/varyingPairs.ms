import {
	IdentifierData,
	MacroInvocationData,
	Node,
	NodeKind,
	TypeFunctionData,
	error,
	getType,
	sameType,
} from "std/meta";
import { decorator, isStageInput } from "./decorators";
import { objectFields } from "./typeNodes";

struct Varying {
	name: string;
	type: Node;
	gate: string;
}

function gateText(decorators: Node[]): string {
	const feature = decorator(decorators, "feature");
	if (feature == null) { return ""; }
	return (feature as MacroInvocationData).macroArgs
		.map((a) => a.kind == NodeKind.Identifier ? (a as IdentifierData).name : "?")
		.join(" || ");
}

@comptime function varyingsOf(t: Node, at: Node): Varying[] {
	const fields = objectFields(t);
	if (fields == null) { error("glslLinked: the stage interface is not a struct", at); }
	let varyings: Varying[] = [];
	for (let f = 0; f < fields.typExprFieldNames.length; f++) {
		const decorators = fields.typExprFieldDecorators[f];
		if (decorator(decorators, "builtin") != null) { continue; }
		varyings.push({
			name: fields.typExprFieldNames[f],
			type: fields.typExprFieldTypes[f],
			gate: gateText(decorators),
		});
	}
	return varyings;
}

@comptime function refusePair(i: int32, read: Varying, written: Varying | null, at: Node): void {
	const name = written == null ? "" : written.name;
	if (written == null || read.name != name) {
		error("glslLinked: varying " + String(i) + " is '" + read.name +
			"' in the fragment input and '" + name +
			"' in the vertex output; they match by name, type and order", at);
	}
	if (!sameType(read.type, written.type)) {
		error("glslLinked: varying '" + name + "' has another type in the vertex output", at);
	}
	if (read.gate != written.gate) {
		error("glslLinked: varying '" + name + "' is declared under another @feature in the " +
			"vertex output", at);
	}
}

export @comptime function refuseUnpairedVaryings(fragment: Node, vertex: Node): void {
	const fragmentType = getType(fragment);
	const vertexType = getType(vertex);
	if (fragmentType == null || fragmentType.kind != NodeKind.TypeFunction ||
		vertexType == null || vertexType.kind != NodeKind.TypeFunction) {
		error("glslLinked: both stages must be functions", fragment);
	}
	let reads: Varying[] = [];
	for (const t of (fragmentType as TypeFunctionData).typExprParams) {
		const fields = objectFields(t);
		if (fields != null && isStageInput(fields)) { reads = varyingsOf(t, fragment); }
	}
	const writes = varyingsOf((vertexType as TypeFunctionData).typExprReturn, vertex);
	for (let i = 0; i < reads.length; i++) {
		refusePair(i as int32, reads[i], i < writes.length ? writes[i] : null, fragment);
	}
	if (writes.length > reads.length) {
		error("glslLinked: the fragment input does not declare varying '" +
			writes[reads.length].name + "' of the vertex output; every varying is declared, " +
			"read or not", fragment);
	}
}
