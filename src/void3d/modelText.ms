// Words, numbers and file names in the text of an OBJ, an MTL and an ASCII FBX.

const TAB: uint8 = 9;
const NEW_LINE: uint8 = 10;
const RETURN: uint8 = 13;
const SPACE: uint8 = 32;
const HASH: uint8 = 35;
const PLUS: uint8 = 43;
const MINUS: uint8 = 45;
const POINT: uint8 = 46;
const ZERO: uint8 = 48;
const NINE: uint8 = 57;
const BACKSLASH: uint8 = 92;

const MOST_WHOLE: int64 = 9223372036854775807;

export function textOf(bytes: Readonly<Span<uint8>>, from: int32, to: int32): string { return bytes[from..to].asString(); }

// Which line of the text `at` is in, from 1.
export function lineOf(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	let line: int32 = 1;
	for (const byte of bytes[0..Math.min(at, bytes.length as int32) as int32]) {
		if (byte == 10) { line++; }
	}
	return line;
}

export function lineEnds(bytes: Readonly<Span<uint8>>, at: int32): boolean {
	return at >= (bytes.length as int32) || bytes[at] == NEW_LINE || bytes[at] == RETURN;
}

// How many bytes a "\" that joins the next line to this one takes with the line's end, 0 for none.
function joint(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	if (bytes[at] != BACKSLASH || at + 1 >= (bytes.length as int32)) { return 0; }
	if (bytes[at + 1] == NEW_LINE) { return 2; }
	if (bytes[at + 1] != RETURN) { return 0; }
	return at + 2 < (bytes.length as int32) && bytes[at + 2] == NEW_LINE ? 3 : 2;
}

export function skipBlanks(bytes: Readonly<Span<uint8>>, ref at: int32): void {
	while (at < (bytes.length as int32)) {
		if (bytes[at] == SPACE || bytes[at] == TAB) { at++; continue; }
		const joined = joint(bytes, at);
		if (joined == 0) { return; }
		at += joined;
	}
}

export function skipLine(bytes: Readonly<Span<uint8>>, ref at: int32): void {
	while (!lineEnds(bytes, at)) { at += Math.max(joint(bytes, at), 1); }
	at++;
}

export function wordAt(bytes: Readonly<Span<uint8>>, ref at: int32): string {
	skipBlanks(bytes, at);
	const from = at;
	while (!lineEnds(bytes, at) && bytes[at] != SPACE && bytes[at] != TAB && joint(bytes, at) == 0) { at++; }
	return textOf(bytes, from, at);
}

export function restOfLine(bytes: Readonly<Span<uint8>>, ref at: int32): string {
	skipBlanks(bytes, at);
	const from = at;
	while (!lineEnds(bytes, at)) { at++; }
	return textOf(bytes, from, at).trim();
}

function isDigit(byte: uint8): boolean { return byte >= ZERO && byte <= NINE; }

function isLetter(byte: uint8): boolean { return (byte | 32) >= "a".code && (byte | 32) <= "z".code; }

function digitAt(bytes: Readonly<Span<uint8>>, at: int32): boolean { return at < (bytes.length as int32) && isDigit(bytes[at]); }

// A whole number; one past int64 is the largest, and `at` stays when there is none.
export function wholeAt(bytes: Readonly<Span<uint8>>, ref at: int32): int64 {
	const from = at;
	const negative = at < (bytes.length as int32) && bytes[at] == MINUS;
	if (negative || (at < (bytes.length as int32) && bytes[at] == PLUS)) { at++; }
	if (!digitAt(bytes, at)) { at = from; return 0; }
	let value: int64 = 0;
	while (digitAt(bytes, at)) {
		const digit = (bytes[at] - ZERO) as int64;
		value = value > (MOST_WHOLE - digit) / 10 ? MOST_WHOLE : value * 10 + digit;
		at++;
	}
	return negative ? -value : value;
}

// A decimal number, NaN for the spellings of none ("nan", "-1.#IND"); `at` stays when there is neither.
export function realAt(bytes: Readonly<Span<uint8>>, ref at: int32): float64 {
	const end = bytes.length as int32;
	const from = at;
	const negative = at < end && bytes[at] == MINUS;
	if (negative || (at < end && bytes[at] == PLUS)) { at++; }
	let value: float64 = 0.0;
	let digits: int32 = 0;
	let tens: int32 = 0;
	while (digitAt(bytes, at)) {
		value = value * 10.0 + ((bytes[at] - ZERO) as float64);
		digits++;
		at++;
	}
	if (at < end && bytes[at] == POINT) {
		at++;
		while (digitAt(bytes, at)) {
			value = value * 10.0 + ((bytes[at] - ZERO) as float64);
			digits++;
			tens--;
			at++;
		}
	}
	if (at < end && (bytes[at] == HASH || (digits == 0 && isLetter(bytes[at])))) {
		while (at < end && (bytes[at] == HASH || isLetter(bytes[at]))) { at++; }
		return Number.NaN;
	}
	if (digits == 0) { at = from; return Number.NaN; }
	if (at < end && (bytes[at] | 32) == "e".code) {
		let after = at + 1;
		const written = wholeAt(bytes, after);
		if (after > at + 1) {
			at = after;
			tens += Math.min(Math.max(written, -100000), 100000) as int32;
		}
	}
	// Two steps, since one power of ten past 10^308 is infinite and the number may not be.
	while (tens != 0) {
		const step = Math.min(Math.abs(tens), 300) as int32;
		value = tens < 0 ? value / Math.pow(10.0, step as float64) : value * Math.pow(10.0, step as float64);
		tens += tens < 0 ? step : -step;
		if (value == 0.0 || !Number.isFinite(value)) { break; }
	}
	return negative ? -value : value;
}

// The path a model names a file by, as one beside the model: a folder of the machine it was written
// on is no help, so an absolute path keeps its last name.
export function writtenPath(path: string): string {
	const forward = path.trim().replaceAll("\\", "/");
	if (forward.indexOf("://") > 0) { return forward; }
	const absolute = forward.startsWith("/") || (forward.length > 1 && forward.charAt(1) == ":");
	return absolute ? forward.substring((forward.lastIndexOf("/") as int32) + 1) : forward;
}

export function folderOf(path: string): string { return path.substring(0, (path.lastIndexOf("/") as int32) + 1); }

export function startsWithText(bytes: Readonly<Span<uint8>>, text: string): boolean {
	const expected = text.asBytes();
	if (bytes.length < expected.length) { return false; }
	for (let i = 0; i < (expected.length as int32); i++) {
		if (bytes[i] != expected[i]) { return false; }
	}
	return true;
}

export function isBinaryFbx(bytes: Readonly<Span<uint8>>): boolean { return startsWithText(bytes, "Kaydara FBX Binary  "); }

// An ASCII FBX opens with a comment and its header.
const HEADER_WITHIN: int32 = 4096;

export function isFbx(bytes: Readonly<Span<uint8>>): boolean {
	return isBinaryFbx(bytes) || textOf(bytes, 0, Math.min(bytes.length as int32, HEADER_WITHIN) as int32).includes("FBXHeaderExtension");
}
