// void3d's stock program rows, each made where an app or a pass registers it: the macro reads the
// files of that row from stockStages/ (tools/irPrograms.ms StockStages) and emits its module as
// literals, so a build reads and holds no other row's shaders.

import {
	Node, NodeKind, bindSym, createNodeAt, define, error, expansionFile, getTypeArg, stringValue,
} from "std/meta";
import { readFile } from "std/fs";
import { dirname, join } from "std/fs/path";
import { armOfLanguage, buildArmIndex, twoBackendBuild } from "../shader/program/build";
import { targetArms } from "../shader/descriptor";
import { shaderBytecodeFromBase64 } from "../shader/dxbc";
import { unpackedStage, unpackedText } from "../shader/packedStage";
import { zstdDecode } from "../assets/zstd";
import { encodeBase64 } from "std/crypto/encoding";
import {
	GPU_MAX_VERTEX_ATTRIBUTES, GPUShaderAttribute, GPUShaderBinding, GPUShaderModuleDescriptor,
} from "../webgpu/types.ms";
import { runningVulkan } from "../webgpu/running.ms";
import {
	ObjectFields,
	addField,
	arrayNode,
	callNode,
	integerNode,
	objectNode,
	textNode,
	trueNode,
} from "../shader/nodes";

when (!voidCpu && !webgpu && !webgl2) {
	import { registerProgramRow } from "./gpu3d/programs";
}

const STOCK_DIR: string = @comptime { return join(dirname(expansionFile()), "stockStages"); };

@comptime function stockFile(arm: string, name: string, at: Node): string {
	const path = join(join(STOCK_DIR, arm), name);
	const read = readFile(path);
	if (!read.ok) { error("no stock shader file " + path + " (scripts/regen-shaders.sh)", at); }
	return read.value;
}

@comptime function fieldsNode(line: string, at: Node): Node {
	const fields = new ObjectFields();
	for (const field of line.split("\t")) {
		const key = field.slice(0, field.indexOf(":"));
		const rest = field.slice(key.length + 1);
		const value = rest.slice(2);
		addField(fields, key, rest.startsWith("n") ? integerNode(Number(value) as int32, at) :
			rest.startsWith("f") ? trueNode(at) : textNode(value, at));
	}
	return objectNode(fields, at);
}

// The `count` lines from `first` as one array literal.
@comptime function listNode(lines: string[], first: int32, count: int32, at: Node): Node {
	const elements: Node[] = [];
	for (let i = 0; i < count; i++) { elements.push(fieldsNode(lines[first + i], at)); }
	return arrayNode(elements, at);
}

// The index lines of one shader language, read once for all the rows a call names.
export struct StockIndex {
	arm: string;
	lines: string[];
}

// The unpacked size a packed file's name carries, <hash>.<bytes>.zst; -1 for one stored as printed.
@comptime function packedSize(name: string): int32 {
	if (!name.endsWith(".zst")) { return -1; }
	const parts = name.split(".");
	return Number(parts[parts.length - 2]) as int32;
}

// What a packed file holds, unpacked by the build: -d:voidRawShaders keeps every stage as printed.
@comptime function unpackedAtBuild(stored: string, size: int32, name: string, bytes: boolean,
	at: Node): string {
	const packed: uint8[] = [...Buffer.fromString(stored, "base64")];
	const plain = zstdDecode(packed, size);
	if (plain === null) { error("stock rows: " + name + " does not decompress", at); }
	const held: uint8[] = plain!;
	return bytes ? held.encodeBase64() : Buffer.from(held).toString();
}

// Stage `name` of `arm` as its module's field: the text or base64 as stored, or the call that
// unpacks it while running.
@comptime function stageNode(arm: string, name: string, bytes: boolean, at: Node): Node {
	let stored = stockFile(arm, name, at);
	let size = packedSize(name);
	if (size >= 0 && define("voidRawShaders") != "") {
		stored = unpackedAtBuild(stored, size, arm + "/" + name, bytes, at);
		size = -1;
	}
	if (size < 0) {
		if (!bytes) { return textNode(stored, at); }
		const decode = bindSym("shaderBytecodeFromBase64");
		if (decode == null) { error("stock rows: shaderBytecodeFromBase64 is not in scope", at); }
		return callNode(decode, [textNode(stored, at)], at);
	}
	const unpack = bindSym(bytes ? "unpackedStage" : "unpackedText");
	if (unpack == null) { error("stock rows: the unpackers are not in scope", at); }
	return callNode(unpack,
		[textNode(stored, at), integerNode(size, at), textNode(arm + "/" + name, at)], at);
}

@comptime function indexNamed(folder: string, at: Node): StockIndex {
	return { arm: folder, lines: stockFile(folder, "rows", at).split("\n") };
}

// Every distinct binding, and every distinct attribute, of the arm the type argument names.
export macro armBindings(at: Node): Node {
	const lines = indexNamed(stringValue(getTypeArg()), at).lines;
	const rows = Number(lines[1]) as int32;
	return listNode(lines, 3 + rows, Number(lines[2 + rows]) as int32, at);
}

export macro armAttributes(at: Node): Node {
	const lines = indexNamed(stringValue(getTypeArg()), at).lines;
	const rows = Number(lines[1]) as int32;
	const first = 3 + rows + (Number(lines[2 + rows]) as int32);
	return listNode(lines, first + 1, Number(lines[first]) as int32, at);
}

// A row names its bindings and attributes by their places in its arm's two tables, so that each is
// built by one function of the program and not by every row.
export function rowBindings<Arm>(places: string): Vec<GPUShaderBinding> {
	const all: Vec<GPUShaderBinding> = armBindings<Arm>(0);
	let out: Vec<GPUShaderBinding> = [];
	if (places != "") {
		for (const place of places.split(",")) { out.push(all[Number(place) as int32]); }
	}
	return out;
}

export function rowAttributes<Arm>(places: string): GPUShaderAttribute[GPU_MAX_VERTEX_ATTRIBUTES] {
	const all: Vec<GPUShaderAttribute> = armAttributes<Arm>(0);
	let out: GPUShaderAttribute[GPU_MAX_VERTEX_ATTRIBUTES] = [];
	if (places != "") {
		let i = 0;
		for (const place of places.split(",")) {
			out[i] = all[Number(place) as int32];
			i++;
		}
	}
	return out;
}

@comptime function tableCall(name: string, arm: string, places: string, at: Node): Node {
	const table = bindSym(name);
	if (table == null) { error("stock rows: " + name + " is not in scope", at); }
	const call: Node = callNode(table, [textNode(places, at)], at);
	call.typeArg = "\"" + arm + "\"";
	return call;
}

// The GPUShaderModuleDescriptor literal of programKeys.txt row `row` in that language.
@comptime function descriptorOf(index: StockIndex, row: int32, at: Node): Node {
	const arm = index.arm;
	const lines = index.lines;
	const count = Number(lines[1]) as int32;
	if (row < 0 || row >= count) { error("no stock program row " + String(row), at); }
	const columns = lines[2 + row].split("\t");
	const reads = Number(columns[5]) as int32;

	const fields = new ObjectFields();
	addField(fields, "label", textNode(columns[0], at));
	addField(fields, "vertexEntryPoint", textNode(lines[0], at));
	addField(fields, "fragmentEntryPoint", textNode(lines[0], at));
	const stages = ["vertexCode", "fragmentCode", "vertexBytecode", "fragmentBytecode"];
	for (let i = 0; i < stages.length; i++) {
		if (columns[i + 1] != "-") {
			addField(fields, stages[i], stageNode(arm, columns[i + 1], i >= 2, at));
		}
	}
	addField(fields, "bindings", tableCall("rowBindings", arm, columns[6], at));
	addField(fields, "attributes", tableCall("rowAttributes", arm, columns[7], at));
	if ((reads & 1) != 0) { addField(fields, "readsVertexIndex", trueNode(at)); }
	if ((reads & 2) != 0) { addField(fields, "readsInstanceIndex", trueNode(at)); }
	return objectNode(fields, at);
}

@comptime function armFolder(index: int32): string {
	const language = targetArms()[index].language;
	if (language == "metal_ios") { return "metalIos"; }
	return language == "metal_macos" ? "metalMacos" : language;
}

@comptime function indexOf(arm: int32, at: Node): StockIndex {
	const folder = armFolder(arm);
	return { arm: folder, lines: stockFile(folder, "rows", at).split("\n") };
}

// The languages this build's modules are in: one, or both on an Android build that picks its
// backend while running.
@comptime function stockIndexes(at: Node): StockIndex[] {
	if (twoBackendBuild()) {
		return [indexOf(armOfLanguage("spirv"), at), indexOf(armOfLanguage("glsl300es"), at)];
	}
	const arm = buildArmIndex();
	if (arm < 0) { error("stock rows: no shader target for this build", at); }
	return [indexOf(arm, at)];
}

@comptime function moduleNode(indexes: StockIndex[], row: int32, at: Node): Node {
	if (indexes.length == 1) { return descriptorOf(indexes[0], row, at); }
	const vulkan = bindSym("runningVulkan");
	if (vulkan == null) { error("stock rows: runningVulkan is not in scope", at); }
	return createNodeAt(NodeKind.ConditionalExpr, {
		ternaryCondition: callNode(vulkan, [], at),
		ternaryConsequent: descriptorOf(indexes[0], row, at),
		ternaryAlternate: descriptorOf(indexes[1], row, at),
	}, at.location);
}

// Registers the row the type argument names. A function of a literal type is instantiated once
// in a program, so a row registered by several modules holds its shaders once. It exists on every
// build because `registrations` binds it.
export function registerStockRow<Row>(row: int32): void {
	when (!voidCpu && !webgpu && !webgl2) {
		registerProgramRow(row, (): GPUShaderModuleDescriptor => stockModuleOf<Row>(0));
	}
}

export macro stockModuleOf(at: Node): Node {
	const indexes = stockIndexes(at);
	return moduleNode(indexes, rowNamed(indexes[0], stringValue(getTypeArg()), at), at);
}

// The row programKeys.txt names `name`, as `index` lists them.
@comptime function rowNamed(index: StockIndex, name: string, at: Node): int32 {
	const count = Number(index.lines[1]) as int32;
	for (let row = 0; row < count; row++) {
		if (index.lines[2 + row].startsWith(name + "\t")) { return row; }
	}
	error("no stock program row '" + name + "' (src/void3d/programKeys.txt)", at);
}

// The registrations of the rows named, none on a web or CPU build, which makes its programs while
// running.
@comptime function registrations(names: string[], at: Node): Node {
	const calls: Node[] = [];
	if (define("voidCpu") == "" && define("webgpu") == "" && define("webgl2") == "") {
		const register = bindSym("registerStockRow");
		if (register == null) { error("stock rows: registerStockRow is not in scope", at); }
		const indexes = stockIndexes(at);
		for (const name of names) {
			const call: Node = callNode(register,
				[integerNode(rowNamed(indexes[0], name, at), at)], at);
			call.typeArg = "\"" + name + "\"";
			calls.push(createNodeAt(NodeKind.ExprStmt, { expr: call }, at.location));
		}
	}
	return createNodeAt(NodeKind.SpliceMany, { spliceNodes: calls }, at.location);
}

// registerStockRows(["copy"]) registers the rows of those names, each behind its own function, so
// the build holds their shaders. A module registers the rows it draws; a row two modules register
// is held once.
export macro registerStockRows(rows: Node): Node {
	if (rows.kind != NodeKind.ArrayLiteral) {
		error("registerStockRows: the rows are written out, as the compiler reads them", rows);
	}
	const names: string[] = [];
	for (const element of rows.elements) { names.push(stringValue(element)); }
	return registrations(names, rows);
}

// The columns of each row of programKeys.txt: name, program, preset, features, and on.
@comptime function stockKeys(at: Node): string[][] {
	const file = join(dirname(STOCK_DIR), "programKeys.txt");
	const read = readFile(file);
	if (!read.ok) { error("stock rows: no " + file, at); }
	const rows: string[][] = [];
	for (const line of read.value.split("\n")) {
		if (line.startsWith("#")) { continue; }
		const columns: string[] = [];
		for (const word of line.split(" ")) {
			for (const column of word.split("\t")) { if (column != "") { columns.push(column); } }
		}
		if (columns.length >= 7) { rows.push(columns); }
	}
	return rows;
}

// registerStockGroup("*", "SHADOW", "*") registers the rows of programKeys.txt whose program and
// preset are those, "*" for any, and whose features are all among `features` (':'-separated, "-"
// for none, "*" for any); a name ending '!' is one the row must hold.
export macro registerStockGroup(program: Node, preset: Node, features: Node): Node {
	const wantedProgram = stringValue(program);
	const wantedPreset = stringValue(preset);
	const wanted = stringValue(features);
	const allowed: string[] = [];
	const required: string[] = [];
	for (const name of wanted.split(":")) {
		if (name.endsWith("!")) { required.push(name.slice(0, name.length - 1)); }
		allowed.push(name.endsWith("!") ? name.slice(0, name.length - 1) : name);
	}
	const names: string[] = [];
	for (const columns of stockKeys(program)) {
		if (wantedProgram != "*" && columns[1] != wantedProgram) { continue; }
		if (wantedPreset != "*" && columns[2] != wantedPreset) { continue; }
		let within = true;
		if (wanted != "*" && columns[3] != "-") {
			for (const feature of columns[3].split(":")) {
				within = within && allowed.includes(feature);
			}
		}
		const features = columns[3].split(":");
		for (const name of required) { within = within && features.includes(name); }
		if (within) { names.push(columns[0]); }
	}
	if (names.length == 0) { error("registerStockGroup: no row matches", program); }
	return registrations(names, program);
}

// A spec is "PRESET/PROGRAM/FEATURE:...;..." (stockKeys.ms): the rows of programKeys.txt that are
// exactly one of them; a combination the table does not declare names none.
export function registerStockSpec<Spec>(): void {
	stockSpecRows<Spec>(0);
}

export macro stockSpecRows(at: Node): Node {
	const keys = stockKeys(at);
	return registrations(specRows(stringValue(getTypeArg()), at).map((row) => keys[row][0]), at);
}

// The rows of programKeys.txt, by number, that the entries of `spec` (stockKeys.ms) name.
export @comptime function specRows(spec: string, at: Node): int32[] {
	const wanted: string[] = [];
	for (const one of spec.split(";")) {
		const parts = one.split("/");
		if (parts.length != 3) { continue; }
		wanted.push(rowSignature(parts[0], parts[1], parts[2].split(":")));
	}
	const keys = stockKeys(at);
	const rows: int32[] = [];
	for (let row = 0; row < (keys.length as int32); row++) {
		const columns = keys[row];
		const features: string[] = columns[3] == "-" ? [] : columns[3].split(":");
		if (wanted.includes(rowSignature(columns[2], columns[1], features))) { rows.push(row); }
	}
	return rows;
}

// The same text for the same features in any order.
@comptime function rowSignature(preset: string, program: string, features: string[]): string {
	let sorted: string[] = [];
	for (const feature of features) {
		if (feature == "") { continue; }
		let at = 0;
		while (at < sorted.length && sorted[at] < feature) { at++; }
		sorted = sorted.slice(0, at).concat([feature]).concat(sorted.slice(at));
	}
	return preset + "/" + program + "/" + sorted.join(":");
}
