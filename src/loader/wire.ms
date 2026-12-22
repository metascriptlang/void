// A value as a page and its Worker hand it over: its numbers in one row, and its texts and arrays of
// numbers as bytes, in the order of its type's fields. Both programs are built from the same sources, so
// the type is the format, and a field added to it crosses with no line written here.

import {
	Node, NodeKind, TypeArrayData, TypeGenericData, TypeKind, TypeObjectData, TypeUnionData, bindSym, createNodeAt,
	getTypeImpl, typeKind,
} from "std/meta";

export class WireWriter {
	numbers: Vec<float64> = [];
	give: (from: Readonly<Ptr<uint8>>, size: int32) => void;

	constructor(give: (from: Readonly<Ptr<uint8>>, size: int32) => void) { this.give = give; }

	number(value: float64): void { this.numbers.push(value); }

	flag(value: boolean): void { this.number(value ? 1.0 : 0.0); }

	text(value: string): void {
		const bytes = value.asBytes();
		this.number(bytes.length as float64);
		if (bytes.length > 0) { this.give(bytes as Readonly<Ptr<uint8>>, bytes.length as int32); }
	}
}

export class WireReader {
	numbers: Vec<float64>;
	at: int32 = 0;
	take: (to: Ptr<uint8>, size: int32) => void;

	constructor(sink numbers: Vec<float64>, take: (to: Ptr<uint8>, size: int32) => void) {
		this.numbers = numbers;
		this.take = take;
	}

	number(): float64 { return this.numbers[this.at++]; }

	flag(): boolean { return this.number() != 0.0; }

	text(): string {
		const length = this.number() as int32;
		if (length == 0) { return ""; }
		let bytes: Vec<uint8> = new Array(length);
		this.take((bytes as Span<uint8>) as Ptr<uint8>, length);
		return bytes.asString();
	}
}

export function writeNumbers<T>(out: WireWriter, values: Readonly<Span<T>>): void {
	out.number(values.length as float64);
	if (values.length == 0) { return; }
	out.give((values as Readonly<Ptr<T>>) as Readonly<Ptr<uint8>>, (values.length as int32) * (sizeof(T) as int32));
}

export function writeValues<T>(out: WireWriter, values: Readonly<Span<T>>): void {
	out.number(values.length as float64);
	for (let i = 0; i < values.length; i++) { wireWrite(out, values[i]); }
}

export function writeMaybe<T>(out: WireWriter, value: Readonly<T | null>): void {
	out.flag(value !== null);
	if (value !== null) { wireWrite(out, value); }
}

export function writeMaybes<T>(out: WireWriter, values: Readonly<Span<T | null>>): void {
	out.number(values.length as float64);
	for (let i = 0; i < values.length; i++) { writeMaybe(out, values[i]); }
}

export function readNumbers<T>(from: WireReader, witness: T | null): Vec<T> {
	const length = from.number() as int32;
	let values: Vec<T> = new Array(length);
	if (length > 0) { from.take(((values as Span<T>) as Ptr<T>) as Ptr<uint8>, length * (sizeof(T) as int32)); }
	return move values;
}

export function readNumberList<T>(from: WireReader, witness: T | null): T[] {
	const length = from.number() as int32;
	const values: T[] = new Array(length);
	if (length > 0) { from.take(((values as Span<T>) as Ptr<T>) as Ptr<uint8>, length * (sizeof(T) as int32)); }
	return values;
}

export function readValues<T>(from: WireReader, witness: T | null): Vec<T> {
	const length = from.number() as int32;
	let values: Vec<T> = [];
	for (let i = 0; i < length; i++) { values.push(wireRead(from, witness)); }
	return move values;
}

export function readValueList<T>(from: WireReader, witness: T | null): T[] {
	const length = from.number() as int32;
	const values: T[] = [];
	for (let i = 0; i < length; i++) { values.push(wireRead(from, witness)); }
	return values;
}

export function readMaybe<T>(from: WireReader, witness: T | null): T | null {
	if (!from.flag()) { return null; }
	const value: T = wireRead(from, witness);
	return value;
}

export function readMaybes<T>(from: WireReader, witness: T | null): Vec<T | null> {
	const length = from.number() as int32;
	let values: Vec<T | null> = [];
	for (let i = 0; i < length; i++) { values.push(readMaybe(from, witness)); }
	return move values;
}

// For a macro argument that is a call, which each field would make again.
export function writeWhole<T>(out: WireWriter, value: Readonly<T>): void { wireWrite(out, value); }

export function readWhole<T>(from: WireReader, witness: T | null): T { return wireRead(from, witness); }

export function readEnum<T>(from: WireReader, witness: T | null): T { return (from.number() as int32) as T; }

function shapeOf(type: Node): Node {
	const shape = getTypeImpl(type);
	if (shape == null) { throw new Error("wire: a type without a checked implementation"); }
	return shape.kind == NodeKind.TypeGeneric ? shapeOf((shape as TypeGenericData).typExprArgs[0]) : shape;
}

// X of `X | null`, else null.
function presentOf(shape: Node): Node | null {
	if (shape.kind != NodeKind.TypeUnion) { return null; }
	const present: Node[] = [];
	for (const member of (shape as TypeUnionData).typExprMembers) {
		if (typeKind(member) != TypeKind.Null) { present.push(member); }
	}
	return present.length == 1 ? present[0] : null;
}

// The numbers a float64 holds exactly; "" for any other type.
function numberName(shape: Node): string {
	return match (typeKind(shape)) {
		TypeKind.Int8 => "int8",
		TypeKind.Int16 => "int16",
		TypeKind.Int32 => "int32",
		TypeKind.Uint8 => "uint8",
		TypeKind.Uint16 => "uint16",
		TypeKind.Uint32 => "uint32",
		TypeKind.Float32 => "float32",
		TypeKind.Float64 | TypeKind.Number => "float64",
		_ => "",
	};
}

function refusal(name: string): Error {
	return new Error(`wire: ${name} is not a number of 32 bits or a float64, a boolean, a text, an enum, a struct, an array of them, nor one of them or null`);
}

function call(at: Node, callee: Node, args: Node[]): Node {
	return createNodeAt(NodeKind.CallExpr, { callee: callee, arguments: args }, at.location);
}

function method(object: Node, name: string, args: Node[]): Node {
	return call(object, createNodeAt(NodeKind.MemberExpr, { object: object, property: name, isOptional: false }, object.location), args);
}

function converted(value: Node, to: string): Node {
	return createNodeAt(NodeKind.TypeAssertion, { asExpr: value, asType: to }, value.location);
}

function writes(out: Node, value: Node, type: Node, name: string): Node[] {
	const shape = shapeOf(type);
	if (numberName(shape) != "") { return [method(out, "number", [converted(value, "float64")])]; }
	if (typeKind(shape) == TypeKind.String) { return [method(out, "text", [value])]; }
	if (typeKind(shape) == TypeKind.Boolean) { return [method(out, "flag", [value])]; }
	if (shape.kind == NodeKind.EnumDecl) { return [method(out, "number", [converted(converted(value, "int32"), "float64")])]; }
	if (presentOf(shape) != null) { return [call(out, bindSym("writeMaybe")!, [out, value])]; }
	if (shape.kind == NodeKind.TypeArray) {
		const element = shapeOf((shape as TypeArrayData).typExprElement);
		if (numberName(element) != "") { return [call(out, bindSym("writeNumbers")!, [out, value])]; }
		if (presentOf(element) != null) { return [call(out, bindSym("writeMaybes")!, [out, value])]; }
		return [call(out, bindSym("writeValues")!, [out, value])];
	}
	if (shape.kind != NodeKind.TypeObject) { throw refusal(name); }
	const fields = shape as TypeObjectData;
	const steps: Node[] = [];
	for (let i = 0; i < fields.typExprFieldNames.length; i++) {
		const field = fields.typExprFieldNames[i];
		const member: Node = createNodeAt(NodeKind.MemberExpr, { object: value, property: field, isOptional: false }, value.location);
		for (const step of writes(out, member, fields.typExprFieldTypes[i], field)) { steps.push(step); }
	}
	return steps;
}

// Writes `value` to a WireWriter, field after field.
export macro wireWrite(out: Node, value: Node): Node {
	if (out.kind == NodeKind.CallExpr || value.kind == NodeKind.CallExpr) {
		return call(out, bindSym("writeWhole")!, [out, value]);
	}
	const steps: Node[] = [];
	for (const step of writes(out, value, value, "the value")) {
		steps.push(createNodeAt(NodeKind.ExprStmt, { expr: step }, value.location));
	}
	return createNodeAt(NodeKind.SpliceMany, { spliceNodes: steps }, value.location);
}

function reads(from: Node, type: Node, name: string): Node {
	const helper = (callee: Node): Node =>
		call(from, callee, [from, createNodeAt(NodeKind.NullLiteral, { nullPlaceholder: true }, from.location)]);
	const shape = shapeOf(type);
	if (numberName(shape) != "") { return converted(method(from, "number", []), numberName(shape)); }
	if (typeKind(shape) == TypeKind.String) { return method(from, "text", []); }
	if (typeKind(shape) == TypeKind.Boolean) { return method(from, "flag", []); }
	if (shape.kind == NodeKind.EnumDecl) { return helper(bindSym("readEnum")!); }
	if (presentOf(shape) != null) { return helper(bindSym("readMaybe")!); }
	if (shape.kind == NodeKind.TypeArray) {
		const element = shapeOf((shape as TypeArrayData).typExprElement);
		const owned = typeKind(type) == TypeKind.Array;
		if (numberName(element) != "") { return helper(owned ? bindSym("readNumbers")! : bindSym("readNumberList")!); }
		if (presentOf(element) == null) { return helper(owned ? bindSym("readValues")! : bindSym("readValueList")!); }
		if (owned) { return helper(bindSym("readMaybes")!); }
	}
	if (shape.kind != NodeKind.TypeObject) { throw refusal(name); }
	const fields = shape as TypeObjectData;
	const values: Node[] = [];
	for (let i = 0; i < fields.typExprFieldNames.length; i++) {
		values.push(reads(from, fields.typExprFieldTypes[i], fields.typExprFieldNames[i]));
	}
	return createNodeAt(NodeKind.ObjectLiteral, { keys: fields.typExprFieldNames, properties: values, keyLocations: [] }, from.location);
}

// The value `witness` (null as T | null) names, as wireWrite wrote it.
export macro wireRead(from: Node, witness: Node): Node {
	if (from.kind == NodeKind.CallExpr) { return call(from, bindSym("readWhole")!, [from, witness]); }
	const shape = shapeOf(witness);
	return reads(from, presentOf(shape) ?? shape, "the value");
}
