import { GPUShaderBinding } from "../../webgpu/types.ms";
import { Reflection } from "../reflect";
import { ProgramSource, isComputeSource } from "./programSource";

export function quotedSource(text: string): string {
	let out = "\"";
	for (let i = 0; i < text.length; i++) {
		out += match (text[i]) {
			"\\" => "\\\\",
			"\"" => "\\\"",
			"\n" => "\\n",
			"\t" => "\\t",
			"\r" => "",
			_ => text[i],
		};
	}
	return out + "\"";
}

export struct BindingField {
	key: string;
	form: string;
	text: string;
	number: int32;
}

function numberField(key: string, value: int32): BindingField {
	return { key: key, form: "number", text: String(value), number: value };
}

function textField(key: string, value: string): BindingField {
	return { key: key, form: "text", text: value, number: 0 };
}

export function bindingFields(b: GPUShaderBinding): BindingField[] {
	const kind: string = b.kind ?? "";
	const sampleType: string = b.sampleType ?? "";
	const samplerType: string | null = b.samplerType;
	const bufferType: string = b.bufferType ?? "";
	const viewDimension: string = b.viewDimension ?? "";
	const storageAccess: string = b.storageAccess ?? "";
	const storageFormat: string | null = b.storageFormat;
	const name = b.nativeName;
	let out: BindingField[] = [
		numberField("group", b.group),
		numberField("binding", b.binding),
		textField("kind", kind),
		numberField("visibility", b.visibility),
		numberField("size", b.size),
	];
	const texture = kind == "texture";
	const storageTexture = kind == "storage-texture";
	if (texture && sampleType != "") { out.push(textField("sampleType", sampleType)); }
	if (samplerType != null) { out.push(textField("samplerType", samplerType)); }
	out.push(numberField("nativeSlot", b.nativeSlot));
	if (name !== null) { out.push(textField("nativeName", name)); }
	out.push(numberField("textureBinding", b.textureBinding));
	if (kind == "storage-buffer" && bufferType != "") {
		out.push(textField("bufferType", bufferType));
	}
	if ((texture || storageTexture) && viewDimension != "" && viewDimension != "2d") {
		out.push(textField("viewDimension", viewDimension));
	}
	if (b.multisampled) {
		out.push({ key: "multisampled", form: "flag", text: "true", number: 0 });
	}
	if (storageTexture && storageAccess != "") {
		out.push(textField("storageAccess", storageAccess));
	}
	if (storageFormat != null) { out.push(textField("storageFormat", storageFormat)); }
	return out;
}

export function bindingSource(r: Reflection): string[] {
	return r.bindings.map((b) =>
		"{ " + bindingFields(b).map((f) =>
			f.key + ": " + (f.form == "text" ? quotedSource(f.text) : f.text)).join(", ") + " }");
}

export function attributeSource(r: Reflection): string[] {
	return r.attributes.map((a) => {
		const name = a.nativeName;
		const baseType = a.baseType;
		return "{ location: " + String(a.location) +
			(name !== null ? ", nativeName: " + quotedSource(name) : "") + ", semanticIndex: " +
			String(a.semanticIndex) +
			(baseType !== null ? ", baseType: " + quotedSource(baseType) : "") + " }";
	});
}

export function descriptorSource(
	name: string,
	s: ProgramSource,
	code: string[],
	bytecode: string[],
	reflected: boolean = false,
): string {
	const refused = s.refusal != "" ? "\t// " + s.refusal + "\n" : "";
	const stages = isComputeSource(s) ?
		"\t\t\tcomputeCode: " + code[0] + ",\n" +
		"\t\t\tcomputeEntryPoint: " + quotedSource(s.entryPoint) + ",\n" +
		"\t\t\tcomputeBytecode: " + bytecode[0] + ",\n" +
		"\t\t\tworkgroupSize: [" + s.reflection.workgroupSize.map((n) => String(n)).join(", ") +
		"],\n" :
		"\t\t\tvertexCode: " + code[0] + ",\n" +
		"\t\t\tvertexEntryPoint: " + quotedSource(s.entryPoint) + ",\n" +
		"\t\t\tvertexBytecode: " + bytecode[0] + ",\n" +
		"\t\t\tfragmentCode: " + code[1] + ",\n" +
		"\t\t\tfragmentEntryPoint: " + quotedSource(s.entryPoint) + ",\n" +
		"\t\t\tfragmentBytecode: " + bytecode[1] + ",\n" +
		(s.reflection.readsVertexIndex ? "\t\t\treadsVertexIndex: true,\n" : "") +
		(s.reflection.readsInstanceIndex ? "\t\t\treadsInstanceIndex: true,\n" : "");
	const bindings = bindingSource(s.reflection);
	const apart: string = reflected ? "\tfunction " + name + "Bindings(): Vec<GPUShaderBinding> {\n" +
		"\t\treturn [\n\t\t\t" + bindings.join(",\n\t\t\t") + ",\n\t\t];\n\t}\n\n" +
		"\texport function " + name + "ShaderReflection(): GPUShaderModuleDescriptor {\n" +
		"\t\treturn {\n\t\t\tlabel: " + quotedSource(name) + ",\n\t\t\tvertexCode: \"\",\n" +
		"\t\t\tvertexEntryPoint: " + quotedSource(s.entryPoint) + ",\n\t\t\tvertexBytecode: [],\n" +
		"\t\t\tfragmentCode: \"\",\n\t\t\tfragmentEntryPoint: " + quotedSource(s.entryPoint) + ",\n" +
		"\t\t\tfragmentBytecode: [],\n\t\t\tbindings: " + name + "Bindings(),\n" +
		"\t\t\tattributes: [],\n\t\t};\n\t}\n\n" : "";
	return refused + apart + "\texport function " + name + "ShaderModule(): GPUShaderModuleDescriptor {\n" +
		"\t\treturn {\n" +
		"\t\t\tlabel: " + quotedSource(name) + ",\n" +
		stages +
		(reflected ? "\t\t\tbindings: " + name + "Bindings(),\n" : listSource("bindings", bindings)) +
		listSource("attributes", attributeSource(s.reflection)) +
		"\t\t};\n\t}\n";
}

function listSource(field: string, rows: string[]): string {
	if (rows.length == 0) { return "\t\t\t" + field + ": [],\n"; }
	return "\t\t\t" + field + ": [\n\t\t\t\t" + rows.join(",\n\t\t\t\t") + ",\n\t\t\t],\n";
}
