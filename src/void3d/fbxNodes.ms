// The node tree of an FBX file, binary or ASCII, from 7.0 on (three.js
// examples/jsm/loaders/FBXLoader.js:3300-4000 @61de141; the ASCII grammar as ufbx reads it, ufbx.c
// ufbxi_ascii_next_token of Godot @e7cfa294, which goes by tokens where three.js goes by lines).
// An array stays a range of the file until something asks for its numbers.

import { zlibDecode } from "../assets/png";
import { floatOfBits } from "../void2d/floatBits";
import {
	isBinaryFbx,
	lineEnds,
	lineOf,
	realAt,
	startsWithText,
	textOf,
	wholeAt,
} from "./modelText";

export enum FbxKind {
	Whole,
	Real,
	Text,
	Raw,
	Array,
}

// Raw bytes, a text's and an array's lie at `from`. `element` is the array's type letter, 0 for one
// written as text.
export struct FbxValue {
	kind: FbxKind;
	whole: int64;
	real: float64;
	text: string;
	from: int32;
	length: int32;
	count: int32;
	element: uint8;
	packed: boolean;
}

export interface FbxNode {
	name: string;
	values: Vec<FbxValue>;
	children: FbxNode[];
}

export struct FbxTree {
	version: int32;
	ascii: boolean;
	nodes: FbxNode[];
}

const FIRST_NODE: int32 = 27;
const OLDEST: int32 = 7000;
const WIDE_HEADERS: int32 = 7500;
const DEEPEST: int32 = 64;
// Names and paths are shorter; a longer text is an image in base64, read by its range.
const LONGEST_TEXT: int32 = 8192;
// DEFLATE packs 258 bytes into 2 bits at best.
const MOST_INFLATED: int64 = 1032;

const EMPTY: FbxValue = {
	kind: FbxKind.Whole,
	whole: 0,
	real: 0.0,
	text: "",
	from: 0,
	length: 0,
	count: 0,
	element: 0,
	packed: false,
};

export function childOf(node: FbxNode, name: string): FbxNode | null {
	for (const child of node.children) {
		if (child.name == name) { return child; }
	}
	return null;
}

export function word(bytes: Readonly<Span<uint8>>, at: int32): uint32 {
	return (
		(bytes[at] as uint32) |
		((bytes[at + 1] as uint32) << 8) |
		((bytes[at + 2] as uint32) << 16) |
		((bytes[at + 3] as uint32) << 24)
	);
}

function signed(bits: uint32): int32 {
	return bits > 2147483647 ? ((bits as int64) - 4294967296) as int32 : bits as int32;
}

function wide(bytes: Readonly<Span<uint8>>, at: int32): int64 {
	return int64Bits(((word(bytes, at + 4) as uint64) << 32) | (word(bytes, at) as uint64));
}

const TWO_TO_32: float64 = 4294967296.0;

function double(bytes: Readonly<Span<uint8>>, at: int32): float64 {
	const low = word(bytes, at);
	const high = word(bytes, at + 4);
	const exponent = ((high >> 20) & 2047) as int32;
	const fraction = (high & 1048575) as float64;
	if (exponent == 2047) { return Number.NaN; }
	const digits = (exponent == 0 ? fraction : fraction + 1048576.0) * TWO_TO_32 + (low as float64);
	const size = digits * Math.pow(2.0, (Math.max(exponent, 1) - 1075) as float64);
	return high >= 2147483648 ? -size : size;
}

function elementSize(element: uint8): int32 {
	const letter = element as int32;
	if (letter == "d".code || letter == "l".code) { return 8; }
	if (letter == "f".code || letter == "i".code) { return 4; }
	return letter == "b".code || letter == "c".code ? 1 : 0;
}

export function readFbxTree(bytes: Readonly<Span<uint8>>): Result<FbxTree, string> {
	return isBinaryFbx(bytes) ? readBinary(bytes) : readAscii(bytes);
}

function tooOld(version: int32): string {
	return `it is FBX ${version / 1000}.${(version / 100) % 10}, and FBX is read from 7.0 on; ` +
		"save it again as FBX 2014 or later";
}

function readBinary(bytes: Readonly<Span<uint8>>): Result<FbxTree, string> {
	if ((bytes.length as int32) < FIRST_NODE) { return Result.err("it ends inside its header"); }
	if (bytes[22] != 0) { return Result.err("it is a big-endian FBX, which is not read"); }
	const version = Math.min(word(bytes, 23), 1000000) as int32;
	if (version < OLDEST) { return Result.err(tooOld(version)); }
	const nodes: FbxNode[] = [];
	let at: int32 = FIRST_NODE;
	while (at < (bytes.length as int32)) {
		const node = try binaryNode(bytes, at, bytes.length as int32, version >= WIDE_HEADERS, 0);
		if (node === null) { break; }
		nodes.push(node);
	}
	return Result.ok({ version: version, ascii: false, nodes: nodes });
}

// A count or an offset, refused past the file's end.
function sizeAt(bytes: Readonly<Span<uint8>>, at: int32, eight: boolean): Result<int32, string> {
	const size: int64 = eight ? wide(bytes, at) : word(bytes, at) as int64;
	if (size < 0 || size > (bytes.length as int64)) {
		return Result.err(`a size at byte ${at} is past the end of the file`);
	}
	return Result.ok(size as int32);
}

// The node at `at`, or null for the empty one that ends a list; moves past it.
function binaryNode(
	bytes: Readonly<Span<uint8>>,
	ref at: int32,
	limit: int32,
	eight: boolean,
	depth: int32,
): Result<FbxNode | null, string> {
	const start = at;
	const field: int32 = eight ? 8 : 4;
	if (limit - start < field * 3 + 1) {
		return Result.err(`a node at byte ${start} ends too early`);
	}
	const end = try sizeAt(bytes, start, eight);
	const valueCount = try sizeAt(bytes, start + field, eight);
	const valueBytes = try sizeAt(bytes, start + field * 2, eight);
	const nameLength = bytes[start + field * 3] as int32;
	at = start + field * 3 + 1;
	if (end == 0) { return Result.ok(null); }
	if (depth > DEEPEST) { return Result.err("its nodes are nested too deep"); }
	if (end > limit || end < at || nameLength > end - at || valueBytes > end - at - nameLength) {
		return Result.err(`a node at byte ${start} does not fit the one around it`);
	}
	const node: FbxNode = { name: textOf(bytes, at, at + nameLength), values: [], children: [] };
	at += nameLength;
	const childrenAt = at + valueBytes;
	for (let i = 0; i < valueCount; i++) {
		node.values.push(try binaryValue(bytes, at, childrenAt));
	}
	at = childrenAt;
	while (at < end) {
		const child = try binaryNode(bytes, at, end, eight, depth + 1);
		if (child === null) { break; }
		node.children.push(child);
	}
	at = end;
	return Result.ok(node);
}

function binaryValue(
	bytes: Readonly<Span<uint8>>,
	ref at: int32,
	limit: int32,
): Result<FbxValue, string> {
	const start = at;
	const left = limit - at - 1;
	if (left < 0) { return Result.err(`a value at byte ${start} ends too early`); }
	const letter = bytes[at] as int32;
	at++;
	let value = EMPTY;
	let size: int32 = 0;
	if (letter == "C".code || letter == "B".code) { size = 1; }
	else if (letter == "Y".code) { size = 2; }
	else if (letter == "I".code || letter == "F".code) { size = 4; }
	else if (letter == "L".code || letter == "D".code) { size = 8; }
	if (size > 0) {
		if (left < size) { return Result.err(`a value at byte ${start} ends too early`); }
		if (letter == "F".code || letter == "D".code) {
			value.kind = FbxKind.Real;
			value.real = size == 4 ? floatOfBits(word(bytes, at)) as float64 : double(bytes, at);
			value.whole =
				Number.isFinite(value.real) && Math.abs(value.real) < 1000000000000000.0
					? value.real as int64
					: 0;
		} else {
			value.whole =
				size == 8
					? wide(bytes, at)
					: size == 4
						? signed(word(bytes, at)) as int64
						: shortAt(bytes, at, size) as int64;
			value.real = value.whole as float64;
		}
		at += size;
		return Result.ok(value);
	}
	if (letter == "S".code || letter == "R".code) {
		if (left < 4) { return Result.err(`a value at byte ${start} ends too early`); }
		value.length = try sizeAt(bytes, at, false);
		value.from = at + 4;
		if (value.length > left - 4) {
			return Result.err(`a text at byte ${start} ends too early`);
		}
		value.kind = letter == "S".code ? FbxKind.Text : FbxKind.Raw;
		if (value.kind == FbxKind.Text && value.length <= LONGEST_TEXT) {
			value.text = textOf(bytes, value.from, nameEnd(bytes, value));
		}
		at = value.from + value.length;
		return Result.ok(value);
	}
	if (elementSize(bytes[start]) == 0) {
		return Result.err(`a value at byte ${start} has the unknown type ${letter}`);
	}
	if (left < 12) { return Result.err(`an array at byte ${start} ends too early`); }
	const count = word(bytes, at) as int64;
	const encoding = word(bytes, at + 4);
	value.length = try sizeAt(bytes, at + 8, false);
	value.kind = FbxKind.Array;
	value.element = bytes[start];
	value.from = at + 12;
	value.packed = encoding == 1;
	const unpacked = count * elementSize(value.element);
	if (encoding > 1) {
		return Result.err(`an array at byte ${start} has the unknown encoding ${encoding}`);
	}
	if (!value.packed) { value.length = Math.min(unpacked, 2147483647) as int32; }
	if (value.length > left - 12) { return Result.err(`an array at byte ${start} ends too early`); }
	if (value.packed && unpacked > (value.length as int64) * MOST_INFLATED) {
		return Result.err(`an array at byte ${start} claims more numbers than its bytes can hold`);
	}
	if (unpacked > 2147483647) {
		return Result.err(`an array at byte ${start} is larger than 2 GiB`);
	}
	value.count = count as int32;
	at = value.from + value.length;
	return Result.ok(value);
}

function shortAt(bytes: Readonly<Span<uint8>>, at: int32, size: int32): int32 {
	if (size == 1) { return bytes[at] as int32; }
	const bits = (bytes[at] as int32) | ((bytes[at + 1] as int32) << 8);
	return bits > 32767 ? bits - 65536 : bits;
}

// An object's name is followed by 0, 1 and its class.
function nameEnd(bytes: Readonly<Span<uint8>>, value: FbxValue): int32 {
	const end = value.from + value.length;
	for (let at = value.from; at + 1 < end; at++) {
		if (bytes[at] == 0 && bytes[at + 1] == 1) { return at; }
	}
	return end;
}

function skipSpace(bytes: Readonly<Span<uint8>>, ref at: int32): void {
	while (at < (bytes.length as int32)) {
		const byte = bytes[at];
		if (byte == ";".code) {
			while (!lineEnds(bytes, at)) { at++; }
		} else if (byte == 32 || (byte >= 9 && byte <= 13)) {
			at++;
		} else {
			return;
		}
	}
}

function isWordByte(byte: uint8): boolean {
	const lower = (byte | 32) as int32;
	return (
		(lower >= "a".code && lower <= "z".code) ||
		(byte >= "0".code && byte <= "9".code) ||
		byte == "_".code ||
		byte == "-".code ||
		byte == "|".code ||
		byte >= 128
	);
}

function wordEnd(bytes: Readonly<Span<uint8>>, from: int32): int32 {
	let at = from;
	while (at < (bytes.length as int32) && isWordByte(bytes[at])) { at++; }
	return at;
}

function readAscii(bytes: Readonly<Span<uint8>>): Result<FbxTree, string> {
	const nodes: FbxNode[] = [];
	let at: int32 = startsWithText(bytes, "\u{FEFF}") ? 3 : 0;
	const read = asciiNodes(bytes, at, nodes, 0);
	if (!read.ok) { return Result.err(`line ${lineOf(bytes, at)}: ${read.error}`); }
	for (const node of nodes) {
		if (node.name != "FBXHeaderExtension") { continue; }
		const written = childOf(node, "FBXVersion");
		if (written === null || written.values.length == 0) { break; }
		const version = Math.min(Math.max(written.values[0].whole, 0), 1000000) as int32;
		if (version < OLDEST) { return Result.err(tooOld(version)); }
		return Result.ok({ version: version, ascii: true, nodes: nodes });
	}
	return Result.err("it names no FBXVersion");
}

function byteAt(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	return at < (bytes.length as int32) ? bytes[at] as int32 : -1;
}

function asciiNodes(
	bytes: Readonly<Span<uint8>>,
	ref at: int32,
	into: FbxNode[],
	depth: int32,
): Result<void, string> {
	if (depth > DEEPEST) { return Result.err("its nodes are nested too deep"); }
	while (true) {
		skipSpace(bytes, at);
		if (at >= (bytes.length as int32)) {
			return depth == 0 ? Result.ok(null) : Result.err("it ends inside a node");
		}
		if (bytes[at] == "}".code) {
			if (depth == 0) { return Result.err("a } closes nothing"); }
			at++;
			return Result.ok(null);
		}
		const end = wordEnd(bytes, at);
		if (end == at || byteAt(bytes, end) != ":".code) {
			return Result.err("a node's name is expected");
		}
		const node: FbxNode = { name: textOf(bytes, at, end), values: [], children: [] };
		at = end + 1;
		into.push(node);
		const _values = try asciiValues(bytes, at, node, depth);
	}
}

// Up to the node's end: a list of children, a "}" of the node around it, or the next node's name.
function asciiValues(
	bytes: Readonly<Span<uint8>>,
	ref at: int32,
	node: FbxNode,
	depth: int32,
): Result<void, string> {
	while (true) {
		skipSpace(bytes, at);
		const byte = byteAt(bytes, at);
		if (byte == "{".code) {
			at++;
			return asciiNodes(bytes, at, node.children, depth + 1);
		}
		if (byte < 0 || byte == "}".code) { return Result.ok(null); }
		if (byte == ",".code) { at++; continue; }
		if (byte == "\"".code) { node.values.push(try asciiText(bytes, at)); continue; }
		if (byte == "*".code) { node.values.push(try asciiArray(bytes, at)); continue; }
		const end = wordEnd(bytes, at);
		if (
			byte == "-".code ||
			byte == "+".code ||
			byte == ".".code ||
			(byte >= "0".code && byte <= "9".code)
		) {
			node.values.push(try asciiNumber(bytes, at));
			continue;
		}
		if (end == at) { return Result.err("a value is expected"); }
		let after = end;
		while (byteAt(bytes, after) == 32) { after++; }
		if (byteAt(bytes, after) == ":".code) { return Result.ok(null); }
		let value = EMPTY;
		value.kind = FbxKind.Text;
		value.text = textOf(bytes, at, end);
		node.values.push(value);
		at = end;
	}
}

function asciiNumber(bytes: Readonly<Span<uint8>>, ref at: int32): Result<FbxValue, string> {
	const from = at;
	let value = EMPTY;
	value.whole = wholeAt(bytes, at);
	const next = byteAt(bytes, at);
	if (at > from && next != ".".code && next != "e".code && next != "E".code && next != "#".code) {
		value.real = value.whole as float64;
		return Result.ok(value);
	}
	at = from;
	value.kind = FbxKind.Real;
	value.real = realAt(bytes, at);
	if (at == from) { return Result.err("a number is expected"); }
	value.whole =
		Number.isFinite(value.real) && Math.abs(value.real) < 1000000000000000.0
			? value.real as int64
			: 0;
	return Result.ok(value);
}

function asciiText(bytes: Readonly<Span<uint8>>, ref at: int32): Result<FbxValue, string> {
	let value = EMPTY;
	value.kind = FbxKind.Text;
	value.from = at + 1;
	at++;
	while (at < (bytes.length as int32) && bytes[at] != "\"".code) { at++; }
	if (at >= (bytes.length as int32)) { return Result.err("a text is not closed"); }
	value.length = at - value.from;
	at++;
	if (value.length <= LONGEST_TEXT) {
		value.text =
			textOf(bytes, value.from, value.from + value.length).replaceAll("&quot;", "\"");
	}
	return Result.ok(value);
}

// *3 { a: 1,2,3 }
function asciiArray(bytes: Readonly<Span<uint8>>, ref at: int32): Result<FbxValue, string> {
	at++;
	const count = wholeAt(bytes, at);
	skipSpace(bytes, at);
	if (byteAt(bytes, at) != "{".code) { return Result.err("an array has no {"); }
	at++;
	skipSpace(bytes, at);
	if (byteAt(bytes, at) == "a".code) {
		at++;
		skipSpace(bytes, at);
		if (byteAt(bytes, at) != ":".code) { return Result.err("an array has no a:"); }
		at++;
	}
	let value = EMPTY;
	value.kind = FbxKind.Array;
	value.from = at;
	while (at < (bytes.length as int32) && bytes[at] != "}".code) { at++; }
	if (at >= (bytes.length as int32)) { return Result.err("an array is not closed"); }
	value.length = at - value.from;
	at++;
	if (count < 0 || count > ((value.length as int64) + 1) / 2) {
		return Result.err("an array holds fewer numbers than it says");
	}
	value.count = count as int32;
	return Result.ok(value);
}

function unpacked(bytes: Readonly<Span<uint8>>, value: FbxValue): Result<uint8[], string> {
	const expected = value.count * elementSize(value.element);
	const out = zlibDecode(
		bytes.slice(value.from, value.from + value.length),
		value.length,
		Math.max(expected, 1),
		true,
		expected as int64,
	);
	if (!out.ok) {
		return Result.err(`a packed array at byte ${value.from} is broken: ${out.error}`);
	}
	if (out.value.length != expected) {
		return Result.err(
			`a packed array at byte ${value.from} unpacks to ${out.value.length} bytes ` +
				`of ${expected}`,
		);
	}
	return Result.ok(out.value.bytes);
}

function skipComma(bytes: Readonly<Span<uint8>>, ref at: int32): void {
	skipSpace(bytes, at);
	if (byteAt(bytes, at) == ",".code) {
		at++;
		skipSpace(bytes, at);
	}
}

export function realsOf(
	bytes: Readonly<Span<uint8>>,
	value: FbxValue,
): Result<Vec<float64>, string> {
	let out: Vec<float64> = [];
	if (value.element == 0) {
		let at = value.from;
		for (let i = 0; i < value.count; i++) {
			skipComma(bytes, at);
			const before = at;
			out.push(realAt(bytes, at));
			if (at == before) {
				return Result.err(
					`line ${lineOf(bytes, at)}: an array holds a word that is no number`,
				);
			}
		}
		return Result.ok(move out);
	}
	if (value.packed) {
		const plain = try unpacked(bytes, value);
		pushReals(plain, 0, value, out);
	} else {
		pushReals(bytes, value.from, value, out);
	}
	return Result.ok(move out);
}

function pushReals(
	bytes: Readonly<Span<uint8>>,
	from: int32,
	value: FbxValue,
	ref out: Vec<float64>,
): void {
	const size = elementSize(value.element);
	const float = value.element == "f".code || value.element == "d".code;
	for (let i = 0; i < value.count; i++) {
		const at = from + i * size;
		out.push(!float ? wholeElement(bytes, at, size) as float64
			: (size == 8 ? double(bytes, at) : floatOfBits(word(bytes, at)) as float64));
	}
}

function wholeElement(bytes: Readonly<Span<uint8>>, at: int32, size: int32): int64 {
	return size == 8
		? wide(bytes, at)
		: size == 4
			? signed(word(bytes, at)) as int64
			: bytes[at] as int64;
}

export function wholesOf(
	bytes: Readonly<Span<uint8>>,
	value: FbxValue,
): Result<Vec<int64>, string> {
	let out: Vec<int64> = [];
	if (value.element == 0) {
		let at = value.from;
		for (let i = 0; i < value.count; i++) {
			skipComma(bytes, at);
			const before = at;
			out.push(wholeAt(bytes, at));
			if (at == before) {
				return Result.err(
					`line ${lineOf(bytes, at)}: an array holds a word that is no whole number`,
				);
			}
		}
		return Result.ok(move out);
	}
	if (value.element == "f".code || value.element == "d".code) {
		return Result.err(`an array at byte ${value.from} holds fractions where whole numbers go`);
	}
	if (value.packed) {
		const plain = try unpacked(bytes, value);
		pushWholes(plain, 0, value, out);
	} else {
		pushWholes(bytes, value.from, value, out);
	}
	return Result.ok(move out);
}

function pushWholes(
	bytes: Readonly<Span<uint8>>,
	from: int32,
	value: FbxValue,
	ref out: Vec<int64>,
): void {
	const size = elementSize(value.element);
	for (let i = 0; i < value.count; i++) { out.push(wholeElement(bytes, from + i * size, size)); }
}
