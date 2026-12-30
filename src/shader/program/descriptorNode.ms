import { Node } from "std/meta";
import { GPUShaderAttribute, GPUShaderBinding } from "../../webgpu/types.ms";
import { ProgramSource, bindingFields, isComputeSource } from "../descriptor";
import {
	ObjectFields,
	addField,
	arrayNode,
	integerNode,
	objectNode,
	textNode,
	trueNode,
} from "../nodes";

function bindingNode(b: GPUShaderBinding, at: Node): Node {
	const fields = new ObjectFields();
	for (const f of bindingFields(b)) {
		addField(fields, f.key, f.form == "number" ? integerNode(f.number, at) :
			f.form == "flag" ? trueNode(at) : textNode(f.text, at));
	}
	return objectNode(fields, at);
}

function attributeNode(a: GPUShaderAttribute, at: Node): Node {
	const fields = new ObjectFields();
	addField(fields, "location", integerNode(a.location, at));
	const nativeName = a.nativeName;
	if (nativeName !== null) { addField(fields, "nativeName", textNode(nativeName, at)); }
	addField(fields, "semanticIndex", integerNode(a.semanticIndex, at));
	const baseType = a.baseType;
	if (baseType !== null) { addField(fields, "baseType", textNode(baseType, at)); }
	return objectNode(fields, at);
}

export class StageBytecode {
	vertex: Node | null = null;
	fragment: Node | null = null;
	compute: Node | null = null;
}

function stageFields(o: ObjectFields, stage: string, code: string, entry: string, at: Node): void {
	addField(o, stage + "Code", textNode(code, at));
	addField(o, stage + "EntryPoint", textNode(entry, at));
}

function bytecodeField(o: ObjectFields, stage: string, bytecode: Node | null): void {
	if (bytecode != null) { addField(o, stage + "Bytecode", bytecode); }
}

export function descriptorNode(
	label: string,
	s: ProgramSource,
	bytecode: StageBytecode,
	keepText: boolean,
	cpu: Node | null,
	at: Node,
): Node {
	const compute = isComputeSource(s);
	const textOf = (code: string, blob: Node | null): string =>
		blob != null && !keepText ? "" : code;
	const fields = new ObjectFields();
	addField(fields, "label", textNode(label, at));
	if (compute) {
		stageFields(fields, "compute", textOf(s.computeCode, bytecode.compute), s.entryPoint, at);
	} else {
		stageFields(fields, "vertex", textOf(s.vertexCode, bytecode.vertex), s.entryPoint, at);
		stageFields(fields, "fragment", textOf(s.fragmentCode, bytecode.fragment),
			s.entryPoint, at);
	}
	addField(fields, "bindings",
		arrayNode(s.reflection.bindings.map((b) => bindingNode(b, at)), at));
	addField(fields, "attributes",
		arrayNode(s.reflection.attributes.map((a) => attributeNode(a, at)), at));
	bytecodeField(fields, "compute", bytecode.compute);
	if (compute) {
		addField(fields, "workgroupSize",
			arrayNode(s.reflection.workgroupSize.map((n) => integerNode(n, at)), at));
	}
	bytecodeField(fields, "vertex", bytecode.vertex);
	bytecodeField(fields, "fragment", bytecode.fragment);
	if (cpu != null) { addField(fields, "cpu", cpu); }
	if (s.reflection.readsVertexIndex) { addField(fields, "readsVertexIndex", trueNode(at)); }
	if (s.reflection.readsInstanceIndex) { addField(fields, "readsInstanceIndex", trueNode(at)); }
	return objectNode(fields, at);
}
