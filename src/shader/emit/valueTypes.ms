import {
	MemberExprData,
	Node,
	NodeKind,
	TypeArrayData,
	TypeKind,
	TypeObjectData,
	getType,
	getTypeImpl,
	sameType,
	typeKind,
} from "std/meta";
import {
	DeclarationKind,
	ScalarKind,
	ShaderStruct,
	ShaderType,
	ShaderTypeKind,
	arrayType,
	samplerType,
	scalarType,
	structType,
	textureType,
} from "../ir";
import { rowOf } from "./bindingNodes";
import { checkName, isGlslIdentifier } from "./claims";
import { Lowering, declare } from "./lowering";
import { shaderField } from "./members";
import { fail } from "./refusal";
import { isInterface } from "./stageEntry";
import {
	isAuthorStructOf,
	notAShaderValue,
	predeclaredTypeOf,
	shaderTypeOf,
	vectorAt,
} from "./typeNodes";

export function isType(n: Node, t: Node | null): boolean {
	if (t == null) { return false; }
	const own = getType(n);
	return own != null && sameType(own, t);
}

export function kindOf(n: Node): TypeKind { return typeKind(getType(n)); }

export function isInteger(t: ShaderType): boolean {
	return (t.kind == ShaderTypeKind.Scalar || t.kind == ShaderTypeKind.Vector) &&
		(t.scalar == ScalarKind.I32 || t.scalar == ScalarKind.U32);
}

export function isAuthorStruct(this l: Lowering, t: Node | null): boolean {
	return isAuthorStructOf(l.types, t);
}

export function matrixColumns(this l: Lowering, n: Node): boolean {
	if (n.kind != NodeKind.MemberExpr) { return false; }
	const member = n as MemberExprData;
	if (member.property != "columns") { return false; }
	const t = getType(member.object);
	for (let i = l.types.firstMatrix; i < l.types.vectors.length; i++) {
		if (t != null && sameType(t, l.types.vectors[i])) { return true; }
	}
	return false;
}

export @comptime function glslType(this l: Lowering, t: Node | null, at: Node): ShaderType {
	if (t == null) { fail(at, "the expression has no type"); }
	const found = shaderTypeOf(l.types, t);
	if (found == null) { fail(at, notAShaderValue()); }
	return found;
}

export @comptime function looseType(this l: Lowering, t: Node | null): ShaderType {
	if (t == null) { return new ShaderType(); }
	match (typeKind(t)) {
		TypeKind.Float32 | TypeKind.Float64 => { return scalarType(ScalarKind.F32); },
		TypeKind.Int32 => { return scalarType(ScalarKind.I32); },
		TypeKind.Uint32 => { return scalarType(ScalarKind.U32); },
		TypeKind.Boolean => { return scalarType(ScalarKind.Bool); },
		TypeKind.SizedArray => {
			const array = t as TypeArrayData;
			return arrayType(l.looseType(array.typExprElement), array.typExprSize as int32);
		},
		_ => {},
	}
	for (let i = 0; i < l.types.vectors.length; i++) {
		if (sameType(t, l.types.vectors[i])) { return vectorAt(l.types, i); }
	}
	const texture = rowOf(l.bindingNodes.textures, t);
	if (texture != null) { return textureType(texture.shape, texture.texel); }
	if (sameType(t, l.bindingNodes.sampler) || sameType(t, l.bindingNodes.comparison)) {
		return samplerType();
	}
	const predeclared = predeclaredTypeOf(l.types, t);
	if (predeclared != null) { return predeclared; }
	if (l.isAuthorStruct(t)) {
		return structType(l.entry.isInterface(t) ? l.knownStruct(t) : l.structIndex(t, t));
	}
	if (typeKind(t) != TypeKind.Void) {
		fail(t, "a shader has no type for a " + typeKind(t).toString());
	}
	return new ShaderType();
}

export @comptime function valueType(this l: Lowering, t: Node | null, at: Node): ShaderType {
	if (t != null && typeKind(t) == TypeKind.SizedArray) {
		const array = t as TypeArrayData;
		return arrayType(l.valueType(array.typExprElement, at), array.typExprSize as int32);
	}
	return t != null && l.isAuthorStruct(t) ? structType(l.structIndex(t, at)) : l.glslType(t, at);
}

function knownStruct(this l: Lowering, t: Node): int32 {
	const known = l.structNodes.find((s) => sameType(t, s.type));
	return known == null ? -1 : known.index;
}

export @comptime function structIndex(this l: Lowering, t: Node, at: Node): int32 {
	const known = l.knownStruct(t);
	if (known >= 0) { return known; }
	const fields = getTypeImpl(t) as TypeObjectData;
	const typeName = fields.typExprTypeName;
	if (l.entry.isInterface(t)) {
		fail(at, "'" + typeName + "' is a stage interface struct, read one field at a time");
	}
	let s = new ShaderStruct();
	s.name = typeName;
	for (let f = 0; f < fields.typExprFieldNames.length; f++) {
		const name = fields.typExprFieldNames[f];
		const ft = fields.typExprFieldTypes[f];
		const element = ft.kind == NodeKind.TypeArray ? (ft as TypeArrayData).typExprElement : ft;
		if (sameType(element, l.bindingNodes.texture2d) ||
			sameType(element, l.bindingNodes.sampler)) {
			fail(at, "struct '" + typeName + "' holds the texture or sampler '" + name +
				"': a GLSL struct holds values, so a binding is passed on its own");
		}
		if (!isGlslIdentifier(name)) {
			fail(at, "field '" + name + "' of struct '" + typeName + "' is no GLSL name");
		}
		s.members.push(shaderField(name, l.valueType(ft, at)));
	}
	checkName(typeName, at);
	const index = l.module.structs.length as int32;
	l.module.structs.push(s);
	l.declare(DeclarationKind.Struct, index);
	l.structNodes.push({ type: t, index: index });
	return index;
}
