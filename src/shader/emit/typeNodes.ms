import {
	Node,
	NodeKind,
	TypeArrayData,
	TypeKind,
	TypeObjectData,
	getTypeImpl,
	sameType,
	typeKind,
} from "std/meta";
import {
	AtomicExchangeI32,
	AtomicExchangeU32,
	AtomicI32,
	AtomicU32,
	FrexpResultF32,
	FrexpResultVec2f,
	FrexpResultVec3f,
	FrexpResultVec4f,
	Mat2x2f,
	Mat2x3f,
	Mat2x4f,
	Mat3x3f,
	Mat4x4f,
	Mat3x2f,
	Mat3x4f,
	Mat4x2f,
	Mat4x3f,
	ModfResultF32,
	ModfResultVec2f,
	ModfResultVec3f,
	ModfResultVec4f,
	Vec2b,
	Vec2f,
	Vec2i,
	Vec2u,
	Vec3b,
	Vec3f,
	Vec3i,
	Vec3u,
	Vec4b,
	Vec4f,
	Vec4i,
	Vec4u,
} from "../std";
import {
	ShaderType,
	ScalarKind,
	arrayType,
	atomicType,
	exchangeResultType,
	frexpResultType,
	matrixType,
	modfResultType,
	scalarType,
	vectorType,
} from "../ir";

export function notAShaderValue(): string {
	return "a shader value is float32, int32, uint32, boolean, a ./std vector or matrix, " +
		"or a struct of those";
}

export class ShaderTypeNodes {
	vocabulary: string = "";
	atomics: Node[] = [];
	exchanges: Node[] = [];
	modfs: Node[] = [];
	frexps: Node[] = [];
	vectors: Node[] = [];
	vectorNames: string[] = [];
	firstMatrix: int32 = 0;
}

// One field per std type the lowering recognises, in the order shaderTypeNodes reads them. A macro
// reads a std type's node only from its own body, so the macros that need them hand this struct's.
export struct ShaderTypeRegistry {
	atomicI32: AtomicI32;
	atomicU32: AtomicU32;
	exchangeI32: AtomicExchangeI32;
	exchangeU32: AtomicExchangeU32;
	modfF32: ModfResultF32;
	modfVec2f: ModfResultVec2f;
	modfVec3f: ModfResultVec3f;
	modfVec4f: ModfResultVec4f;
	frexpF32: FrexpResultF32;
	frexpVec2f: FrexpResultVec2f;
	frexpVec3f: FrexpResultVec3f;
	frexpVec4f: FrexpResultVec4f;
	vec2f: Vec2f;
	vec3f: Vec3f;
	vec4f: Vec4f;
	vec2i: Vec2i;
	vec3i: Vec3i;
	vec4i: Vec4i;
	vec2u: Vec2u;
	vec3u: Vec3u;
	vec4u: Vec4u;
	vec2b: Vec2b;
	vec3b: Vec3b;
	vec4b: Vec4b;
	mat2x2f: Mat2x2f;
	mat3x3f: Mat3x3f;
	mat4x4f: Mat4x4f;
	mat2x3f: Mat2x3f;
	mat2x4f: Mat2x4f;
	mat3x2f: Mat3x2f;
	mat3x4f: Mat3x4f;
	mat4x2f: Mat4x2f;
	mat4x3f: Mat4x3f;
}

// The folder std/ beside std.ms, whose modules are the vocabulary with std.ms itself. A module path
// is written with '/' on every host.
function vocabularyOf(modulePath: string): string {
	const folder = modulePath.endsWith("/std.ms") ?
		modulePath.slice(0, modulePath.length - ".ms".length) :
		modulePath.slice(0, modulePath.lastIndexOf("/"));
	if (!folder.endsWith("/std")) {
		throw new Error("internal: a shader std type is declared in " + modulePath);
	}
	return folder;
}

export function inVocabulary(this nodes: ShaderTypeNodes, modulePath: string): boolean {
	return modulePath == nodes.vocabulary + ".ms" || modulePath.startsWith(nodes.vocabulary + "/");
}

function typesFrom(types: Node[], first: int32, count: int32): Node[] {
	let out: Node[] = [];
	for (let i = first; i < first + count; i++) { out.push(types[i]); }
	return out;
}

function groupStart(names: string[], first: string): int32 {
	const at = names.indexOf(first);
	if (at < 0) { throw new Error("ShaderTypeRegistry has no field " + first); }
	return at as int32;
}

export function shaderTypeNodes(registry: Node): ShaderTypeNodes {
	const fields = objectFields(registry)!;
	const types = fields.typExprFieldTypes;
	const names = fields.typExprFieldNames;
	const atomics = groupStart(names, "atomicI32");
	const exchanges = groupStart(names, "exchangeI32");
	const modfs = groupStart(names, "modfF32");
	const frexps = groupStart(names, "frexpF32");
	const vectors = groupStart(names, "vec2f");
	const matrices = groupStart(names, "mat2x2f");
	if (!(atomics < exchanges && exchanges < modfs && modfs < frexps && frexps < vectors &&
		vectors <= matrices)) {
		throw new Error("internal: ShaderTypeRegistry groups are out of order");
	}
	let nodes = new ShaderTypeNodes();
	nodes.vocabulary = vocabularyOf(types[0].resolvedSym!.modulePath);
	nodes.atomics = typesFrom(types, atomics, exchanges - atomics);
	nodes.exchanges = typesFrom(types, exchanges, modfs - exchanges);
	nodes.modfs = typesFrom(types, modfs, frexps - modfs);
	nodes.frexps = typesFrom(types, frexps, vectors - frexps);
	nodes.vectors = typesFrom(types, vectors, (types.length - vectors) as int32);
	nodes.vectorNames = names.slice(vectors);
	nodes.firstMatrix = matrices - vectors;
	return nodes;
}

function scalarOfLetter(name: string, letter: string): ScalarKind {
	if (letter == "f") { return ScalarKind.F32; }
	if (letter == "i") { return ScalarKind.I32; }
	if (letter == "u") { return ScalarKind.U32; }
	if (letter == "b") { return ScalarKind.Bool; }
	throw new Error("internal: ShaderTypeRegistry field " + name + " has no scalar letter f, i, u or b");
}

function dimensionAt(name: string, at: int32): int32 {
	const digit = "234".indexOf(name.slice(at, at + 1));
	if (digit < 0) {
		throw new Error("internal: ShaderTypeRegistry field " + name + " has no dimension 2, 3 or 4 at " + at);
	}
	return (digit + 2) as int32;
}

export function vectorAt(nodes: ShaderTypeNodes, i: number): ShaderType {
	const name = nodes.vectorNames[i];
	const leading = dimensionAt(name, 3);
	if (i >= nodes.firstMatrix) { return matrixType(leading, dimensionAt(name, 5)); }
	return vectorType(scalarOfLetter(name, name.slice(4, 5)), leading);
}

export function predeclaredTypeOf(nodes: ShaderTypeNodes, t: Node): ShaderType | null {
	for (let i = 0; i < nodes.atomics.length; i++) {
		const scalar: ScalarKind = i == 0 ? ScalarKind.I32 : ScalarKind.U32;
		if (sameType(t, nodes.atomics[i])) { return atomicType(scalar); }
		if (sameType(t, nodes.exchanges[i])) { return exchangeResultType(scalar); }
	}
	for (let i = 0; i < nodes.modfs.length; i++) {
		if (sameType(t, nodes.modfs[i])) { return modfResultType((i + 1) as int32); }
		if (sameType(t, nodes.frexps[i])) { return frexpResultType((i + 1) as int32); }
	}
	return null;
}

// Null when the type is no shader value.
export function shaderTypeOf(nodes: ShaderTypeNodes, t: Node): ShaderType | null {
	const predeclared = predeclaredTypeOf(nodes, t);
	if (predeclared != null) { return predeclared; }
	match (typeKind(t)) {
		TypeKind.Float32 => { return scalarType(ScalarKind.F32); },
		TypeKind.Int32 => { return scalarType(ScalarKind.I32); },
		TypeKind.Uint32 => { return scalarType(ScalarKind.U32); },
		TypeKind.Boolean => { return scalarType(ScalarKind.Bool); },
		TypeKind.SizedArray => {
			const array = getTypeImpl(t) as TypeArrayData;
			const element = shaderTypeOf(nodes, array.typExprElement);
			return element == null ? null : arrayType(element, array.typExprSize as int32);
		},
		_ => {},
	}
	for (let i = 0; i < nodes.vectors.length; i++) {
		if (sameType(t, nodes.vectors[i])) { return vectorAt(nodes, i); }
	}
	return null;
}

export function objectFields(t: Node | null): TypeObjectData | null {
	if (t == null) { return null; }
	const fields = getTypeImpl(t);
	return fields != null && fields.kind == NodeKind.TypeObject ? fields as TypeObjectData : null;
}

export function isAuthorStructOf(nodes: ShaderTypeNodes, t: Node | null): boolean {
	if (t == null || objectFields(t) == null) { return false; }
	return t.resolvedSym != null && !nodes.inVocabulary(t.resolvedSym.modulePath);
}
