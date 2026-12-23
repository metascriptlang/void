import { PrefabError, PrefabErrorKind } from "./error";

export enum YamlKind {
	Scalar,
	Map,
	Sequence,
}

// A node of the parsed YAML. A Map pairs keys[i] with kids[i]; a Sequence has kids only.
export struct YamlNode {
	kind: YamlKind;
	text: string;
	keys: Vec<string>;
	kids: Vec<int32>;
}

export struct PrefabDocument {
	classId: int32;
	fileId: string;
	// The map under the document's type name, null when the document is stripped.
	body: int32 | null;
}

export class PrefabFile {
	nodes: Vec<YamlNode> = [];
	documents: Vec<PrefabDocument> = [];
}

struct Line {
	indent: int32;
	text: string;
}

struct BlockParser {
	file: PrefabFile;
	lines: Vec<Line>;
	pos: int32;
}

export const MAX_DEPTH: int32 = 64;

function syntaxError(detail: string): PrefabError {
	return { kind: PrefabErrorKind.Syntax, path: "yaml", detail };
}

function indentOf(text: string): int32 {
	let n: int32 = 0;
	while (n < (text.length as int32) && (text.charCodeAt(n) as int32) == 32) { n = n + 1; }
	return n;
}

function isSequenceItem(text: string): boolean {
	return text == "-" || text.startsWith("- ");
}

// The index of the colon that ends a block mapping key.
function keyEnd(text: string): int32 | null {
	const first: string = text.charAt(0);
	if (first == "{" || first == "[" || first == "'" || first == "\"") { return null; }
	const at: int32 = text.indexOf(": ") as int32;
	if (at >= 0) { return at; }
	if (text.endsWith(":")) { return (text.length as int32) - 1; }
	return null;
}

function unquoted(text: string): string {
	const n: int32 = text.length as int32;
	if (n < 2) { return text; }
	const first: string = text.charAt(0);
	const quoted: boolean = (first == "'" || first == "\"") && text.charAt(n - 1) == first;
	return quoted ? text.substring(1, n - 1) : text;
}

function addNode(file: PrefabFile, kind: YamlKind, text: string): int32 {
	file.nodes.push({ kind, text, keys: [], kids: [] });
	return (file.nodes.length as int32) - 1;
}

function addFlowPart(file: PrefabFile, node: int32, part: string): Result<void, PrefabError> {
	if (file.nodes[node].kind == YamlKind.Sequence) {
		const item: int32 = try parseInline(file, part);
		file.nodes[node].kids.push(item);
		return Result.ok(null);
	}
	const colon: int32 = part.indexOf(":") as int32;
	if (colon < 0) {
		return Result.err(syntaxError("flow mapping entry without a colon: " + part));
	}
	const rest: string = part.substring(colon + 1, part.length as int32).trim();
	const value: int32 = try parseInline(file, rest);
	file.nodes[node].keys.push(part.substring(0, colon).trim());
	file.nodes[node].kids.push(value);
	return Result.ok(null);
}

// A flow mapping or sequence on one line: `{fileID: 5, guid: ab}`, `[]`.
function parseFlow(file: PrefabFile, text: string): Result<int32, PrefabError> {
	const n: int32 = text.length as int32;
	const mapping: boolean = text.charAt(0) == "{";
	if (n < 2 || text.charAt(n - 1) != (mapping ? "}" : "]")) {
		return Result.err(syntaxError("unterminated flow collection: " + text));
	}
	const node: int32 = addNode(file, mapping ? YamlKind.Map : YamlKind.Sequence, "");
	const inner: string = text.substring(1, n - 1).trim();
	const length: int32 = inner.length as int32;
	if (length == 0) { return Result.ok(node); }
	let depth: int32 = 0;
	let start: int32 = 0;
	for (let i = 0; i <= length; i++) {
		const ch: string = i == length ? "," : inner.charAt(i);
		if (ch == "{" || ch == "[") {
			depth = depth + 1;
		} else if (ch == "}" || ch == "]") {
			depth = depth - 1;
		} else if (ch == "," && depth == 0) {
			try addFlowPart(file, node, inner.substring(start, i).trim());
			start = i + 1;
		}
	}
	return Result.ok(node);
}

function parseInline(file: PrefabFile, text: string): Result<int32, PrefabError> {
	const trimmed: string = text.trim();
	if (trimmed.startsWith("{") || trimmed.startsWith("[")) { return parseFlow(file, trimmed); }
	return Result.ok(addNode(file, YamlKind.Scalar, unquoted(trimmed)));
}

function atEnd(this p: BlockParser): boolean {
	return p.pos >= (p.lines.length as int32);
}

function parseBlock(this ref p: BlockParser, depth: int32): Result<int32, PrefabError> {
	if (p.atEnd() || depth > MAX_DEPTH) {
		return Result.err(syntaxError("unexpected end or depth of the document"));
	}
	const line: Line = p.lines[p.pos];
	if (isSequenceItem(line.text)) { return p.parseSequence(line.indent, depth + 1); }
	if (keyEnd(line.text) != null) { return p.parseMap(line.indent, depth + 1); }
	p.pos = p.pos + 1;
	return parseInline(p.file, line.text);
}

// The value of a key with nothing after its colon: the block below it, or an empty scalar.
function parseValueBelow(
	this ref p: BlockParser, indent: int32, depth: int32,
): Result<int32, PrefabError> {
	if (!p.atEnd()) {
		const next: Line = p.lines[p.pos];
		if (next.indent > indent || (next.indent == indent && isSequenceItem(next.text))) {
			return p.parseBlock(depth);
		}
	}
	return Result.ok(addNode(p.file, YamlKind.Scalar, ""));
}

function parseMap(
	this ref p: BlockParser, indent: int32, depth: int32,
): Result<int32, PrefabError> {
	const node: int32 = addNode(p.file, YamlKind.Map, "");
	while (!p.atEnd()) {
		const line: Line = p.lines[p.pos];
		if (line.indent < indent || isSequenceItem(line.text)) { break; }
		if (line.indent > indent) {
			return Result.err(syntaxError("unexpected indent at: " + line.text));
		}
		const at: int32 | null = keyEnd(line.text);
		if (at == null) { return Result.err(syntaxError("expected key: value at: " + line.text)); }
		const rest: string = line.text.substring(at + 1, line.text.length as int32).trim();
		p.pos = p.pos + 1;
		let value: int32 = 0;
		if (rest.length == 0) {
			value = try p.parseValueBelow(indent, depth);
		} else {
			value = try parseInline(p.file, rest);
		}
		p.file.nodes[node].keys.push(line.text.substring(0, at).trim());
		p.file.nodes[node].kids.push(value);
	}
	return Result.ok(node);
}

// Unity writes a sequence at its key's indent, and an item's map continues at the item's text
// column.
function parseSequence(
	this ref p: BlockParser, indent: int32, depth: int32,
): Result<int32, PrefabError> {
	const node: int32 = addNode(p.file, YamlKind.Sequence, "");
	while (!p.atEnd()) {
		const line: Line = p.lines[p.pos];
		if (line.indent != indent || !isSequenceItem(line.text)) { break; }
		const item: int32 = try p.parseSequenceItem(line, depth);
		p.file.nodes[node].kids.push(item);
	}
	return Result.ok(node);
}

function parseSequenceItem(
	this ref p: BlockParser, line: Line, depth: int32,
): Result<int32, PrefabError> {
	const rest: string = line.text.substring(1, line.text.length as int32);
	const pad: int32 = indentOf(rest);
	const content: string = rest.substring(pad, rest.length as int32);
	if (content.length > 0) {
		p.lines[p.pos] = { indent: line.indent + 1 + pad, text: content };
		return p.parseBlock(depth);
	}
	p.pos = p.pos + 1;
	if (!p.atEnd() && p.lines[p.pos].indent > line.indent) { return p.parseBlock(depth); }
	return Result.ok(addNode(p.file, YamlKind.Scalar, ""));
}

// The map under the type name of a document whose lines are `lines`.
function parseBody(file: PrefabFile, header: string, lines: Vec<Line>): Result<int32, PrefabError> {
	if (lines.length == 0) { return Result.err(syntaxError("empty document: " + header)); }
	let parser: BlockParser = { file, lines, pos: 0 };
	const top: int32 = try parser.parseBlock(0);
	const node: Borrow<YamlNode> = file.nodes[top];
	if (!parser.atEnd() || node.kind != YamlKind.Map || node.kids.length != 1) {
		return Result.err(syntaxError("document is not one typed object: " + header));
	}
	return Result.ok(node.kids[0]);
}

// `--- !u!198 &2953250315399755358`, optionally followed by `stripped`.
function addDocument(
	file: PrefabFile, header: string, lines: Vec<Line>,
): Result<void, PrefabError> {
	const bang: int32 = header.indexOf("!u!") as int32;
	const amp: int32 = header.indexOf(" &") as int32;
	if (bang < 0 || amp < bang) {
		return Result.err(syntaxError("bad document header: " + header));
	}
	const classId: float64 = Number(header.substring(bang + 3, amp));
	const tail: string = header.substring(amp + 2, header.length as int32);
	const space: int32 = tail.indexOf(" ") as int32;
	const fileId: string = space < 0 ? tail : tail.substring(0, space);
	if (Number.isNaN(classId) || fileId.length == 0) {
		return Result.err(syntaxError("bad document header: " + header));
	}
	let body: int32 | null = null;
	if (tail.indexOf("stripped") < 0) { body = try parseBody(file, header, lines); }
	file.documents.push({ classId: classId as int32, fileId, body });
	return Result.ok(null);
}

export function parsePrefab(text: string): Result<PrefabFile, PrefabError> {
	const file = new PrefabFile();
	let header: string | null = null;
	let lines: Vec<Line> = [];
	for (const raw of text.split("\n")) {
		const line: string = raw.endsWith("\r") ? raw.substring(0, (raw.length as int32) - 1) : raw;
		if (line.startsWith("--- ")) {
			if (header != null) { try addDocument(file, header, lines); }
			header = line;
			lines = [];
			continue;
		}
		if (line.trim().length == 0 || line.startsWith("%") || line.startsWith("#")) { continue; }
		if (header == null) {
			return Result.err(syntaxError("content before the first document: " + line));
		}
		if (line.indexOf("\t") >= 0) { return Result.err(syntaxError("tab in: " + line)); }
		const indent: int32 = indentOf(line);
		lines.push({ indent, text: line.substring(indent, line.length as int32) });
	}
	if (header == null) { return Result.err(syntaxError("no document")); }
	try addDocument(file, header, lines);
	return Result.ok(file);
}
