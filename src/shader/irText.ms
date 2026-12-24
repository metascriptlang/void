// A lowered module leaves the glsl macro as text (glslIr) and is read back where it is printed
// for a target. Each record is a JSON array of its fields in declaration order, an enum is its
// ordinal: inside a macro, jsonStringify of the IR stops msc
// (~/metascript/.inbox/compiler/2026-10-28-macro-json-stringify-undefined-json-value-of.md)
// and an enum's toString() is its ordinal.

import {
	Access,
	AssignOp,
	BinaryOp,
	Builtin,
	ConditionKind,
	DeclarationKind,
	ExprKind,
	FeatureCondition,
	Interpolation,
	Intrinsic,
	IoDirection,
	ResourceKind,
	SampleType,
	SamplerType,
	Sampling,
	ScalarKind,
	ShaderCase,
	ShaderConstant,
	ShaderDeclaration,
	ShaderEntry,
	ShaderExpr,
	ShaderField,
	ShaderFunction,
	ShaderIo,
	ShaderModule,
	ShaderResource,
	ShaderStage,
	ShaderStmt,
	ShaderStruct,
	ShaderType,
	ShaderTypeKind,
	StmtKind,
	TexelFormat,
	TextureShape,
	UnaryOp,
} from "./ir";

function quoted(s: string): string { return "\"" + s + "\""; }

function record(parts: string[]): string { return "[" + parts.join(",") + "]"; }

function numbers(list: int32[]): string { return record(list.map((n) => String(n))); }

function typeText(t: ShaderType): string {
	return record([
		String(t.kind as int32),
		String(t.scalar as int32),
		String(t.rows),
		String(t.columns),
		String(t.length),
		record(t.element.map((e) => typeText(e))),
		String(t.structIndex),
		String(t.shape as int32),
		String(t.format as int32),
		String(t.access as int32),
	]);
}

function conditionText(c: FeatureCondition): string {
	return record([
		String(c.kind as int32),
		quoted(c.feature),
		record(c.operands.map((o) => conditionText(o))),
	]);
}

function exprText(e: ShaderExpr): string {
	return record([
		String(e.kind as int32),
		typeText(e.type),
		String(e.value),
		String(e.index),
		String(e.member),
		String(e.unary as int32),
		String(e.binary as int32),
		String(e.intrinsic as int32),
		numbers(e.components),
		e.rgba ? "true" : "false",
		record(e.operands.map((o) => exprText(o))),
	]);
}

function stmtsText(list: ShaderStmt[]): string { return record(list.map((s) => stmtText(s))); }

function caseText(k: ShaderCase): string {
	return record([
		record(k.labels.map((l) => exprText(l))),
		k.isDefault ? "true" : "false",
		stmtsText(k.body),
	]);
}

function stmtText(s: ShaderStmt): string {
	return record([
		String(s.kind as int32),
		String(s.local),
		String(s.assign as int32),
		exprText(s.target),
		exprText(s.expr),
		conditionText(s.condition),
		stmtsText(s.init),
		stmtsText(s.update),
		stmtsText(s.body),
		stmtsText(s.otherwise),
		record(s.cases.map((k) => caseText(k))),
	]);
}

function fieldsText(list: ShaderField[]): string {
	return record(list.map((f) => record([quoted(f.name), typeText(f.type)])));
}

function resourceText(r: ShaderResource): string {
	return record([
		String(r.kind as int32),
		quoted(r.name),
		String(r.group),
		String(r.binding),
		typeText(r.type),
		String(r.access as int32),
		String(r.sampleType as int32),
		String(r.samplerType as int32),
		conditionText(r.condition),
	]);
}

function ioText(io: ShaderIo): string {
	return record([
		quoted(io.name),
		String(io.stage as int32),
		String(io.direction as int32),
		typeText(io.type),
		String(io.location),
		String(io.builtin as int32),
		String(io.interpolation as int32),
		String(io.sampling as int32),
		conditionText(io.condition),
	]);
}

function functionText(f: ShaderFunction): string {
	return record([
		quoted(f.name),
		fieldsText(f.params),
		fieldsText(f.locals),
		typeText(f.result),
		stmtsText(f.body),
		conditionText(f.condition),
	]);
}

export function irText(m: ShaderModule): string {
	return record([
		record(m.features.map((f) => quoted(f))),
		record(m.structs.map((s) => record([quoted(s.name), fieldsText(s.members)]))),
		record(m.constants.map((c) => record([quoted(c.name), typeText(c.type),
			exprText(c.value)]))),
		record(m.resources.map((r) => resourceText(r))),
		record(m.ios.map((io) => ioText(io))),
		record(m.functions.map((f) => functionText(f))),
		record(m.entries.map((e) => record([quoted(e.name), String(e.stage as int32),
			String(e.functionIndex), numbers(e.workgroupSize)]))),
		record(m.declarations.map((d) => record([String(d.kind as int32), String(d.index)]))),
		fieldsText(m.workgroups),
	]);
}

// The module is read straight from the text, with no tree of it in between, as Heaps reads a compiled
// shader (hxsl/Serializer.hx:25-36, 489 @61ac399b).
class Reader {
	text: string;
	at: int32 = 0;
	first: boolean = true;
	error: string = "";

	constructor(text: string) { this.text = text; }
}

function wrong(r: Reader, expected: string): void {
	if (r.error == "") { r.error = `irText: expected ${expected} at byte ${r.at}`; }
}

function take(r: Reader, byte: int32, expected: string): void {
	if (r.text.byteAt(r.at) == byte) { r.at++; } else { wrong(r, expected); }
}

function separate(r: Reader): void {
	if (r.first) { r.first = false; } else { take(r, ",".code, "a comma"); }
}

function open(r: Reader): void {
	separate(r);
	take(r, "[".code, "a record");
	r.first = true;
}

function close(r: Reader): void {
	take(r, "]".code, "the end of a record");
	r.first = false;
}

function listOf<T>(r: Reader, read: (r: Reader) => T): T[] {
	let out: T[] = [];
	open(r);
	while (r.error == "" && r.text.byteAt(r.at) != "]".code) { out.push(read(r)); }
	close(r);
	return out;
}

function digits(r: Reader): float64 {
	let value: float64 = 0.0;
	while (true) {
		const digit = r.text.byteAt(r.at) - "0".code;
		if (digit < 0 || digit > 9) { return value; }
		value = value * 10.0 + digit;
		r.at++;
	}
}

function intOf(r: Reader): int32 {
	separate(r);
	const negative = r.text.byteAt(r.at) == "-".code;
	if (negative) { r.at++; }
	const start = r.at;
	const value = digits(r) as int32;
	if (r.at == start) { wrong(r, "an integer"); }
	return negative ? -value : value;
}

function until(r: Reader, byte: int32): string {
	const start = r.at;
	while (r.at < r.text.byteLength && r.text.byteAt(r.at) != byte) { r.at++; }
	return r.text.byteSlice(start, r.at);
}

const EXACT_DIGITS: int32 = 15;

function floatOf(r: Reader): float64 {
	separate(r);
	const start = r.at;
	const whole = digits(r);
	const count = r.at - start;
	if (count > 0 && count <= EXACT_DIGITS && r.text.byteAt(r.at) == ",".code) { return whole; }
	r.at = start;
	const value = until(r, ",".code).parseFloat();
	if (Number.isNaN(value)) { wrong(r, "a number"); }
	return value;
}

function textOf(r: Reader): string {
	separate(r);
	take(r, "\"".code, "a string");
	const text = until(r, "\"".code);
	take(r, "\"".code, "the end of a string");
	return text;
}

function flagOf(r: Reader): boolean {
	separate(r);
	const on = r.text.byteAt(r.at) == "t".code;
	if (!on && r.text.byteAt(r.at) != "f".code) { wrong(r, "a boolean"); }
	r.at += on ? 4 : 5;
	return on;
}

function readType(r: Reader): ShaderType {
	let t = new ShaderType();
	open(r);
	t.kind = intOf(r) as ShaderTypeKind;
	t.scalar = intOf(r) as ScalarKind;
	t.rows = intOf(r);
	t.columns = intOf(r);
	t.length = intOf(r);
	t.element = listOf(r, (r) => readType(r));
	t.structIndex = intOf(r);
	t.shape = intOf(r) as TextureShape;
	t.format = intOf(r) as TexelFormat;
	t.access = intOf(r) as Access;
	close(r);
	return t;
}

function readCondition(r: Reader): FeatureCondition {
	let c = new FeatureCondition();
	open(r);
	c.kind = intOf(r) as ConditionKind;
	c.feature = textOf(r);
	c.operands = listOf(r, (r) => readCondition(r));
	close(r);
	return c;
}

function readExpr(r: Reader): ShaderExpr {
	let e = new ShaderExpr();
	open(r);
	e.kind = intOf(r) as ExprKind;
	e.type = readType(r);
	e.value = floatOf(r);
	e.index = intOf(r);
	e.member = intOf(r);
	e.unary = intOf(r) as UnaryOp;
	e.binary = intOf(r) as BinaryOp;
	e.intrinsic = intOf(r) as Intrinsic;
	e.components = listOf(r, (r) => intOf(r));
	e.rgba = flagOf(r);
	e.operands = listOf(r, (r) => readExpr(r));
	close(r);
	return e;
}

function readStmts(r: Reader): ShaderStmt[] {
	return listOf(r, (r) => readStmt(r));
}

function readCase(r: Reader): ShaderCase {
	let k = new ShaderCase();
	open(r);
	k.labels = listOf(r, (r) => readExpr(r));
	k.isDefault = flagOf(r);
	k.body = readStmts(r);
	close(r);
	return k;
}

function readStmt(r: Reader): ShaderStmt {
	let s = new ShaderStmt();
	open(r);
	s.kind = intOf(r) as StmtKind;
	s.local = intOf(r);
	s.assign = intOf(r) as AssignOp;
	s.target = readExpr(r);
	s.expr = readExpr(r);
	s.condition = readCondition(r);
	s.init = readStmts(r);
	s.update = readStmts(r);
	s.body = readStmts(r);
	s.otherwise = readStmts(r);
	s.cases = listOf(r, (r) => readCase(r));
	close(r);
	return s;
}

function readField(r: Reader): ShaderField {
	let field = new ShaderField();
	open(r);
	field.name = textOf(r);
	field.type = readType(r);
	close(r);
	return field;
}

function readFields(r: Reader): ShaderField[] { return listOf(r, (r) => readField(r)); }

function readStruct(r: Reader): ShaderStruct {
	let s = new ShaderStruct();
	open(r);
	s.name = textOf(r);
	s.members = readFields(r);
	close(r);
	return s;
}

function readConstant(r: Reader): ShaderConstant {
	let c = new ShaderConstant();
	open(r);
	c.name = textOf(r);
	c.type = readType(r);
	c.value = readExpr(r);
	close(r);
	return c;
}

function readResource(r: Reader): ShaderResource {
	let res = new ShaderResource();
	open(r);
	res.kind = intOf(r) as ResourceKind;
	res.name = textOf(r);
	res.group = intOf(r);
	res.binding = intOf(r);
	res.type = readType(r);
	res.access = intOf(r) as Access;
	res.sampleType = intOf(r) as SampleType;
	res.samplerType = intOf(r) as SamplerType;
	res.condition = readCondition(r);
	close(r);
	return res;
}

function readIo(r: Reader): ShaderIo {
	let io = new ShaderIo();
	open(r);
	io.name = textOf(r);
	io.stage = intOf(r) as ShaderStage;
	io.direction = intOf(r) as IoDirection;
	io.type = readType(r);
	io.location = intOf(r);
	io.builtin = intOf(r) as Builtin;
	io.interpolation = intOf(r) as Interpolation;
	io.sampling = intOf(r) as Sampling;
	io.condition = readCondition(r);
	close(r);
	return io;
}

function readFunction(r: Reader): ShaderFunction {
	let fn = new ShaderFunction();
	open(r);
	fn.name = textOf(r);
	fn.params = readFields(r);
	fn.locals = readFields(r);
	fn.result = readType(r);
	fn.body = readStmts(r);
	fn.condition = readCondition(r);
	close(r);
	return fn;
}

function readEntry(r: Reader): ShaderEntry {
	let e = new ShaderEntry();
	open(r);
	e.name = textOf(r);
	e.stage = intOf(r) as ShaderStage;
	e.functionIndex = intOf(r);
	e.workgroupSize = listOf(r, (r) => intOf(r));
	close(r);
	return e;
}

function readDeclaration(r: Reader): ShaderDeclaration {
	let d = new ShaderDeclaration();
	open(r);
	d.kind = intOf(r) as DeclarationKind;
	d.index = intOf(r);
	close(r);
	return d;
}

export function irFromText(text: string): Result<ShaderModule, string> {
	let r = new Reader(text);
	let m = new ShaderModule();
	open(r);
	m.features = listOf(r, (r) => textOf(r));
	m.structs = listOf(r, (r) => readStruct(r));
	m.constants = listOf(r, (r) => readConstant(r));
	m.resources = listOf(r, (r) => readResource(r));
	m.ios = listOf(r, (r) => readIo(r));
	m.functions = listOf(r, (r) => readFunction(r));
	m.entries = listOf(r, (r) => readEntry(r));
	m.declarations = listOf(r, (r) => readDeclaration(r));
	m.workgroups = readFields(r);
	close(r);
	if (r.at != text.byteLength) { wrong(r, "the end of the text"); }
	if (r.error != "") { return Result.err(r.error); }
	return Result.ok(m);
}
