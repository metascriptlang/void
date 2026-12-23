import { Node, NodeKind, TypeArrayData, TypeObjectData } from "std/meta";
import {
	ResourceKind,
	ShaderField,
	ShaderModule,
	ShaderResource,
	ShaderStruct,
	ShaderType,
	arrayType,
	structType,
} from "../ir";
import {
	ShaderTypeNodes,
	isAuthorStructOf,
	notAShaderValue,
	objectFields,
	shaderTypeNodes,
	shaderTypeOf,
} from "./typeNodes";

export function shaderField(name: string, type: ShaderType): ShaderField {
	let f = new ShaderField();
	f.name = name;
	f.type = type;
	return f;
}

// The type of a field of an interface struct: a uniform block member, attribute, varying or output.
export function interfaceMemberType(nodes: ShaderTypeNodes, t: Node, name: string):
	Result<ShaderType, string> {
	const array = t.kind == NodeKind.TypeArray ? t as TypeArrayData : null;
	if (isAuthorStructOf(nodes, array == null ? t : array.typExprElement)) {
		return Result.err("interface field '" + name + "' is a struct: a uniform block member, " +
			"attribute, varying or output is a scalar, vector or matrix");
	}
	const sized = array != null && array.typExprSize > 0;
	const own = shaderTypeOf(nodes, sized ? array.typExprElement : t);
	if (own == null) { return Result.err(notAShaderValue()); }
	return Result.ok(sized ? arrayType(own, array.typExprSize as int32) : own);
}

export function blockMemberOf(nodes: ShaderTypeNodes, fields: TypeObjectData, k: int32):
	Result<ShaderField, string> {
	const name = fields.typExprFieldNames[k];
	const own = interfaceMemberType(nodes, fields.typExprFieldTypes[k], name);
	if (!own.ok) { return Result.err(own.error); }
	return Result.ok(shaderField(name, own.value));
}

// The struct a shader declares as a uniform block, built as the lowering of a binding field builds
// it: one struct and one UniformBlock resource at index 0, ready for uniformBlockLayout.
export function uniformBlockOf(registry: Node, block: Node): Result<ShaderModule, string> {
	const nodes = shaderTypeNodes(registry);
	const fields = objectFields(block);
	if (fields == null) { return Result.err("a uniform block is a struct"); }
	let layout = new ShaderStruct();
	layout.name = fields.typExprTypeName;
	for (let k = 0; k < fields.typExprFieldNames.length; k++) {
		const member = blockMemberOf(nodes, fields, k as int32);
		if (!member.ok) {
			return Result.err("uniform member '" + fields.typExprFieldNames[k] + "': " +
				member.error);
		}
		layout.members.push(member.value);
	}
	let m = new ShaderModule();
	m.structs.push(layout);
	let r = new ShaderResource();
	r.kind = ResourceKind.UniformBlock;
	r.name = layout.name;
	r.type = structType(0);
	m.resources.push(r);
	return Result.ok(m);
}
