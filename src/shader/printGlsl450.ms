import {
	Builtin,
	DeclarationKind,
	IoDirection,
	ShaderDeclaration,
	ShaderModule,
	ShaderStage,
	ShaderTypeKind,
} from "./ir";
import { glslSplitTypes, splitMember } from "./spelling";
import { suffixed } from "./names";
import { gated } from "./printGlsl450/conditions";
import { Glsl450, typeName } from "./printGlsl450/dialect";
import { expr } from "./printGlsl450/expressions";
import { statements } from "./printGlsl450/statements";
import { ioText, isVarying, resourceText } from "./printGlsl450/resources";
import { nameDeclarations } from "./printGlsl450/declaredNames";

function recordText(name: string, members: string[]): string {
	return "struct " + name + " {\n" + members.map((m) => "    " + m + ";\n").join("") + "};\n";
}

function structText(this p: Glsl450, index: int32): string {
	return recordText(p.structNames[index], p.module.structs[index].members.map((f, k) =>
		p.typeName(f.type) + " " + p.structFields[index][k]));
}

function exchangeText(this p: Glsl450, slot: int32): string {
	const name = p.exchangeNames[slot];
	if (name == "") { return ""; }
	const scalar = slot == 0 ? "int" : "uint";
	return recordText(name, [scalar + " old_value", "bool exchanged"]) + name + " " +
		p.exchangeMakers[slot] + "(" + scalar + " compare, " + scalar + " old) {\n    return " +
		name + "(old, old == compare);\n}\n";
}

function splitText(this p: Glsl450, index: int32): string {
	const t = p.splits[index];
	const name = p.splitStructs[index];
	const [argType, otherType] = glslSplitTypes(t);
	const call = t.kind == ShaderTypeKind.ModfResult ? "modf" : "frexp";
	return recordText(name, [argType + " " + splitMember(t, 0), otherType + " " +
		splitMember(t, 1)]) + name + " " + p.splitHelpers[index] + "(" + argType + " arg) {\n    " +
		otherType + " other;\n    " + argType + " part = " + call + "(arg, other);\n    return " +
		name + "(part, other);\n}\n";
}

function interfaceText(this p: Glsl450, direction: IoDirection): string {
	return p.module.ios.map((io, i) => io.stage == p.entry.stage && io.direction == direction &&
		io.builtin == Builtin.None ? gated(io.condition, p.ioText(i as int32)) : "").join("");
}

function functionText(this p: Glsl450, index: int32): string {
	const f = p.module.functions[index];
	p.fn = index;
	const params = f.params.map((a, k) => p.typeName(a.type) + " " + p.paramNames[index][k]);
	return gated(f.condition, p.typeName(f.result) + " " + p.functionNames[index] + "(" +
		params.join(", ") + ") {\n" + p.statements(f.body, "    ") + "}\n");
}

function declarationText(this p: Glsl450, d: ShaderDeclaration): string {
	const m = p.module;
	return match (d.kind) {
		DeclarationKind.Struct => "",
		DeclarationKind.Constant => "const " + p.typeName(m.constants[d.index].type) + " " +
			p.constantNames[d.index] + " = " + p.expr(m.constants[d.index].value) + ";\n",
		DeclarationKind.Workgroup => "shared " + p.typeName(m.workgroups[d.index].type) + " " +
			p.workgroupNames[d.index] + ";\n",
		DeclarationKind.Function => d.index == p.entry.functionIndex ? "" :
			p.functionText(d.index),
	};
}

export function printGlsl450(m: ShaderModule): string {
	let p = new Glsl450();
	p.module = m;
	p.entry = m.entries[0];
	const attributes = m.ios.filter((io) => io.stage == ShaderStage.Vertex &&
		io.direction == IoDirection.In && io.builtin == Builtin.None).map((io) => io.name);
	p.ioNames = m.ios.map((io) => isVarying(io) ? suffixed(io.name, attributes) : io.name);
	p.nameDeclarations();

	let out = "";
	if (p.entry.stage == ShaderStage.Compute) {
		const size = p.entry.workgroupSize;
		out += "layout(local_size_x=" + String(size[0]) + ", local_size_y=" + String(size[1]) +
			", local_size_z=" + String(size[2]) + ") in;\n";
	}
	for (const d of m.declarations) {
		if (d.kind == DeclarationKind.Struct) { out += p.structText(d.index); }
	}
	out += p.exchangeText(0) + p.exchangeText(1);
	for (let i: int32 = 0; i < p.splits.length; i++) { out += p.splitText(i); }
	for (const r of m.resources) { out += gated(r.condition, p.resourceText(r)); }
	out += p.interfaceText(IoDirection.In) + p.interfaceText(IoDirection.Out);
	for (const d of m.declarations) { out += p.declarationText(d); }
	p.fn = p.entry.functionIndex;
	out += "void main() {\n" + p.statements(m.functions[p.fn].body, "    ") + "}\n";
	return (p.samplerless ? "#extension GL_EXT_samplerless_texture_functions : require\n" : "") +
		out;
}
