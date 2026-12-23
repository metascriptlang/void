// Unity .prefab (Force Text YAML) to ParticleEffect (docs/PARTICLES-AUTHORING.md §3). Every
// ParticleSystem component (class 198) becomes one system, in hierarchy order, so a sub-emitter
// child comes after its parent. Only ParticleSystem serializedVersion 8 is read, and every field
// the importer maps must be present; a value the asset cannot hold is an error naming its path.
//
// Not read, because no ParticleSystemAsset field holds them and a particle simulation does not
// depend on them: materials, shadows, probes, lightmap and GI keys, sorting layer and mask
// interaction, GPU instancing, mesh and sprite references, custom vertex streams, shape texture
// clip settings, collision quality/voxelSize/maxCollisionShapes/colliderForce keys,
// collidesWithDynamic, interiorCollisions, trigger colliderQueryMode, trail shadowBias and
// generateLightingData, custom data labels, the soft particle and camera fade distances (Unity
// keeps those on the material). Left at the asset default: space2D. A system without a
// ParticleSystemRenderer, or with a disabled one, gets RenderMode.None. An Rigidbody emitter
// velocity mode reads as Transform when the prefab has no Rigidbody, as Unity does.

import { Vec3, vec3 } from "../math/math3d";
import {
	CollisionMode, CollisionModule, CollisionPlane, CollisionType, ColorBySpeedModule,
	ColorOverLifetimeModule, CullingMode, CustomDataMode, CustomDataModule, CustomDataStream,
	EmissionModule, EmitterVelocityMode, ExternalForcesModule, ForceOverLifetimeModule,
	GravitySource, InheritVelocityMode, InheritVelocityModule, LifetimeByEmitterSpeedModule,
	LightsModule, LimitVelocityOverLifetimeModule, MainModule, MeshShapeType, NoiseModule,
	NoiseQuality, ParticleEffect, ParticleSortMode, ParticleSystemAsset, Range, RenderAlignment,
	RendererModule, RenderMode, RingBufferMode, RotationBySpeedModule, RotationOverLifetimeModule,
	ScalingMode, ShapeModule, ShapeMultiModeValue, ShapeType, SimulationSpace, SizeBySpeedModule,
	SizeOverLifetimeModule, StopAction, SubEmitterProperty, SubEmittersModule, SubEmitterType,
	TextureSheetAnimationModule, TextureSheetAnimationType, TextureSheetMode, TextureSheetRowMode,
	TextureSheetTimeMode, TrailMode, TrailModule, TrailTextureMode, TriggerAction, TriggerModule,
	VelocityOverLifetimeModule,
} from "./asset";
import {
	AlphaKey, AnimationCurve, ColorKey, CurveKey, CurveMode, Gradient, GradientKind, GradientMode,
	MAX_GRADIENT_KEYS, MinMaxCurve, MinMaxGradient, ParticleColor, ParticleColorSpace, rgbaColor,
	WeightedMode, WHITE,
} from "./curve";

export enum PrefabErrorKind {
	Syntax,
	UnsupportedVersion,
	MissingField,
	BadNumber,
	BadEnum,
	BadReference,
	// A value the asset cannot hold.
	Unsupported,
	// A sub-emitter that is not after its parent in hierarchy order.
	SubEmitterOrder,
	NoParticleSystem,
}

// `path` is the first failing field, such as
// `ParticleSystem[1].InitialModule.startLifetime.minMaxState`.
export struct PrefabError {
	kind: PrefabErrorKind;
	path: string;
	detail: string;
}

enum YamlKind {
	Scalar,
	Map,
	Sequence,
}

// A node of the parsed YAML. A Map pairs keys[i] with kids[i]; a Sequence has kids only.
struct YamlNode {
	kind: YamlKind;
	text: string;
	keys: Vec<string>;
	kids: Vec<int32>;
}

struct PrefabDocument {
	classId: int32;
	fileId: string;
	// The map under the document's type name, null when the document is stripped.
	body: int32 | null;
}

class PrefabFile {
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

const MAX_DEPTH: int32 = 64;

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

function parsePrefab(text: string): Result<PrefabFile, PrefabError> {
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

// A node of the file and the path an error in it names. A stripped document has no node, so every
// field of it is missing.
struct Place {
	file: PrefabFile;
	node: int32 | null;
	path: string;
}

function errorAt(this at: Place, key: string, kind: PrefabErrorKind, detail: string): PrefabError {
	return { kind, path: `${at.path}.${key}`, detail };
}

function unsupported(this at: Place, key: string, detail: string): PrefabError {
	return at.errorAt(key, PrefabErrorKind.Unsupported, detail);
}

function childOf(this at: Place, key: string): Result<int32, PrefabError> {
	if (at.node != null) {
		const node: Borrow<YamlNode> = at.file.nodes[at.node];
		for (let i = 0; node.kind == YamlKind.Map && i < (node.keys.length as int32); i++) {
			if (node.keys[i] == key) { return Result.ok(node.kids[i]); }
		}
	}
	return Result.err(at.errorAt(key, PrefabErrorKind.MissingField, ""));
}

function field(this at: Place, key: string): Result<Place, PrefabError> {
	const node: int32 = try at.childOf(key);
	return Result.ok({ file: at.file, node, path: `${at.path}.${key}` });
}

function text(this at: Place, key: string): Result<string, PrefabError> {
	const child: int32 = try at.childOf(key);
	const node: Borrow<YamlNode> = at.file.nodes[child];
	if (node.kind != YamlKind.Scalar) {
		return Result.err(at.errorAt(key, PrefabErrorKind.Syntax, "expected a scalar"));
	}
	return Result.ok(node.text);
}

function parsed(this at: Place, key: string): Result<float64, PrefabError> {
	const written: string = try at.text(key);
	const value: float64 = Number(written);
	if (written.length == 0 || Number.isNaN(value)) {
		return Result.err(at.errorAt(key, PrefabErrorKind.BadNumber, written));
	}
	return Result.ok(value);
}

function number(this at: Place, key: string): Result<float32, PrefabError> {
	const value: float64 = try at.parsed(key);
	return Result.ok(value as float32);
}

function whole(
	this at: Place, key: string, low: float64, high: float64,
): Result<float64, PrefabError> {
	const value: float64 = try at.parsed(key);
	if (value != Math.floor(value) || value < low || value > high) {
		const written: string = try at.text(key);
		return Result.err(at.errorAt(key, PrefabErrorKind.BadNumber, written));
	}
	return Result.ok(value);
}

function integer(this at: Place, key: string): Result<int32, PrefabError> {
	const value: float64 = try at.whole(key, -2147483648.0, 2147483647.0);
	return Result.ok(value as int32);
}

function natural(this at: Place, key: string): Result<uint32, PrefabError> {
	const value: float64 = try at.whole(key, 0.0, 4294967295.0);
	return Result.ok(value as uint32);
}

function flag(this at: Place, key: string): Result<boolean, PrefabError> {
	const written: string = try at.text(key);
	if (written != "0" && written != "1") {
		return Result.err(at.errorAt(key, PrefabErrorKind.BadNumber, written));
	}
	return Result.ok(written == "1");
}

// An enum Unity writes as an integer in [0, count).
function oneOf(this at: Place, key: string, count: int32): Result<int32, PrefabError> {
	const value: int32 = try at.integer(key);
	if (value < 0 || value >= count) {
		return Result.err(at.errorAt(key, PrefabErrorKind.BadEnum, value.toString()));
	}
	return Result.ok(value);
}

function vector(this at: Place, key: string): Result<Vec3, PrefabError> {
	const v: Place = try at.field(key);
	return Result.ok(vec3(try v.number("x"), try v.number("y"), try v.number("z")));
}

// A Vector2, its ends in x and y.
function range(this at: Place, key: string): Result<Range, PrefabError> {
	const v: Place = try at.field(key);
	return Result.ok({ min: try v.number("x"), max: try v.number("y") });
}

function color(this at: Place, key: string): Result<ParticleColor, PrefabError> {
	const c: Place = try at.field(key);
	return Result.ok(rgbaColor(
		try c.number("r"), try c.number("g"), try c.number("b"), try c.number("a"),
	));
}

function items(this at: Place, key: string): Result<Vec<Place>, PrefabError> {
	const child: int32 = try at.childOf(key);
	if (at.file.nodes[child].kind != YamlKind.Sequence) {
		return Result.err(at.errorAt(key, PrefabErrorKind.Syntax, "expected a sequence"));
	}
	const kids: Vec<int32> = at.file.nodes[child].kids;
	let found: Vec<Place> = [];
	for (let i = 0; i < (kids.length as int32); i++) {
		found.push({ file: at.file, node: kids[i], path: `${at.path}.${key}[${i}]` });
	}
	return Result.ok(found);
}

// The fileID of a `{fileID: ...}` reference; "0" is the null reference.
function reference(this at: Place, key: string): Result<string, PrefabError> {
	const v: Place = try at.field(key);
	return v.text("fileID");
}

function layerMask(this at: Place, key: string): Result<uint32, PrefabError> {
	const mask: Place = try at.field(key);
	return mask.natural("m_Bits");
}

const GRADIENT_TIME: float32 = 65535.0;
const ONE_THIRD: float32 = (1.0 / 3.0) as float32;
const CLAMP: int32 = 2;

function curveKey(item: Place): Result<CurveKey, PrefabError> {
	const mode: WeightedMode = (try item.oneOf("weightedMode", 4)) as WeightedMode;
	const inWeight: float32 = try item.number("inWeight");
	const outWeight: float32 = try item.number("outWeight");
	const readsIn: boolean = mode == WeightedMode.In || mode == WeightedMode.Both;
	const readsOut: boolean = mode == WeightedMode.Out || mode == WeightedMode.Both;
	return Result.ok({
		time: try item.number("time"),
		value: try item.number("value"),
		inSlope: try item.number("inSlope"),
		outSlope: try item.number("outSlope"),
		weightedMode: mode,
		inWeight: readsIn ? inWeight : ONE_THIRD,
		outWeight: readsOut ? outWeight : ONE_THIRD,
	});
}

function animationCurve(this at: Place, key: string): Result<AnimationCurve, PrefabError> {
	const c: Place = try at.field(key);
	let keys: Vec<CurveKey> = [];
	for (const item of try c.items("m_Curve")) { keys.push(try curveKey(item)); }
	for (const infinity of ["m_PreInfinity", "m_PostInfinity"]) {
		if ((try c.integer(infinity)) != CLAMP) {
			return Result.err(c.unsupported(infinity, "only Clamp is read"));
		}
	}
	return Result.ok({ keys });
}

function curve(this at: Place, key: string): Result<MinMaxCurve, PrefabError> {
	const c: Place = try at.field(key);
	return Result.ok({
		mode: (try c.oneOf("minMaxState", 4)) as CurveMode,
		scalar: try c.number("scalar"),
		minScalar: try c.number("minScalar"),
		maxCurve: try c.animationCurve("maxCurve"),
		minCurve: try c.animationCurve("minCurve"),
	});
}

function checkKeyCount(g: Place, key: string, count: int32): Result<void, PrefabError> {
	if (count < 1 || count > MAX_GRADIENT_KEYS) {
		return Result.err(g.errorAt(key, PrefabErrorKind.BadNumber, count.toString()));
	}
	return Result.ok(null);
}

function plainGradient(this at: Place, key: string): Result<Gradient, PrefabError> {
	const g: Place = try at.field(key);
	const mode: GradientMode = (try g.oneOf("m_Mode", 3)) as GradientMode;
	// -1 is Unity's "project colour space", which a prefab does not carry.
	const space: int32 = try g.integer("m_ColorSpace");
	if (space < -1 || space > 1) {
		return Result.err(g.errorAt("m_ColorSpace", PrefabErrorKind.BadEnum, space.toString()));
	}
	const colorCount: int32 = try g.integer("m_NumColorKeys");
	const alphaCount: int32 = try g.integer("m_NumAlphaKeys");
	try checkKeyCount(g, "m_NumColorKeys", colorCount);
	try checkKeyCount(g, "m_NumAlphaKeys", alphaCount);
	let colorKeys: Vec<ColorKey> = [];
	for (let i = 0; i < colorCount; i++) {
		const c: ParticleColor = try g.color(`key${i}`);
		const time: float32 = try g.number(`ctime${i}`);
		colorKeys.push({ color: rgbaColor(c.r, c.g, c.b, 1.0), time: time / GRADIENT_TIME });
	}
	let alphaKeys: Vec<AlphaKey> = [];
	for (let i = 0; i < alphaCount; i++) {
		const c: ParticleColor = try g.color(`key${i}`);
		const time: float32 = try g.number(`atime${i}`);
		alphaKeys.push({ alpha: c.a, time: time / GRADIENT_TIME });
	}
	const colorSpace: ParticleColorSpace = space == 1
		? ParticleColorSpace.Linear
		: ParticleColorSpace.Gamma;
	return Result.ok({ colorKeys, alphaKeys, mode, colorSpace });
}

function gradient(this at: Place, key: string): Result<MinMaxGradient, PrefabError> {
	const c: Place = try at.field(key);
	return Result.ok({
		mode: (try c.oneOf("minMaxState", 5)) as GradientKind,
		minColor: try c.color("minColor"),
		maxColor: try c.color("maxColor"),
		maxGradient: try c.plainGradient("maxGradient"),
		minGradient: try c.plainGradient("minGradient"),
	});
}

const TRANSFORM: int32 = 4;
const RIGIDBODY_2D: int32 = 50;
const RIGIDBODY: int32 = 54;
const PARTICLE_SYSTEM: int32 = 198;
const RECT_TRANSFORM: int32 = 224;
const PREFAB_INSTANCE: int32 = 1001;

// The path of an error in the prefab's own tree.
const HIERARCHY: string = "hierarchy";

function documentOf(this file: PrefabFile, fileId: string): int32 | null {
	for (let i = 0; i < (file.documents.length as int32); i++) {
		if (file.documents[i].fileId == fileId) { return i; }
	}
	return null;
}

function placeOf(this file: PrefabFile, document: int32, path: string): Place {
	return { file, node: file.documents[document].body, path };
}

function isTransform(this document: PrefabDocument): boolean {
	return document.classId == TRANSFORM || document.classId == RECT_TRANSFORM;
}

function hasRigidbody(this file: PrefabFile): boolean {
	for (let i = 0; i < (file.documents.length as int32); i++) {
		const classId: int32 = file.documents[i].classId;
		if (classId == RIGIDBODY || classId == RIGIDBODY_2D) { return true; }
	}
	return false;
}

// The document of class `classId` among the components of the GameObject of document `document`. An
// error names a field of `path`.
function componentOf(
	this file: PrefabFile, document: int32, classId: int32, path: string,
): Result<int32 | null, PrefabError> {
	const object: int32 | null = file.documentOf(
		try file.placeOf(document, path).reference("m_GameObject"),
	);
	if (object == null) { return Result.ok(null); }
	for (const item of try file.placeOf(object, path).items("m_Component")) {
		const entry: Place = { ...item, path };
		const component: int32 | null = file.documentOf(try entry.reference("component"));
		if (component != null && file.documents[component].classId == classId) {
			return Result.ok(component);
		}
	}
	return Result.ok(null);
}

// Depth-first from a transform: the particle systems on its GameObject, then its children's.
function collect(
	file: PrefabFile, transform: int32, depth: int32, ref order: Vec<int32>,
): Result<void, PrefabError> {
	if (depth > MAX_DEPTH) {
		return Result.err({
			kind: PrefabErrorKind.Syntax,
			path: HIERARCHY,
			detail: `transform hierarchy deeper than ${MAX_DEPTH}`,
		});
	}
	const system: int32 | null = try file.componentOf(transform, PARTICLE_SYSTEM, HIERARCHY);
	if (system != null) { order.push(system); }
	for (const item of try file.placeOf(transform, HIERARCHY).items("m_Children")) {
		const entry: Place = { ...item, path: HIERARCHY };
		const child: int32 | null = file.documentOf(try entry.text("fileID"));
		if (child == null) {
			return Result.err({
				kind: PrefabErrorKind.BadReference,
				path: HIERARCHY,
				detail: "a child transform is not in the prefab",
			});
		}
		try collect(file, child, depth + 1, order);
	}
	return Result.ok(null);
}

// The documents of the prefab's particle systems, in hierarchy order.
function systemsOf(file: PrefabFile): Result<Vec<int32>, PrefabError> {
	for (let d = 0; d < (file.documents.length as int32); d++) {
		if (file.documents[d].classId == PREFAB_INSTANCE) {
			return Result.err({
				kind: PrefabErrorKind.Unsupported,
				path: "PrefabInstance",
				detail: "a nested or variant prefab has overrides to resolve",
			});
		}
	}
	let order: Vec<int32> = [];
	for (let d = 0; d < (file.documents.length as int32); d++) {
		if (!file.documents[d].isTransform() || file.documents[d].body == null) { continue; }
		const father: string = try file.placeOf(d, HIERARCHY).reference("m_Father");
		if (father == "0") { try collect(file, d, 0, order); }
	}
	if (order.length == 0) {
		return Result.err({
			kind: PrefabErrorKind.NoParticleSystem,
			path: "ParticleSystem",
			detail: "the prefab has no ParticleSystem component",
		});
	}
	return Result.ok(order);
}

function rotate(q: Vec3, w: float32, v: Vec3): Vec3 {
	const t: Vec3 = vec3(
		2.0 * (q.y * v.z - q.z * v.y), 2.0 * (q.z * v.x - q.x * v.z), 2.0 * (q.x * v.y - q.y * v.x),
	);
	return vec3(
		v.x + w * t.x + (q.y * t.z - q.z * t.y),
		v.y + w * t.y + (q.z * t.x - q.x * t.z),
		v.z + w * t.z + (q.x * t.y - q.y * t.x),
	);
}

// A collision plane from a Transform document: its world position and its up axis, with the
// prefab root at the origin.
function planeOf(
	file: PrefabFile, transform: int32, path: string,
): Result<CollisionPlane, PrefabError> {
	let next: int32 | null = transform;
	let point: Vec3 = vec3(0.0, 0.0, 0.0);
	let normal: Vec3 = vec3(0.0, 1.0, 0.0);
	for (let depth = 0; depth < MAX_DEPTH; depth++) {
		if (next == null) { break; }
		const at: Place = file.placeOf(next, path);
		const turn: Place = { ...(try at.field("m_LocalRotation")), path };
		const q: Vec3 = vec3(try turn.number("x"), try turn.number("y"), try turn.number("z"));
		const w: float32 = try turn.number("w");
		const position: Vec3 = try at.vector("m_LocalPosition");
		const scale: Vec3 = try at.vector("m_LocalScale");
		if (depth == 0) {
			point = position;
		} else {
			const scaled: Vec3 = vec3(point.x * scale.x, point.y * scale.y, point.z * scale.z);
			const turned: Vec3 = rotate(q, w, scaled);
			point = vec3(position.x + turned.x, position.y + turned.y, position.z + turned.z);
		}
		normal = rotate(q, w, normal);
		const father: string = try at.reference("m_Father");
		next = father == "0" ? null : file.documentOf(father);
	}
	return Result.ok({ point, normal });
}

function spaceOf(world: boolean): SimulationSpace {
	return world ? SimulationSpace.World : SimulationSpace.Local;
}

function readMain(
	ps: Place, hasRigidbody: boolean, ref main: MainModule,
): Result<void, PrefabError> {
	main.duration = try ps.number("lengthInSec");
	main.loop = try ps.flag("looping");
	main.prewarm = try ps.flag("prewarm");
	main.playOnAwake = try ps.flag("playOnAwake");
	main.startDelay = try ps.curve("startDelay");
	main.simulationSpeed = try ps.number("simulationSpeed");
	main.stopAction = (try ps.oneOf("stopAction", 4)) as StopAction;
	main.cullingMode = (try ps.oneOf("cullingMode", 4)) as CullingMode;
	main.ringBufferMode = (try ps.oneOf("ringBufferMode", 3)) as RingBufferMode;
	main.ringBufferLoopRange = try ps.range("ringBufferLoopRange");
	main.useAutoRandomSeed = try ps.flag("autoRandomSeed");
	main.randomSeed = try ps.natural("randomSeed");
	main.scalingMode = (try ps.oneOf("scalingMode", 3)) as ScalingMode;
	if (try ps.flag("useUnscaledTime")) {
		return Result.err(ps.unsupported("useUnscaledTime", "the asset has no unscaled time"));
	}
	// moveWithTransform holds ParticleSystemSimulationSpace: 0 Local, 1 World, 2 Custom.
	const space: int32 = try ps.oneOf("moveWithTransform", 3);
	if (space == 2) {
		return Result.err(ps.unsupported("moveWithTransform", "custom simulation space"));
	}
	main.simulationSpace = spaceOf(space == 1);
	const velocityMode: int32 = try ps.oneOf("emitterVelocityMode", 3);
	if (velocityMode == 1 && hasRigidbody) {
		return Result.err(ps.unsupported("emitterVelocityMode", "Rigidbody emitter velocity"));
	}
	main.emitterVelocityMode = velocityMode == 2
		? EmitterVelocityMode.Custom
		: EmitterVelocityMode.Transform;
	return readInitial(try ps.field("InitialModule"), main);
}

function readInitial(m: Place, ref main: MainModule): Result<void, PrefabError> {
	main.startLifetime = try m.curve("startLifetime");
	main.startSpeed = try m.curve("startSpeed");
	main.startSize3D = try m.flag("size3D");
	main.startSizeX = try m.curve("startSize");
	main.startSizeY = try m.curve("startSizeY");
	main.startSizeZ = try m.curve("startSizeZ");
	main.startRotation3D = try m.flag("rotation3D");
	main.startRotationX = try m.curve("startRotationX");
	main.startRotationY = try m.curve("startRotationY");
	main.startRotationZ = try m.curve("startRotation");
	main.flipRotation = try m.number("randomizeRotationDirection");
	main.startColor = try m.gradient("startColor");
	main.gravitySource = (try m.oneOf("gravitySource", 2)) as GravitySource;
	main.gravityModifier = try m.curve("gravityModifier");
	main.maxParticles = try m.integer("maxNumParticles");
	main.emitterVelocity = try m.vector("customEmitterVelocity");
	return Result.ok(null);
}

function readEmission(m: Place, ref emission: EmissionModule): Result<void, PrefabError> {
	emission.enabled = try m.flag("enabled");
	emission.rateOverTime = try m.curve("rateOverTime");
	emission.rateOverDistance = try m.curve("rateOverDistance");
	emission.bursts = [];
	for (const item of try m.items("m_Bursts")) {
		emission.bursts.push({
			time: try item.number("time"),
			count: try item.curve("countCurve"),
			cycleCount: try item.integer("cycleCount"),
			repeatInterval: try item.number("repeatInterval"),
			probability: try item.number("probability"),
		});
	}
	return Result.ok(null);
}

// Unity's shape numbering; the shell variants (1, 3, 7, 9, 11) are the base shape at thickness 0.
function shapeTypeOf(v: int32): ShapeType {
	return match (v) {
		0 | 1 => ShapeType.Sphere,
		2 | 3 => ShapeType.Hemisphere,
		4 | 7 => ShapeType.Cone,
		5 => ShapeType.Box,
		6 => ShapeType.Mesh,
		8 | 9 => ShapeType.ConeVolume,
		10 | 11 => ShapeType.Circle,
		12 => ShapeType.SingleSidedEdge,
		13 => ShapeType.MeshRenderer,
		14 => ShapeType.SkinnedMeshRenderer,
		15 => ShapeType.BoxShell,
		16 => ShapeType.BoxEdge,
		17 => ShapeType.Donut,
		18 => ShapeType.Rectangle,
		19 => ShapeType.Sprite,
		_ => ShapeType.SpriteRenderer,
	};
}

function isShell(v: int32): boolean {
	return match (v) {
		1 | 3 | 7 | 9 | 11 => true,
		_ => false,
	};
}

function readShape(m: Place, ref shape: ShapeModule): Result<void, PrefabError> {
	shape.enabled = try m.flag("enabled");
	const unityType: int32 = try m.oneOf("type", 21);
	shape.shapeType = shapeTypeOf(unityType);
	const thickness: float32 = try m.number("radiusThickness");
	shape.radiusThickness = isShell(unityType) ? 0.0 : thickness;
	shape.angle = try m.number("angle");
	shape.length = try m.number("length");
	shape.boxThickness = try m.vector("boxThickness");
	shape.donutRadius = try m.number("donutRadius");
	shape.meshShapeType = (try m.oneOf("placementMode", 3)) as MeshShapeType;
	shape.normalOffset = try m.number("m_MeshNormalOffset");
	shape.position = try m.vector("m_Position");
	shape.rotation = try m.vector("m_Rotation");
	shape.scale = try m.vector("m_Scale");
	shape.alignToDirection = try m.flag("alignToDirection");
	shape.randomDirectionAmount = try m.number("randomDirectionAmount");
	shape.sphericalDirectionAmount = try m.number("sphericalDirectionAmount");
	shape.randomPositionAmount = try m.number("randomPositionAmount");
	if ((try m.reference("m_Texture")) != "0") {
		return Result.err(m.unsupported("m_Texture", "shape texture tint and clip"));
	}
	const radius: Place = try m.field("radius");
	shape.radius = try radius.number("value");
	shape.radiusMode = (try radius.oneOf("mode", 4)) as ShapeMultiModeValue;
	shape.radiusSpread = try radius.number("spread");
	shape.radiusSpeed = try radius.curve("speed");
	const arc: Place = try m.field("arc");
	shape.arc = try arc.number("value");
	shape.arcMode = (try arc.oneOf("mode", 4)) as ShapeMultiModeValue;
	shape.arcSpread = try arc.number("spread");
	shape.arcSpeed = try arc.curve("speed");
	return Result.ok(null);
}

function readVelocity(
	m: Place, ref velocity: VelocityOverLifetimeModule,
): Result<void, PrefabError> {
	velocity.enabled = try m.flag("enabled");
	velocity.x = try m.curve("x");
	velocity.y = try m.curve("y");
	velocity.z = try m.curve("z");
	velocity.space = spaceOf(try m.flag("inWorldSpace"));
	velocity.orbitalX = try m.curve("orbitalX");
	velocity.orbitalY = try m.curve("orbitalY");
	velocity.orbitalZ = try m.curve("orbitalZ");
	velocity.orbitalOffsetX = try m.curve("orbitalOffsetX");
	velocity.orbitalOffsetY = try m.curve("orbitalOffsetY");
	velocity.orbitalOffsetZ = try m.curve("orbitalOffsetZ");
	velocity.radial = try m.curve("radial");
	velocity.speedModifier = try m.curve("speedModifier");
	return Result.ok(null);
}

function readLimitVelocity(
	m: Place, ref limit: LimitVelocityOverLifetimeModule,
): Result<void, PrefabError> {
	limit.enabled = try m.flag("enabled");
	limit.separateAxes = try m.flag("separateAxis");
	limit.limit = try m.curve("magnitude");
	limit.limitX = try m.curve("x");
	limit.limitY = try m.curve("y");
	limit.limitZ = try m.curve("z");
	limit.space = spaceOf(try m.flag("inWorldSpace"));
	limit.dampen = try m.number("dampen");
	limit.drag = try m.curve("drag");
	limit.multiplyDragByParticleSize = try m.flag("multiplyDragByParticleSize");
	limit.multiplyDragByParticleVelocity = try m.flag("multiplyDragByParticleVelocity");
	return Result.ok(null);
}

function readInheritVelocity(
	m: Place, ref inherit: InheritVelocityModule,
): Result<void, PrefabError> {
	inherit.enabled = try m.flag("enabled");
	inherit.mode = (try m.oneOf("m_Mode", 2)) as InheritVelocityMode;
	inherit.curve = try m.curve("m_Curve");
	return Result.ok(null);
}

function readLifetimeBySpeed(
	m: Place, ref lifetime: LifetimeByEmitterSpeedModule,
): Result<void, PrefabError> {
	lifetime.enabled = try m.flag("enabled");
	lifetime.curve = try m.curve("m_Curve");
	lifetime.range = try m.range("m_Range");
	return Result.ok(null);
}

function readForce(m: Place, ref force: ForceOverLifetimeModule): Result<void, PrefabError> {
	force.enabled = try m.flag("enabled");
	force.x = try m.curve("x");
	force.y = try m.curve("y");
	force.z = try m.curve("z");
	force.space = spaceOf(try m.flag("inWorldSpace"));
	force.randomized = try m.flag("randomizePerFrame");
	return Result.ok(null);
}

function readExternalForces(
	m: Place, ref external: ExternalForcesModule,
): Result<void, PrefabError> {
	external.enabled = try m.flag("enabled");
	external.multiplier = try m.curve("multiplierCurve");
	if ((try m.oneOf("influenceFilter", 3)) != 0) {
		return Result.err(m.unsupported("influenceFilter", "force field lists are references"));
	}
	external.influenceMask = try m.layerMask("influenceMask");
	return Result.ok(null);
}

function readColor(m: Place, ref color: ColorOverLifetimeModule): Result<void, PrefabError> {
	color.enabled = try m.flag("enabled");
	color.color = try m.gradient("gradient");
	return Result.ok(null);
}

function readColorBySpeed(m: Place, ref color: ColorBySpeedModule): Result<void, PrefabError> {
	color.enabled = try m.flag("enabled");
	color.color = try m.gradient("gradient");
	color.range = try m.range("range");
	return Result.ok(null);
}

function readSize(m: Place, ref size: SizeOverLifetimeModule): Result<void, PrefabError> {
	size.enabled = try m.flag("enabled");
	size.separateAxes = try m.flag("separateAxes");
	size.x = try m.curve("curve");
	size.y = try m.curve("y");
	size.z = try m.curve("z");
	return Result.ok(null);
}

function readSizeBySpeed(m: Place, ref size: SizeBySpeedModule): Result<void, PrefabError> {
	size.enabled = try m.flag("enabled");
	size.separateAxes = try m.flag("separateAxes");
	size.x = try m.curve("curve");
	size.y = try m.curve("y");
	size.z = try m.curve("z");
	size.range = try m.range("range");
	return Result.ok(null);
}

// Radians per second in the file and in the asset.
function readRotation(
	m: Place, ref rotation: RotationOverLifetimeModule,
): Result<void, PrefabError> {
	rotation.enabled = try m.flag("enabled");
	rotation.separateAxes = try m.flag("separateAxes");
	rotation.x = try m.curve("x");
	rotation.y = try m.curve("y");
	rotation.z = try m.curve("curve");
	return Result.ok(null);
}

function readRotationBySpeed(
	m: Place, ref rotation: RotationBySpeedModule,
): Result<void, PrefabError> {
	rotation.enabled = try m.flag("enabled");
	rotation.separateAxes = try m.flag("separateAxes");
	rotation.x = try m.curve("x");
	rotation.y = try m.curve("y");
	rotation.z = try m.curve("curve");
	rotation.range = try m.range("range");
	return Result.ok(null);
}

function readNoise(m: Place, ref noise: NoiseModule): Result<void, PrefabError> {
	noise.enabled = try m.flag("enabled");
	noise.separateAxes = try m.flag("separateAxes");
	noise.strengthX = try m.curve("strength");
	noise.strengthY = try m.curve("strengthY");
	noise.strengthZ = try m.curve("strengthZ");
	noise.frequency = try m.number("frequency");
	noise.scrollSpeed = try m.curve("scrollSpeed");
	noise.damping = try m.flag("damping");
	noise.octaveCount = try m.integer("octaves");
	noise.octaveMultiplier = try m.number("octaveMultiplier");
	noise.octaveScale = try m.number("octaveScale");
	noise.quality = (try m.oneOf("quality", 3)) as NoiseQuality;
	noise.remapEnabled = try m.flag("remapEnabled");
	noise.remapX = try m.curve("remap");
	noise.remapY = try m.curve("remapY");
	noise.remapZ = try m.curve("remapZ");
	noise.positionAmount = try m.curve("positionAmount");
	noise.rotationAmount = try m.curve("rotationAmount");
	noise.sizeAmount = try m.curve("sizeAmount");
	return Result.ok(null);
}

function readTextureSheet(
	m: Place, ref sheet: TextureSheetAnimationModule,
): Result<void, PrefabError> {
	sheet.enabled = try m.flag("enabled");
	sheet.mode = (try m.oneOf("mode", 2)) as TextureSheetMode;
	sheet.numTilesX = try m.integer("tilesX");
	sheet.numTilesY = try m.integer("tilesY");
	sheet.animation = (try m.oneOf("animationType", 2)) as TextureSheetAnimationType;
	const rowMode: int32 = try m.oneOf("rowMode", 3);
	if (rowMode == 2) { return Result.err(m.unsupported("rowMode", "mesh index rows")); }
	sheet.rowMode = rowMode == 1 ? TextureSheetRowMode.Random : TextureSheetRowMode.Custom;
	sheet.rowIndex = try m.integer("rowIndex");
	sheet.timeMode = (try m.oneOf("timeMode", 3)) as TextureSheetTimeMode;
	sheet.frameOverTime = try m.curve("frameOverTime");
	sheet.startFrame = try m.curve("startFrame");
	sheet.fps = try m.number("fps");
	sheet.speedRange = try m.range("speedRange");
	sheet.cycleCount = try m.integer("cycles");
	sheet.flipU = try m.number("flipU");
	sheet.flipV = try m.number("flipV");
	const sprites: Vec<Place> = try m.items("sprites");
	sheet.spriteCount = sprites.length as int32;
	return Result.ok(null);
}

function readCollision(m: Place, ref collision: CollisionModule): Result<void, PrefabError> {
	collision.enabled = try m.flag("enabled");
	collision.collisionType = (try m.oneOf("type", 2)) as CollisionType;
	collision.mode = (try m.oneOf("collisionMode", 2)) as CollisionMode;
	collision.dampen = try m.curve("m_Dampen");
	collision.bounce = try m.curve("m_Bounce");
	collision.lifetimeLoss = try m.curve("m_EnergyLossOnCollision");
	collision.minKillSpeed = try m.number("minKillSpeed");
	collision.maxKillSpeed = try m.number("maxKillSpeed");
	collision.radiusScale = try m.number("radiusScale");
	collision.sendCollisionMessages = try m.flag("collisionMessages");
	collision.collidesWith = try m.layerMask("collidesWith");
	collision.planes = [];
	for (const item of try m.items("m_Planes")) {
		const id: string = try item.text("fileID");
		if (id == "0") { continue; }
		const transform: int32 | null = m.file.documentOf(id);
		if (transform == null || !m.file.documents[transform].isTransform()) {
			return Result.err({ kind: PrefabErrorKind.BadReference, path: item.path, detail: id });
		}
		collision.planes.push(try planeOf(m.file, transform, item.path));
	}
	return Result.ok(null);
}

function readTrigger(m: Place, ref trigger: TriggerModule): Result<void, PrefabError> {
	trigger.enabled = try m.flag("enabled");
	trigger.inside = (try m.oneOf("inside", 3)) as TriggerAction;
	trigger.outside = (try m.oneOf("outside", 3)) as TriggerAction;
	trigger.enter = (try m.oneOf("enter", 3)) as TriggerAction;
	trigger.exit = (try m.oneOf("exit", 3)) as TriggerAction;
	trigger.radiusScale = try m.number("radiusScale");
	for (const item of try m.items("primitives")) {
		if ((try item.text("fileID")) != "0") {
			return Result.err({
				kind: PrefabErrorKind.Unsupported,
				path: item.path,
				detail: "trigger colliders are scene references",
			});
		}
	}
	return Result.ok(null);
}

// The last system whose component is `id`.
function systemOf(ids: Vec<string>, id: string): int32 | null {
	for (let s = (ids.length as int32) - 1; s >= 0; s--) {
		if (ids[s] == id) { return s; }
	}
	return null;
}

// `ids` are the components of the prefab's systems in hierarchy order, `parent` this one's index.
function readSubEmitters(
	m: Place, ids: Vec<string>, parent: int32, ref links: SubEmittersModule,
): Result<void, PrefabError> {
	links.enabled = try m.flag("enabled");
	links.subEmitters = [];
	const entries: Vec<Place> = try m.items("subEmitters");
	if (!links.enabled) { return Result.ok(null); }
	for (const item of entries) {
		const id: string = try item.reference("emitter");
		const kind: int32 = try item.oneOf("type", 5);
		const bits: int32 = try item.integer("properties");
		const emitProbability: float32 = try item.number("emitProbability");
		if (bits < 0 || bits > 31) {
			return Result.err(item.errorAt("properties", PrefabErrorKind.BadEnum, bits.toString()));
		}
		if (id == "0") { continue; }
		const child: int32 | null = systemOf(ids, id);
		if (child == null) {
			return Result.err(item.errorAt("emitter", PrefabErrorKind.BadReference, id));
		}
		if (child <= parent) {
			const detail: string = `child ${child} is not after parent ${parent}`;
			return Result.err(item.errorAt("emitter", PrefabErrorKind.SubEmitterOrder, detail));
		}
		links.subEmitters.push({
			system: child,
			subEmitterType: kind as SubEmitterType,
			properties: (bits as uint8) as BitSet<SubEmitterProperty>,
			emitProbability,
		});
	}
	return Result.ok(null);
}

const LIGHT: int32 = 108;

// A Light component's colour for the Lights module, or white when the module names none.
function lightColor(m: Place): Result<ParticleColor, PrefabError> {
	const id: string = try m.reference("light");
	if (id == "0") { return Result.ok(WHITE); }
	const light: int32 | null = m.file.documentOf(id);
	if (light == null || m.file.documents[light].classId != LIGHT) {
		return Result.err(m.errorAt("light", PrefabErrorKind.BadReference, id));
	}
	return m.file.placeOf(light, m.path).color("m_Color");
}

function readLights(m: Place, ref lights: LightsModule): Result<void, PrefabError> {
	lights.enabled = try m.flag("enabled");
	lights.ratio = try m.number("ratio");
	lights.useRandomDistribution = try m.flag("randomDistribution");
	lights.useParticleColor = try m.flag("color");
	lights.sizeAffectsRange = try m.flag("range");
	lights.alphaAffectsIntensity = try m.flag("intensity");
	lights.range = try m.curve("rangeCurve");
	lights.intensity = try m.curve("intensityCurve");
	lights.maxLights = try m.integer("maxLights");
	lights.color = try lightColor(m);
	return Result.ok(null);
}

function readTrails(m: Place, ref trails: TrailModule): Result<void, PrefabError> {
	trails.enabled = try m.flag("enabled");
	trails.mode = (try m.oneOf("mode", 2)) as TrailMode;
	trails.ratio = try m.number("ratio");
	trails.lifetime = try m.curve("lifetime");
	trails.minVertexDistance = try m.number("minVertexDistance");
	trails.textureMode = (try m.oneOf("textureMode", 5)) as TrailTextureMode;
	const scale: Place = try m.field("textureScale");
	trails.textureScale = vec3(try scale.number("x"), try scale.number("y"), 0.0);
	trails.worldSpace = try m.flag("worldSpace");
	trails.dieWithParticles = try m.flag("dieWithParticles");
	trails.sizeAffectsWidth = try m.flag("sizeAffectsWidth");
	trails.sizeAffectsLifetime = try m.flag("sizeAffectsLifetime");
	trails.inheritParticleColor = try m.flag("inheritParticleColor");
	trails.colorOverLifetime = try m.gradient("colorOverLifetime");
	trails.widthOverTrail = try m.curve("widthOverTrail");
	trails.colorOverTrail = try m.gradient("colorOverTrail");
	trails.ribbonCount = try m.integer("ribbonCount");
	trails.splitSubEmitterRibbons = try m.flag("splitSubEmitterRibbons");
	trails.attachRibbonsToTransform = try m.flag("attachRibbonsToTransform");
	return Result.ok(null);
}

function customStream(m: Place, i: int32): Result<CustomDataStream, PrefabError> {
	return Result.ok({
		mode: (try m.oneOf(`mode${i}`, 3)) as CustomDataMode,
		vectorComponentCount: try m.integer(`vectorComponentCount${i}`),
		x: try m.curve(`vector${i}_0`),
		y: try m.curve(`vector${i}_1`),
		z: try m.curve(`vector${i}_2`),
		w: try m.curve(`vector${i}_3`),
		color: try m.gradient(`color${i}`),
	});
}

function readCustomData(m: Place, ref data: CustomDataModule): Result<void, PrefabError> {
	data.enabled = try m.flag("enabled");
	data.first = try customStream(m, 0);
	data.second = try customStream(m, 1);
	return Result.ok(null);
}

function readRenderer(m: Place, ref renderer: RendererModule): Result<void, PrefabError> {
	const enabled: boolean = try m.flag("m_Enabled");
	const mode: RenderMode = (try m.oneOf("m_RenderMode", 6)) as RenderMode;
	renderer.renderMode = enabled ? mode : RenderMode.None;
	renderer.alignment = (try m.oneOf("m_RenderAlignment", 5)) as RenderAlignment;
	renderer.sortMode = (try m.oneOf("m_SortMode", 7)) as ParticleSortMode;
	renderer.sortingFudge = try m.number("m_SortingFudge");
	renderer.sortingOrder = try m.integer("m_SortingOrder");
	renderer.minParticleSize = try m.number("m_MinParticleSize");
	renderer.maxParticleSize = try m.number("m_MaxParticleSize");
	renderer.lengthScale = try m.number("m_LengthScale");
	renderer.velocityScale = try m.number("m_VelocityScale");
	renderer.cameraVelocityScale = try m.number("m_CameraVelocityScale");
	renderer.normalDirection = try m.number("m_NormalDirection");
	renderer.pivot = try m.vector("m_Pivot");
	renderer.flip = try m.vector("m_Flip");
	renderer.allowRoll = try m.flag("m_AllowRoll");
	renderer.freeformStretching = try m.flag("m_FreeformStretching");
	renderer.rotateWithStretchDirection = try m.flag("m_RotateWithStretchDirection");
	return Result.ok(null);
}

const PARTICLE_RENDERER: int32 = 199;
const SERIALIZED_VERSION: int32 = 8;

// The system of the ParticleSystem component `ids[index]`, whose document is `document`.
function systemAsset(
	file: PrefabFile, document: int32, ids: Vec<string>, index: int32,
): Result<ParticleSystemAsset, PrefabError> {
	const ps: Place = file.placeOf(document, `ParticleSystem[${index}]`);
	const version: int32 = try ps.integer("serializedVersion");
	if (version != SERIALIZED_VERSION) {
		const kind = PrefabErrorKind.UnsupportedVersion;
		return Result.err(ps.errorAt("serializedVersion", kind, version.toString()));
	}
	const renderer: int32 | null = try file.componentOf(document, PARTICLE_RENDERER, ps.path);
	let a: ParticleSystemAsset = ParticleSystemAsset.defaults();
	try readMain(ps, file.hasRigidbody(), a.main);
	try readEmission(try ps.field("EmissionModule"), a.emission);
	try readShape(try ps.field("ShapeModule"), a.shape);
	try readVelocity(try ps.field("VelocityModule"), a.velocityOverLifetime);
	try readLimitVelocity(try ps.field("ClampVelocityModule"), a.limitVelocityOverLifetime);
	try readInheritVelocity(try ps.field("InheritVelocityModule"), a.inheritVelocity);
	try readLifetimeBySpeed(try ps.field("LifetimeByEmitterSpeedModule"), a.lifetimeByEmitterSpeed);
	try readForce(try ps.field("ForceModule"), a.forceOverLifetime);
	try readExternalForces(try ps.field("ExternalForcesModule"), a.externalForces);
	try readColor(try ps.field("ColorModule"), a.colorOverLifetime);
	try readColorBySpeed(try ps.field("ColorBySpeedModule"), a.colorBySpeed);
	try readSize(try ps.field("SizeModule"), a.sizeOverLifetime);
	try readSizeBySpeed(try ps.field("SizeBySpeedModule"), a.sizeBySpeed);
	try readRotation(try ps.field("RotationModule"), a.rotationOverLifetime);
	try readRotationBySpeed(try ps.field("RotationBySpeedModule"), a.rotationBySpeed);
	try readNoise(try ps.field("NoiseModule"), a.noise);
	try readTextureSheet(try ps.field("UVModule"), a.textureSheetAnimation);
	try readCollision(try ps.field("CollisionModule"), a.collision);
	try readTrigger(try ps.field("TriggerModule"), a.trigger);
	try readSubEmitters(try ps.field("SubModule"), ids, index, a.subEmitters);
	try readLights(try ps.field("LightsModule"), a.lights);
	try readTrails(try ps.field("TrailModule"), a.trails);
	try readCustomData(try ps.field("CustomDataModule"), a.customData);
	a.renderer.renderMode = RenderMode.None;
	if (renderer != null && file.documents[renderer].body != null) {
		const path: string = ps.path + ".ParticleSystemRenderer";
		try readRenderer(file.placeOf(renderer, path), a.renderer);
	}
	return Result.ok(a);
}

export function importUnityPrefab(text: string): Result<ParticleEffect, PrefabError> {
	const file: PrefabFile = try parsePrefab(text);
	const order: Vec<int32> = try systemsOf(file);
	let ids: Vec<string> = [];
	for (const document of order) { ids.push(file.documents[document].fileId); }
	let systems: Vec<ParticleSystemAsset> = [];
	for (let i = 0; i < (order.length as int32); i++) {
		systems.push(try systemAsset(file, order[i], ids, i));
	}
	return Result.ok({ systems });
}
