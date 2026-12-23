import {
	ArrayLiteralData,
	FunctionDeclData,
	IdentifierData,
	Node,
	NodeKind,
	TypeFunctionData,
	TypeKind,
	TypeObjectData,
	getImpl,
	getType,
	sameType,
	typeKind,
} from "std/meta";
import { Builtin, ShaderStage } from "../ir";
import { computeInput } from "./builtinInputs";
import { argumentName, decorator, hasDecorator, hasPosition, isProgramKey } from "./decorators";
import { fail } from "./refusal";
import { ShaderTypeNodes, isAuthorStructOf, objectFields } from "./typeNodes";

export class StageEntry {
	site: Node;
	fn: Node;
	workgroupSize: Node;
	name: string;
	body: Node;
	module: string;
	outputType: Node | null = null;
	structOutput: boolean = false;
	noOutput: boolean = false;
	segment: boolean = false;
	vertex: boolean = false;
	compute: boolean = false;
	inputType: Node | null = null;
	bindingsType: Node | null = null;
	keyType: Node | null = null;
	phaseType: Node | null = null;
	phaseName: string = "";
	carriedType: Node | null = null;
	carriedName: string = "";
	writtenType: Node | null = null;

	constructor(site: Node, fn: Node, workgroupSize: Node) {
		const declared = fn as FunctionDeclData;
		this.site = site;
		this.fn = fn;
		this.workgroupSize = workgroupSize;
		this.name = declared.fnName;
		this.body = declared.fnBody;
		this.module = site.resolvedSym!.modulePath;
	}
}

export function shaderStage(this e: StageEntry): ShaderStage {
	return e.compute ? ShaderStage.Compute : e.vertex ? ShaderStage.Vertex : ShaderStage.Fragment;
}

export struct StageField {
	name: string;
	type: Node;
	decorators: Node[];
	site: Node;
}

export function fieldsOf(this e: StageEntry, t: Node | null): StageField[] {
	const fields = objectFields(t);
	if (fields == null) { return []; }
	return fields.typExprFieldNames.map((name, f) => {
		const decorators = fields.typExprFieldDecorators[f];
		return {
			name: name,
			type: fields.typExprFieldTypes[f],
			decorators: decorators,
			site: decorators.length > 0 ? decorators[0] : e.fn,
		};
	});
}

export function isInterface(this e: StageEntry, t: Node | null): boolean {
	if (t == null) { return false; }
	for (const own of [e.inputType, e.bindingsType, e.keyType]) {
		if (own != null && sameType(t, own)) { return true; }
	}
	return false;
}

function typeName(t: Node | null): string {
	const fields = objectFields(t);
	if (fields != null) { return fields.typExprTypeName; }
	return t != null && t.kind == NodeKind.Identifier ? (t as IdentifierData).name :
		"a value that is no struct";
}

@comptime function readSegmentParam(
	this e: StageEntry,
	types: ShaderTypeNodes,
	at: int32,
	name: string,
	t: Node,
): void {
	const fields = objectFields(t);
	const what = "segment '" + e.name + "'";
	if (at == 0) {
		if (!isAuthorStructOf(types, t)) {
			fail(e.fn, what + ": its first parameter '" + name + "' is the phase struct " +
				"it reads and returns, and " + typeName(t) + " is no author struct");
		}
		e.phaseType = t;
		e.phaseName = name;
	} else if (e.keyType == null && fields != null && isProgramKey(fields)) {
		e.keyType = t;
	} else if (at == 1) {
		if (fields == null) {
			fail(e.fn, what + ": its second parameter '" + name + "' is its bindings struct");
		}
		e.bindingsType = t;
	} else if (e.carriedType == null && isAuthorStructOf(types, t)) {
		e.carriedType = t;
		e.carriedName = name;
	} else {
		fail(e.fn, what + " takes its phase struct, its bindings struct, a key and the " +
			"carrier struct it reads, and '" + name + "' is none of them");
	}
}

@comptime function readsComputeInput(fields: TypeObjectData): boolean {
	for (const decorators of fields.typExprFieldDecorators) {
		const builtin = decorator(decorators, "builtin");
		if (builtin != null && computeInput(argumentName(builtin)) != Builtin.None) { return true; }
	}
	return false;
}

@comptime function readParam(this e: StageEntry, name: string, t: Node): void {
	const fields = objectFields(t);
	if (fields == null) {
		fail(e.fn, "parameter '" + name + "' is not the input, bindings or program key struct");
	}
	if (readsComputeInput(fields) && !e.compute) {
		fail(e.site, "a compute entry is written glslCompute(entry, [x, y, z]), " +
			"with its workgroup size");
	}
	if (hasDecorator(fields, "binding")) {
		if (e.bindingsType != null) { fail(e.fn, "two bindings structs: '" + name + "'"); }
		e.bindingsType = t;
	} else if (isProgramKey(fields)) {
		if (e.keyType != null) { fail(e.fn, "two program key structs: '" + name + "'"); }
		e.keyType = t;
	} else {
		if (e.inputType != null) { fail(e.fn, "two stage input structs: '" + name + "'"); }
		e.inputType = t;
	}
}

@comptime function readSegmentResult(this e: StageEntry, types: ShaderTypeNodes): void {
	const phase = e.phaseType;
	if (phase == null) { return; }
	if (e.outputType == null || !sameType(e.outputType, phase)) {
		if (e.carriedType != null || !isAuthorStructOf(types, e.outputType)) {
			fail(e.fn, "segment '" + e.name + "' returns " + typeName(e.outputType) + ", and a " +
				"segment returns its phase struct " + typeName(phase) + " or, reading no " +
				"carrier, the carrier struct it writes");
		}
		e.writtenType = e.outputType;
	}
	if (e.carriedType != null && sameType(e.carriedType, phase)) {
		fail(e.fn, "segment '" + e.name + "' reads its phase struct " + typeName(phase) +
			" as its carrier");
	}
}

export @comptime function stageEntry(
	types: ShaderTypeNodes,
	site: Node,
	workgroupSize: Node,
	segment: boolean,
): StageEntry {
	const fn = getImpl(site);
	const signature = getType(site);
	if (fn == null || fn.kind != NodeKind.FunctionDecl || signature == null ||
		signature.kind != NodeKind.TypeFunction || site.resolvedSym == null) {
		fail(site, "the entry must be a function");
	}
	const typed = signature as TypeFunctionData;
	const output = typed.typExprReturn;
	let e = new StageEntry(site, fn, workgroupSize);
	e.segment = segment;
	e.compute = (workgroupSize as ArrayLiteralData).elements.length > 0;
	e.outputType = output;
	e.noOutput = output != null && typeKind(output) == TypeKind.Void;
	const vectorOutput = types.vectors.some((v) => output != null && sameType(output, v));
	const outputs = vectorOutput || segment ? null : objectFields(output);
	e.structOutput = outputs != null;
	e.vertex = outputs != null && hasPosition(outputs);
	for (let i = 0; i < typed.typExprParams.length; i++) {
		const name = typed.typExprParamNames[i];
		if (segment) {
			e.readSegmentParam(types, i as int32, name, typed.typExprParams[i]);
		} else {
			e.readParam(name, typed.typExprParams[i]);
		}
	}
	e.readSegmentResult(types);
	return e;
}
