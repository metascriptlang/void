import {
	glyphIndex,
	glyphAdvance,
	glyphKern,
	faceMetrics,
	FaceMetrics,
	decorationMetrics,
	DecorationMetrics,
	isSpriteFace,
	glyphInkBox,
	faceHeights,
	hasColourTables,
	colourTileBox,
	ColourTileBox,
	ColourGlyph,
} from "./face";
import {
	CodepointFace,
	FontId,
	Presentation,
	codepointFace,
	codepointFaceFor,
	fontFace,
	fontKerns,
	fontResolutionEpoch,
	isFontFace,
} from "./font";
import { Bounds2D, Color } from "./types";
import { Align, TextStyle } from "./textStyle";
export { Align, TextStyle } from "./textStyle";
import { CellMetrics, InkBox, cellConstraint, constrainInk, uniformEquivalent } from "./nerdFont";
import { GraphemeCursor, startGraphemes, breaksBefore } from "./grapheme";
import { lineBreaks } from "./lineBreak";
import {
	SEPARATOR_RESET,
	TextDirection,
	WHITESPACE_RESET,
	joinsRightToLeft,
	possiblyRtl,
} from "./textDirection";

import { BidiClass, bidiClassOf } from "./bidi";
import {
	clusterEdges,
	joiningLetter,
	mirroredValue,
	resolveText,
	selectedSpans,
	visualPositions,
} from "./bidiLayout";

when (voidShaper) {
	import { glyphScale, glyphEmbolden } from "./face";
	import { FontFeature, fontFeatures } from "./font";
	import {
		SHAPE_BREAK,
		ShapeKey,
		ShapedRun,
		shapeCacheGet,
		shapeCachePut,
		shapeKeyHash,
	} from "./shapeCache";
	import {
		ShapeDirection,
		ShapedGlyph,
		shaperBreak,
		shaperCodepoint,
		shaperEnd,
		shaperFeature,
		shaperGlyph,
		shaperTryBegin,
	} from "./shaper";
}

const SPACE: int32 = 32;
const NEWLINE: int32 = 10;
const TAB: int32 = 9;
const DELETE: int32 = 127;
const TEXT_PRESENTATION: int32 = 0xFE0E;
const EMOJI_PRESENTATION: int32 = 0xFE0F;
const ZERO_WIDTH_JOINER: int32 = 0x200D;
const ZERO_WIDTH_NON_JOINER: int32 = 0x200C;

const ELLIPSIS: int32 = 0x2026;
export const OBJECT_REPLACEMENT: int32 = 0xFFFC;

export const NO_GLYPH: int32 = -1;
export const TAB_STOP_SPACES: int32 = 8;

export enum Truncate {
	None,
	Start,
	Middle,
	End,
}

export enum TextErrorKind {
	ArabicNeedsShaper,
}

export struct TextError {
	kind: TextErrorKind;
	index: int32;
}

export function describe(this e: TextError): string {
	return match (e.kind) {
		TextErrorKind.ArabicNeedsShaper =>
			`joining right-to-left text at UTF-16 index ${e.index} needs -d:voidShaper`,
	};
}

export struct LineOptions {
	truncate: Truncate;
	hangingIndent: float32;
	forceWidth: float32;
	wordBreak: boolean;
	maxLines: int32;
}

export const PLAIN_LINES: LineOptions = {
	truncate: Truncate.None,
	hangingIndent: 0.0,
	forceWidth: 0.0,
	wordBreak: false,
	maxLines: 0,
};

export struct LaidGlyph {
	face: int32;
	glyph: int32;
	size: float32;
	codepoint: int32;
	x: float32;
	advance: float32;
	line: int32;
	charIndex: int32;
	index: int32;
	byteStart: int32;
	byteEnd: int32;
	run: int32;
	clusterStart: boolean;
	shapeStart: boolean;
	offsetX: float32;
	offsetY: float32;
}

export const NO_RUN: int32 = -1;

export enum UnderlineStyle { Solid, Double, Dotted, Dashed, Wavy }

// Room a line keeps for something the caller draws, sitting `ascent` above the baseline and
// `descent` below it. Its run covers one U+FFFC, the character Unicode gives such an object.
export struct TextBox {
	width: float32;
	ascent: float32;
	descent: float32;
}

export const NO_TEXT_BOX: TextBox = { width: 0.0, ascent: 0.0, descent: 0.0 };

export struct TextRun {
	len: int32;
	font: FontId;
	size: float32;   // 0: the label's
	box: TextBox;
	color: Color;
	background: Color;
	underline: Color;
	underlineStyle: UnderlineStyle;
	strikethrough: Color;
	overline: Color;
}

export struct LineBox {
	firstGlyph: int32;
	glyphCount: int32;
	x: float32;
	top: float32;
	baseline: float32;
	height: float32;
	width: float32;
	charStart: int32;
	charEnd: int32;
	indexStart: int32;
	indexEnd: int32;
	byteStart: int32;
	byteEnd: int32;
}

export struct BidiRuns {
	levels: Vec<int32>;
	resets: Vec<int32>;
	paragraphs: Vec<int32>;
}

export struct LayoutBidi {
	levels: Vec<int32>;
	resets: Vec<int32>;
	logicalX: Vec<float32>;
	lineLevels: Vec<int32>;
}

export struct TextLayout {
	glyphs: Vec<LaidGlyph>;
	bidi: LayoutBidi;
	lines: Vec<LineBox>;
	ascent: float32;
	descent: float32;
	lineHeight: float32;
	width: float32;
	height: float32;
	decoration: DecorationMetrics;
}

export interface ShapedText {
	glyphs: Vec<LaidGlyph>;
	boxes: Vec<TextBox>;
	values: Vec<int32>;
	breaks: Vec<boolean>;
	ellipsis: Vec<LaidGlyph>;
	units: int32;
	bytes: int32;
	style: TextStyle;
	tabStop: float32;
	bidi: BidiRuns;
}

struct Codepoint {
	value: int32;
	shown: int32;
	joining: boolean;
	index: int32;
	byteStart: int32;
	byteEnd: int32;
	font: FontId;
	size: float32;
	run: int32;
	box: boolean;
	face: int32;
	scale: float32;
	clusterStart: boolean;
	shapingBreak: boolean;
}

enum GraphemeCoverage {
	NoFaceCoversAll,
}

function decodeUtf8(text: string, style: TextStyle): Vec<Codepoint> {
	let out: Vec<Codepoint> = new Array(0);
	let index: int32 = 0;
	const bytes: Readonly<Span<char>> = text;
	const total: int32 = bytes.length as int32;
	let i: int32 = 0;
	while (i < total) {
		const lead: int32 = (bytes[i] as uint8) as int32;
		let length: int32 = 1;
		let value: int32 = lead;
		if (lead >= 0xF0) {
			length = 4;
			value = lead & 0x07;
		} else if (lead >= 0xE0) {
			length = 3;
			value = lead & 0x0F;
		} else if (lead >= 0xC0) {
			length = 2;
			value = lead & 0x1F;
		}
		if (i + length > total) { length = total - i; }
		for (let k = 1; k < length; k++) {
			value = (value << 6) | (((bytes[i + k] as uint8) as int32) & 0x3F);
		}
		out.push({
			value: value, shown: value, joining: false, index: index, byteStart: i,
			byteEnd: i + length, font: style.font, size: style.size,
			run: NO_RUN, box: false, face: -1, scale: 1.0, clusterStart: false, shapingBreak: false,
		});
		index = index + (value >= 0x10000 ? 2 : 1);
		i = i + length;
	}
	return out;
}

struct Step {
	face: int32;
	glyph: int32;
	size: float32;
	x: float32;
	advance: float32;
	next: float32;
}

function isControl(codepoint: int32): boolean {
	return codepoint < SPACE || codepoint == DELETE;
}

function tabStop(this style: TextStyle): float32 {
	const primary: int32 = fontFace(style.font);
	const space: float32 = glyphAdvance(primary, glyphIndex(primary, SPACE), style.size);
	return (TAB_STOP_SPACES as float32) * space;
}

function faceOf(font: FontId, codepoint: int32, mode: Presentation): CodepointFace {
	if (isControl(codepoint)) { return { face: fontFace(font), scale: 1.0 }; }
	return codepointFaceFor(font, codepoint, mode);
}

function clusterPresentation(
	cps: Readonly<Span<Codepoint>>, first: int32, end: int32,
): Presentation {
	let mode: Presentation = Presentation.Default;
	for (let k = first + 1; k < end; k++) {
		if (cps[k].value == TEXT_PRESENTATION) { mode = Presentation.Text; }
		if (cps[k].value == EMOJI_PRESENTATION) { mode = Presentation.Emoji; }
	}
	return mode;
}

function isJoiner(codepoint: int32): boolean {
	return codepoint == ZERO_WIDTH_JOINER || codepoint == ZERO_WIDTH_NON_JOINER ||
		codepoint == TEXT_PRESENTATION || codepoint == EMOJI_PRESENTATION;
}

function coversGrapheme(
	face: int32, cps: Readonly<Span<Codepoint>>, first: int32, end: int32,
): boolean {
	for (let k = first; k < end; k++) {
		if (!isJoiner(cps[k].value) && glyphIndex(face, cps[k].value) == 0) { return false; }
	}
	return true;
}

function memberPresentation(first: int32, k: int32, base: Presentation): Presentation {
	return k == first ? base : Presentation.Any;
}

function graphemeFace(
	font: FontId,
	cps: Readonly<Span<Codepoint>>,
	first: int32,
	end: int32,
): Result<CodepointFace, GraphemeCoverage> {
	const base: Presentation = clusterPresentation(cps, first, end);
	for (let k = first; k < end; k++) {
		if (isJoiner(cps[k].value)) { continue; }
		const candidate: CodepointFace = faceOf(
			font, cps[k].value, memberPresentation(first, k, base),
		);
		if (coversGrapheme(candidate.face, cps, first, end)) { return Result.ok(candidate); }
	}
	return Result.err(GraphemeCoverage.NoFaceCoversAll);
}

function memberFace(
	cps: Readonly<Span<Codepoint>>, first: int32, k: int32, base: Presentation,
): CodepointFace {
	if (isJoiner(cps[k].value)) {
		if (k > first) { return { face: cps[k - 1].face, scale: cps[k - 1].scale }; }
		return { face: fontFace(cps[k].font), scale: 1.0 };
	}
	return faceOf(cps[k].font, cps[k].value, memberPresentation(first, k, base));
}

function assignGrapheme(cps: Span<Codepoint>, first: int32, end: int32): void {
	const font: FontId = cps[first].font;
	if (cps[first].box) {
		for (let k = first; k < end; k++) { cps[k].face = fontFace(font); }
		return;
	}
	if (end - first > 1) {
		const whole = graphemeFace(font, cps, first, end);
		if (whole.ok) {
			for (let k = first; k < end; k++) {
				cps[k].face = whole.value.face;
				cps[k].scale = whole.value.scale;
			}
			return;
		}
	}
	const base: Presentation = clusterPresentation(cps, first, end);
	for (let k = first; k < end; k++) {
		const source: CodepointFace = memberFace(cps, first, k, base);
		cps[k].face = source.face;
		cps[k].scale = source.scale;
	}
}

function assignFaces(cps: Span<Codepoint>): void {
	let cursor: GraphemeCursor = startGraphemes();
	let first: int32 = 0;
	const count: int32 = cps.length as int32;
	for (let i = 0; i < count; i++) {
		const boundary: boolean = breaksBefore(cursor, cps[i].value);
		cps[i].clusterStart = boundary;
		if (boundary && i > first) {
			assignGrapheme(cps, first, i);
			first = i;
		}
	}
	if (count > first) { assignGrapheme(cps, first, count); }
}

function step(
	this cell: Cell,
	codepoint: Codepoint,
	pen: float32,
	style: TextStyle,
	spaced: boolean,
): Step {
	const spacing: float32 = spaced ? style.letterSpacing : 0.0;
	return {
		face: codepoint.face, glyph: cell.glyph, size: codepoint.size * codepoint.scale, x: pen,
		advance: cell.advance, next: pen + cell.advance + spacing,
	};
}

function step(
	this codepoint: Codepoint,
	pen: float32,
	previous: int32,
	previousFace: int32,
	previousRun: int32,
	style: TextStyle,
	stop: float32,
	spaced: boolean,
): Step {
	if (isControl(codepoint.value)) {
		let next: float32 = pen;
		if (codepoint.value == TAB && stop > 0.0) {
			next = ((Math.floor(pen / stop) as float32) + 1.0) * stop;
		}
		return {
			face: codepoint.face, glyph: NO_GLYPH, size: codepoint.size, x: pen, advance: next - pen,
			next: next,
		};
	}
	if (isJoiner(codepoint.value)) {
		const gap: float32 = spaced ? style.letterSpacing : 0.0;
		return {
			face: codepoint.face, glyph: NO_GLYPH, size: codepoint.size, x: pen, advance: 0.0,
			next: pen + gap,
		};
	}
	const face: int32 = codepoint.face;
	const size: float32 = codepoint.size * codepoint.scale;
	let glyph: int32 = glyphIndex(face, codepoint.shown);
	if (glyph == 0 && codepoint.shown != codepoint.value) {
		glyph = glyphIndex(face, codepoint.value);
	}
	let x: float32 = pen;
	const sameRun: boolean = previousFace == face && previousRun == codepoint.run &&
		!codepoint.shapingBreak;
	if (previous >= 0 && sameRun && fontKerns(codepoint.font)) {
		x = pen + glyphKern(face, previous, glyph, size);
	}
	const advance: float32 = glyphAdvance(face, glyph, size);
	const spacing: float32 = spaced ? style.letterSpacing : 0.0;
	return {
		face: face, glyph: glyph, size: size, x: x, advance: advance, next: x + advance + spacing,
	};
}

struct LineBreak {
	end: int32;
	next: int32;
}

function breakAt(glyphs: Readonly<Span<LaidGlyph>>, next: int32): LineBreak {
	const end: int32 = glyphs[next - 1].codepoint == SPACE ? next - 1 : next;
	return { end: end, next: next };
}

function breakAfter(
	shaped: ShapedText, from: int32, to: int32, room: float32, options: LineOptions,
	cellWidths: Readonly<Span<uint8>>,
): LineBreak {
	const whole: LineBreak = { end: to, next: to };
	if (from >= to) { return whole; }
	let delta: float32 = -shaped.glyphs[from].x;
	let candidate: int32 = -1;
	let cluster: int32 = from;
	let inked: boolean = false;
	let cells: int32 = 0;
	for (let k = from; k < to; k++) {
		const g: LaidGlyph = shaped.glyphs[k];
		const value: int32 = g.codepoint;
		if (k > from && inked && shaped.breaks[k]) { candidate = k; }
		if (g.boundary()) { cluster = k; }
		const x: float32 = g.x + delta;
		const advance: float32 = g.rowAdvance(x, shaped.tabStop);
		delta = delta + advance - g.advance;
		cells = cells + cellsOf(shaped.glyphs, k, from, cellWidths);
		const right: float32 = options.forceWidth > 0.0
			? (cells as float32) * options.forceWidth
			: x + advance;
		if (value != SPACE && right > room) {
			if (candidate > from) { return breakAt(shaped.glyphs, candidate); }
			if (options.wordBreak && cluster > from) { return breakAt(shaped.glyphs, cluster); }
		}
		if (value != SPACE) { inked = true; }
	}
	return whole;
}

function fitsUnbroken(
	shaped: ShapedText, room: float32, cell: float32, cellWidths: Readonly<Span<uint8>>,
): boolean {
	const count: int32 = shaped.glyphs.length as int32;
	let delta: float32 = count > 0 ? -shaped.glyphs[0].x : 0.0;
	let cells: int32 = 0;
	let paragraph: int32 = 0;
	for (let k = 0; k < count; k++) {
		const g: LaidGlyph = shaped.glyphs[k];
		if (g.codepoint == NEWLINE) {
			if (k + 1 < count) { delta = -shaped.glyphs[k + 1].x; }
			cells = 0;
			paragraph = k + 1;
			continue;
		}
		const x: float32 = g.x + delta;
		const advance: float32 = g.rowAdvance(x, shaped.tabStop);
		delta = delta + advance - g.advance;
		cells = cells + cellsOf(shaped.glyphs, k, paragraph, cellWidths);
		const right: float32 = cell > 0.0 ? (cells as float32) * cell : x + advance;
		if (g.codepoint != SPACE && right > room) { return false; }
	}
	return true;
}

function tallestFaces(
	glyphs: Readonly<Span<LaidGlyph>>, boxes: Readonly<Span<TextBox>>, primary: int32,
	style: TextStyle,
): FaceMetrics {
	const own: FaceMetrics = faceMetrics(primary, style.size);
	let ascent: float32 = own.ascent;
	let descent: float32 = own.descent;
	let lineGap: float32 = own.lineGap;
	let measuredFace: int32 = primary;
	let measuredSize: float32 = style.size;
	for (let i = 0; i < (glyphs.length as int32); i++) {
		const face: int32 = glyphs[i].face;
		const size: float32 = glyphs[i].size;
		if (glyphs[i].codepoint == OBJECT_REPLACEMENT && (boxes.length as int32) > 0) {
			ascent = Math.max(ascent, boxes[glyphs[i].run].ascent);
			descent = Math.max(descent, boxes[glyphs[i].run].descent);
		}
		if (glyphs[i].glyph == NO_GLYPH || (face == measuredFace && size == measuredSize)) {
			continue;
		}
		const m: FaceMetrics = faceMetrics(face, size);
		if (m.ascent > ascent) { ascent = m.ascent; }
		if (m.descent > descent) { descent = m.descent; }
		if (face == primary && m.lineGap > lineGap) { lineGap = m.lineGap; }
		measuredFace = face;
		measuredSize = size;
	}
	return { ascent: ascent, descent: descent, lineGap: lineGap };
}

function rowHeight(style: TextStyle, face: FaceMetrics): float32 {
	return style.lineHeight > 0.0 ? style.lineHeight : face.ascent + face.descent + face.lineGap;
}

function alignShare(align: Align): float32 {
	return match (align) {
		Align.Left => 0.0,
		Align.Center | Align.MultilineCenter => 0.5,
		Align.Right | Align.MultilineRight => 1.0,
	};
}

function alignLines(
	glyphs: Span<LaidGlyph>,
	lines: Span<LineBox>,
	style: TextStyle,
	widest: float32,
): void {
	const multiline: boolean = style.align == Align.MultilineCenter ||
		style.align == Align.MultilineRight;
	const span: float32 = multiline ? widest : (style.maxWidth > 0.0 ? style.maxWidth : 0.0);
	const share: float32 = alignShare(style.align);
	if (share == 0.0) { return; }
	for (let i = 0; i < (lines.length as int32); i++) {
		const indent: float32 = lines[i].x;
		const x: float32 = (span - indent - lines[i].width) * share;
		lines[i].x = indent + x;
		const first: int32 = lines[i].firstGlyph;
		for (let k = first; k < first + lines[i].glyphCount; k++) {
			glyphs[k].x = glyphs[k].x + x;
		}
	}
}

function unitEnd(this cp: Codepoint): int32 {
	return cp.index + (cp.value >= 0x10000 ? 2 : 1);
}

function assignRuns(cps: Span<Codepoint>, runs: Readonly<Span<TextRun>>, units: int32): void {
	let total: int32 = 0;
	for (const run of runs) { total = total + run.len; }
	if (total != units) {
		console.log(`void2d: text runs cover ${total} UTF-16 units of a text of ${units}`);
		unreachable;
	}
	let run: int32 = 0;
	let runEnd: int32 = runs.length > 0 ? runs[0].len : 0;
	for (let i = 0; i < (cps.length as int32); i++) {
		while (cps[i].index >= runEnd) {
			run = run + 1;
			runEnd = runEnd + runs[run].len;
		}
		if (runEnd < cps[i].unitEnd()) {
			console.log(
				`void2d: text run ${run + 1} starts inside the surrogate pair at ${cps[i].index}`,
			);
			unreachable;
		}
		cps[i].run = run;
		cps[i].font = runs[run].font;
		if (runs[run].size > 0.0) { cps[i].size = runs[run].size; }
		cps[i].box = cps[i].value == OBJECT_REPLACEMENT && runs[run].len == 1;
		if (!cps[i].box && runs[run].box != NO_TEXT_BOX) {
			console.log(
				`void2d: text run ${run} holds a box and covers ${runs[run].len} UTF-16 units from ` +
				`${cps[i].index}, not one U+FFFC`,
			);
			unreachable;
		}
	}
}

function boxesOf(runs: Readonly<Span<TextRun>>): Vec<TextBox> {
	let out: Vec<TextBox> = new Array(0);
	let any: boolean = false;
	for (const run of runs) { any = any || run.box != NO_TEXT_BOX; }
	if (!any) { return out; }
	for (const run of runs) { out.push(run.box); }
	return out;
}

function refuseBreaksOutside(breaks: Readonly<Span<int32>>, units: int32): void {
	for (const at of breaks) {
		if (at < 0 || at >= units) {
			console.log(`void2d: shaping break ${at} falls outside the text's ${units} UTF-16 units`);
			unreachable;
		}
	}
}

function markShapingBreaks(cps: Span<Codepoint>, breaks: Readonly<Span<int32>>): void {
	const count: int32 = cps.length as int32;
	refuseBreaksOutside(breaks, count > 0 ? cps[count - 1].unitEnd() : 0);
	for (const at of breaks) {
		let lo: int32 = 0;
		let hi: int32 = count;
		while (lo < hi) {
			const mid: int32 = (lo + hi) >> 1;
			if (cps[mid].index < at) { lo = mid + 1; } else { hi = mid; }
		}
		if (lo < count && cps[lo].index == at) {
			cps[lo].shapingBreak = true;
		} else if (lo > 0 && cps[lo - 1].unitEnd() > at) {
			console.log(
				`void2d: shaping break ${at} falls inside the surrogate pair at ${cps[lo - 1].index}`,
			);
			unreachable;
		}
	}
}

function hasTab(cps: Readonly<Span<Codepoint>>): boolean {
	for (let i = 0; i < (cps.length as int32); i++) {
		if (cps[i].value == TAB) { return true; }
	}
	return false;
}

function refusedText(
	cps: Readonly<Span<Codepoint>>, direction: TextDirection,
): Result<void, TextError> {
	if (textShapingOn()) { return Result.ok(null); }
	for (const cp of cps) {
		if (joinsRightToLeft(cp.value) ||
			(possiblyRtl(cp.value) && bidiClassOf(cp.value) == BidiClass.AL)) {
			return Result.err({ kind: TextErrorKind.ArabicNeedsShaper, index: cp.index });
		}
	}
	return Result.ok(null);
}

function mayBeRightToLeft(cps: Readonly<Span<Codepoint>>, direction: TextDirection): boolean {
	if (direction == TextDirection.Rtl) { return true; }
	for (const cp of cps) {
		if (possiblyRtl(cp.value)) { return true; }
	}
	return false;
}

function resolveBidi(
	cps: Span<Codepoint>, direction: TextDirection, ref bidi: BidiRuns,
): void {
	if (!mayBeRightToLeft(cps, direction)) { return; }
	let values: Vec<int32> = new Array(0);
	for (const cp of cps) { values.push(cp.value); }
	resolveText(values, direction, bidi.levels, bidi.resets, bidi.paragraphs);
	for (let i = 0; i < (cps.length as int32); i++) {
		if ((bidi.levels[i] & 1) == 1) { cps[i].shown = mirroredValue(cps[i].value); }
		cps[i].joining = joiningLetter(cps[i].value);
	}
}

struct Cell {
	shaped: boolean;
	glyph: int32;
	advance: float32;
	offsetX: float32;
	offsetY: float32;
	shapeStart: boolean;
	extraFrom: int32;
	extraTo: int32;
}

struct Extra {
	glyph: int32;
	advance: float32;
	offsetX: float32;
	offsetY: float32;
}

const UNSHAPED: Cell = {
	shaped: false, glyph: NO_GLYPH, advance: 0.0, offsetX: 0.0, offsetY: 0.0, shapeStart: true,
	extraFrom: 0, extraTo: 0,
};

let textShaping: boolean = true;

export function setTextShaping(on: boolean): void {
	when (voidShaper) {
		textShaping = on;
	} else {
		if (on) {
			console.log("void2d: text shaping was asked for without -d:voidShaper");
			unreachable;
		}
	}
}

export function textShapingOn(): boolean {
	when (voidShaper) {
		return textShaping;
	} else {
		return false;
	}
}

when (voidShaper) {
	const OPTIONAL_LIGATURES: string[] = ["liga", "clig", "dlig", "hlig", "calt"];

	function sameGroup(this a: Codepoint, b: Codepoint): boolean {
		return !isControl(b.value) && !b.box && a.face == b.face && a.scale == b.scale &&
			a.size == b.size &&
			(a.font as int32) == (b.font as int32);
	}

	function levelAt(bidi: BidiRuns, k: int32): int32 {
		return (bidi.levels.length as int32) == 0 ? -1 : bidi.levels[k];
	}

	function directionOf(level: int32): ShapeDirection {
		if (level < 0) { return ShapeDirection.Unknown; }
		return (level & 1) == 1 ? ShapeDirection.Rtl : ShapeDirection.Ltr;
	}

	function segmentStarts(cps: Readonly<Span<Codepoint>>, k: int32): boolean {
		return cps[k].run != cps[k - 1].run || cps[k].shapingBreak;
	}

	function joins(cps: Readonly<Span<Codepoint>>, from: int32, to: int32): boolean {
		for (let k = from; k < to; k++) {
			if (cps[k].joining) { return true; }
		}
		return false;
	}

	function directionName(direction: ShapeDirection): string {
		return match (direction) {
			ShapeDirection.Ltr => "left to right",
			ShapeDirection.Rtl => "right to left",
			ShapeDirection.Unknown => "in no direction",
		};
	}

	function shapeFresh(
		cps: Readonly<Span<Codepoint>>,
		from: int32,
		key: ShapeKey,
		segmentOf: Readonly<Span<int32>>,
		segments: int32,
		bidi: BidiRuns,
	): Vec<ShapedGlyph> | null {
		const direction: ShapeDirection = key.direction;
		if (!shaperTryBegin(key.face, direction)) { return null; }
		for (const feature of key.features) { shaperFeature(feature.tag, feature.value); }
		for (const value of key.input) {
			if (value == SHAPE_BREAK) {
				shaperBreak();
			} else {
				shaperCodepoint(value);
			}
		}
		const total: int32 = shaperEnd();
		let order: Vec<int32> = new Array(0);
		if (direction == ShapeDirection.Rtl) {
			for (let segment = 0; segment < segments; segment++) {
				for (let j = total - 1; j >= 0; j--) {
					if (segmentOf[shaperGlyph(j).index] == segment) { order.push(j); }
				}
			}
		} else {
			for (let j = 0; j < total; j++) { order.push(j); }
		}
		let glyphs: Vec<ShapedGlyph> = new Array(0);
		for (const j of order) {
			const g: ShapedGlyph = shaperGlyph(j);
			const expected: ShapeDirection = direction == ShapeDirection.Unknown
				? ShapeDirection.Ltr
				: direction;
			if (g.direction != expected) {
				const at: int32 = cps[from + g.index].index;
				console.log(
					`void2d: the shaper ran the text at UTF-16 index ${at} ` +
					`${directionName(g.direction)} where BiDi resolved ` +
					`level ${levelAt(bidi, from)}`,
				);
				unreachable;
			}
			glyphs.push(g);
		}
		return glyphs;
	}

	function shapeGroup(
		cps: Readonly<Span<Codepoint>>,
		from: int32,
		to: int32,
		style: TextStyle,
		bidi: BidiRuns,
		ref cells: Vec<Cell>,
		ref extras: Vec<Extra>,
	): void {
		const first: Codepoint = cps[from];
		let features: Vec<FontFeature> = [...fontFeatures(first.font)];
		if (style.letterSpacing != 0.0 && !joins(cps, from, to)) {
			for (const tag of OPTIONAL_LIGATURES) { features.push({ tag: tag, value: 0 }); }
		}
		let breaks: int32 = 0;
		for (let k = from + 1; k < to; k++) {
			if (segmentStarts(cps, k)) { breaks = breaks + 1; }
		}
		let input: Vec<int32> = new Array<int32>(to - from + breaks);
		let segmentOf: Vec<int32> = new Array<int32>(to - from);
		let segments: int32 = 1;
		let at: int32 = 0;
		for (let k = from; k < to; k++) {
			if (k > from && segmentStarts(cps, k)) {
				input[at] = SHAPE_BREAK;
				at = at + 1;
				segments = segments + 1;
			}
			segmentOf[k - from] = segments - 1;
			input[at] = cps[k].value;
			at = at + 1;
		}
		const key: ShapeKey = {
			face: first.face,
			direction: directionOf(levelAt(bidi, from)),
			features: features,
			input: input,
		};
		const hash: int64 = shapeKeyHash(key);
		let run: ShapedRun | null = shapeCacheGet(key, hash);
		if (run == null) {
			const fresh: Vec<ShapedGlyph> | null = shapeFresh(cps, from, key, segmentOf, segments, bidi);
			if (fresh == null) { return; }
			const made: ShapedRun = new ShapedRun();
			made.glyphs = fresh;
			shapeCachePut(key, hash, made);
			run = made;
		}
		const glyphs: ShapedRun = run;
		const total: int32 = glyphs.glyphs.length as int32;
		for (let k = from; k < to; k++) {
			cells[k] = { ...UNSHAPED, shaped: true, shapeStart: false };
		}
		let tail: Vec<int32> = new Array<int32>(total + 1);
		for (let j = 0; j <= total; j++) { tail[j] = 0x7fffffff; }
		for (let j = total - 1; j >= 0; j--) {
			tail[j] = Math.min(glyphs.glyphs[j].index, tail[j + 1]);
		}
		const size: float32 = first.size * first.scale;
		const perUnit: float32 = glyphScale(first.face, size);
		const bold: float32 = glyphEmbolden(first.face, size);
		let clusterFirst: int32 = 0;
		let highest: int32 = -1;
		for (let j = 0; j < total; j++) {
			highest = Math.max(highest, glyphs.glyphs[j].index);
			if (j + 1 < total && highest >= tail[j + 1]) { continue; }
			const lo: int32 = clusterFirst == 0 ? 0 : tail[clusterFirst];
			const hi: int32 = j + 1 == total ? to - from : tail[j + 1];
			fillCluster(
				cps, from, from + lo, from + hi, glyphs.glyphs[clusterFirst..(j + 1)], perUnit, bold,
				cells, extras,
			);
			clusterFirst = j + 1;
		}
	}

	function inkless(
		cps: Readonly<Span<Codepoint>>, origin: int32, g: ShapedGlyph,
	): boolean {
		return g.advanceX == 0 && isJoiner(cps[origin + g.index].value);
	}

	function fillCluster(
		cps: Readonly<Span<Codepoint>>,
		origin: int32,
		first: int32,
		end: int32,
		glyphs: Readonly<Span<ShapedGlyph>>,
		perUnit: float32,
		bold: float32,
		ref cells: Vec<Cell>,
		ref extras: Vec<Extra>,
	): void {
		const slots: int32 = end - first;
		const count: int32 = glyphs.length as int32;
		cells[first].shapeStart = true;
		let graphemes: int32 = 0;
		for (let k = first; k < end; k++) {
			if (cps[k].clusterStart) { graphemes = graphemes + 1; }
		}
		if (count == 1 && graphemes > 1) {
			const whole: float32 = advanceOf(glyphs[0], perUnit, bold);
			const share: float32 = whole / (graphemes as float32);
			cells[first] = { ...cells[first], glyph: glyphs[0].glyph };
			cells[first].offsetX = (glyphs[0].offsetX as float32) * perUnit;
			cells[first].offsetY = -(glyphs[0].offsetY as float32) * perUnit;
			for (let k = first; k < end; k++) {
				if (cps[k].clusterStart) { cells[k].advance = share; }
			}
			return;
		}
		for (let j = 0; j < count; j++) {
			const g: ShapedGlyph = glyphs[j];
			const advance: float32 = advanceOf(g, perUnit, bold);
			const offsetX: float32 = (g.offsetX as float32) * perUnit;
			const offsetY: float32 = -(g.offsetY as float32) * perUnit;
			const glyph: int32 = inkless(cps, origin, g) ? NO_GLYPH : g.glyph;
			if (j < slots) {
				cells[first + j] = {
					...cells[first + j], glyph: glyph, advance: advance, offsetX: offsetX,
					offsetY: offsetY,
				};
				continue;
			}
			if (cells[end - 1].extraTo == cells[end - 1].extraFrom) {
				cells[end - 1].extraFrom = extras.length as int32;
				cells[end - 1].extraTo = extras.length as int32;
			}
			extras.push({ glyph: glyph, advance: advance, offsetX: offsetX, offsetY: offsetY });
			cells[end - 1].extraTo = cells[end - 1].extraTo + 1;
		}
	}

	function advanceOf(g: ShapedGlyph, perUnit: float32, bold: float32): float32 {
		const plain: float32 = (g.advanceX as float32) * perUnit;
		return g.advanceX != 0 ? plain + bold : plain;
	}

	function shapeGroups(
		cps: Readonly<Span<Codepoint>>,
		style: TextStyle,
		bidi: BidiRuns,
		ref cells: Vec<Cell>,
		ref extras: Vec<Extra>,
	): void {
		if (!textShaping) { return; }
		const count: int32 = cps.length as int32;
		cells = new Array<Cell>(count);
		for (let i = 0; i < count; i++) { cells[i] = UNSHAPED; }
		let from: int32 = 0;
		while (from < count) {
			if (isControl(cps[from].value) || cps[from].box) {
				from = from + 1;
				continue;
			}
			let to: int32 = from + 1;
			while (to < count && cps[from].sameGroup(cps[to]) &&
				levelAt(bidi, from) == levelAt(bidi, to)) {
				to = to + 1;
			}
			shapeGroup(cps, from, to, style, bidi, cells, extras);
			from = to;
		}
	}
} else {
	function shapeGroups(
		cps: Readonly<Span<Codepoint>>,
		style: TextStyle,
		bidi: BidiRuns,
		ref cells: Vec<Cell>,
		ref extras: Vec<Extra>,
	): void {}
}

let shapeCalls: int32 = 0;

export function shapeTextCalls(): int32 {
	return shapeCalls;
}

// Shapes once: one slot per codepoint, x measured from the start of its paragraph. A width,
// alignment or truncation change wraps these again without a glyph lookup (GPUI.md:49).
export function shapeText(
	text: string,
	style: TextStyle,
	runs: Readonly<Span<TextRun>>,
	shapingBreaks: Readonly<Span<int32>>,
	direction: TextDirection = TextDirection.Auto,
): Result<ShapedText, TextError> {
	shapeCalls = shapeCalls + 1;
	let cps: Vec<Codepoint> = decodeUtf8(text, style);
	const accepted = try refusedText(cps, direction);
	const count: int32 = cps.length as int32;
	const units: int32 = count > 0 ? cps[count - 1].unitEnd() : 0;
	if (runs.length > 0) { assignRuns(cps, runs, units); }
	markShapingBreaks(cps, shapingBreaks);
	assignFaces(cps);
	let bidi: BidiRuns = { levels: new Array(0), resets: new Array(0), paragraphs: new Array(0) };
	resolveBidi(cps, direction, bidi);
	const stop: float32 = hasTab(cps) ? style.tabStop() : 0.0;
	let cells: Vec<Cell> = new Array(0);
	let extras: Vec<Extra> = new Array(0);
	shapeGroups(cps, style, bidi, cells, extras);
	let glyphs: Vec<LaidGlyph> = new Array(0);
	let values: Vec<int32> = new Array(0);
	let pen: float32 = 0.0;
	let previous: int32 = NO_GLYPH;
	let previousFace: int32 = -1;
	let previousRun: int32 = NO_RUN;
	let paragraph: int32 = 0;
	for (let i = 0; i < count; i++) {
		const cp: Codepoint = cps[i];
		values.push(cp.value);
		let s: Step = {
			face: cp.face, glyph: NO_GLYPH, size: cp.size, x: pen, advance: 0.0, next: pen,
		};
		let cell: Cell = UNSHAPED;
		const spaced: boolean = (i + 1 >= count || cps[i + 1].clusterStart) && !cp.joining;
		if (cp.box) {
			s.advance = runs[cp.run].box.width;
			s.next = pen + s.advance + (spaced ? style.letterSpacing : 0.0);
		} else if (cp.value != NEWLINE) {
			if (cells.length > 0 && cells[i].shaped) {
				cell = cells[i];
				const own: boolean = spaced && cell.extraTo == cell.extraFrom;
				s = cell.step(cp, pen, style, own);
			} else {
				s = cp.step(pen, previous, previousFace, previousRun, style, stop, spaced);
			}
		}
		glyphs.push({
			face: s.face,
			glyph: s.glyph,
			size: s.size,
			codepoint: cp.value,
			x: s.x,
			advance: s.advance,
			line: paragraph,
			charIndex: i,
			index: cp.index,
			byteStart: cp.byteStart,
			byteEnd: cp.byteEnd,
			run: cp.run,
			clusterStart: cp.clusterStart,
			shapeStart: cell.shapeStart,
			offsetX: cell.offsetX,
			offsetY: cell.offsetY,
		});
		if (cp.value == NEWLINE) {
			pen = 0.0;
			previous = NO_GLYPH;
			previousFace = -1;
			previousRun = NO_RUN;
			paragraph = paragraph + 1;
			continue;
		}
		pen = s.next;
		previous = s.glyph;
		previousFace = s.face;
		previousRun = cp.run;
		for (let e = cell.extraFrom; e < cell.extraTo; e++) {
			const extra: Extra = extras[e];
			const spacing: float32 = spaced && e + 1 == cell.extraTo ? style.letterSpacing : 0.0;
			values.push(cp.value);
			glyphs.push({
				face: cp.face,
				glyph: extra.glyph,
				size: s.size,
				codepoint: cp.value,
				x: pen,
				advance: extra.advance,
				line: paragraph,
				charIndex: i,
				index: cp.index,
				byteStart: cp.byteStart,
				byteEnd: cp.byteEnd,
				run: cp.run,
				clusterStart: false,
				shapeStart: false,
				offsetX: extra.offsetX,
				offsetY: extra.offsetY,
			});
			pen = pen + extra.advance + spacing;
		}
	}
	return Result.ok({
		glyphs: glyphs,
		boxes: boxesOf(runs),
		values: values,
		breaks: new Array(0),
		ellipsis: new Array(0),
		units: units,
		bytes: count > 0 ? cps[count - 1].byteEnd : 0,
		style: style,
		tabStop: stop,
		bidi: bidi,
	});
}

// What of a run its shape depends on; its length is kept beside it.
export struct RunShape {
	font: FontId;
	size: float32;
	box: TextBox;
}

function runShape(this run: TextRun): RunShape {
	return { font: run.font, size: run.size, box: run.box };
}

export interface ShapedLine {
	text: string;
	runLens: Vec<int32>;
	runShapes: Vec<RunShape>;
	breaks: Vec<int32>;
	shaped: ShapedText;
	cached: CachedShape;
	wrap: LineWrap;
}

export interface LineShapes {
	style: TextStyle;
	shaping: boolean;
	direction: TextDirection;
	fontEpoch: int32;
	lines: Vec<ShapedLine>;
	runMap: Vec<int32>;
	runMapStarts: Vec<int32>;
	glyphStarts: Vec<int32>;
	rowStarts: Vec<int32>;
	written: Vec<WrittenLine>;
	writtenRuns: Vec<int32>;
	writtenShifted: boolean;
}

// Where wrapLines last wrote a line of the layout it fills. A line whose wrap, offsets and run
// indices are the same is already there; `stamp` names that writing, so placeLabel keeps the
// glyphs it placed from it. No two writings share a stamp.
export struct WrittenLine {
	wrap: LineWrap;
	stamp: float64;
	glyphs: int32;
	rows: int32;
	chars: int32;
	units: int32;
	bytes: int32;
	shaped: int32;
	top: float32;
	runs: int32;
}

let lineWritings: float64 = 0.0;

export function emptyLineShapes(style: TextStyle): LineShapes {
	return {
		style: style, shaping: false, direction: TextDirection.Auto, fontEpoch: fontResolutionEpoch(),
		lines: new Array(0), runMap: new Array(0), runMapStarts: new Array(0), glyphStarts: new Array(0), rowStarts: new Array(0),
		written: new Array(0), writtenRuns: new Array(0), writtenShifted: false,
	};
}

function unitsOf(bytes: Readonly<Span<uint8>>, from: int32, to: int32): int32 {
	let units: int32 = 0;
	for (let i = from; i < to; i++) {
		const b: int32 = bytes[i] as int32;
		if ((b & 0xC0) != 0x80) { units = units + (b >= 0xF0 ? 2 : 1); }
	}
	return units;
}

function sameText(bytes: Readonly<Span<uint8>>, from: int32, to: int32, text: string): boolean {
	const other: Readonly<Span<uint8>> = text.asBytes();
	if ((other.length as int32) != to - from) { return false; }
	for (let k: int32 = from; k < to; k++) {
		if (bytes[k] != other[k - from]) { return false; }
	}
	return true;
}

function lineValues(shaped: Readonly<ShapedText>): Vec<int32> {
	let out: Vec<int32> = new Array(0);
	let last: int32 = -1;
	for (const g of shaped.glyphs) {
		if (g.charIndex != last) { out.push(g.codepoint); }
		last = g.charIndex;
	}
	return out;
}

struct WrapSlot {
	wrap: LineWrap;
	generation: int32;
}

export interface CachedShape {
	font: FontId;
	size: float32;
	letterSpacing: float32;
	direction: TextDirection;
	shaping: boolean;
	runLens: Vec<int32>;
	runShapes: Vec<RunShape>;
	breaks: Vec<int32>;
	shaped: ShapedText;
	wraps: Vec<WrapSlot>;
}

let shapesThisFrame: Map<string, CachedShape[]> = new Map<string, CachedShape[]>();
let shapesLastFrame: Map<string, CachedShape[]> = new Map<string, CachedShape[]>();

// GPUI's finish_frame (line_layout.rs:584-594): last frame's table is dropped, this frame's
// becomes the previous one.
let shapeFrame: int32 = -1;
let shapeEpoch: int32 = 0;
let shapeGeneration: int32 = 0;

export function advanceShapeFrame(frame: int32): void {
	if (frame == shapeFrame) { return; }
	shapeFrame = frame;
	shapeGeneration = shapeGeneration + 1;
	shapesLastFrame = shapesThisFrame;
	shapesThisFrame = new Map<string, CachedShape[]>();
}

export function clearShapeCache(): void {
	shapeGeneration = shapeGeneration + 2;
	shapesLastFrame = new Map<string, CachedShape[]>();
	shapesThisFrame = new Map<string, CachedShape[]>();
}

function syncShapeEpoch(): void {
	if (fontResolutionEpoch() != shapeEpoch) {
		clearShapeCache();
		shapeEpoch = fontResolutionEpoch();
	}
}

function sameInts(a: Readonly<Span<int32>>, b: Readonly<Span<int32>>): boolean {
	if (a.length != b.length) { return false; }
	for (let k: int32 = 0; k < (a.length as int32); k++) {
		if (a[k] != b[k]) { return false; }
	}
	return true;
}

function sameShapes(a: Readonly<Span<RunShape>>, b: Readonly<Span<RunShape>>): boolean {
	if (a.length != b.length) { return false; }
	for (let k: int32 = 0; k < (a.length as int32); k++) {
		if (a[k] != b[k]) { return false; }
	}
	return true;
}

function findShape(
	table: Map<string, CachedShape[]>,
	lineText: string,
	style: TextStyle,
	runLens: Readonly<Span<int32>>,
	runShapes: Readonly<Span<RunShape>>,
	breaks: Readonly<Span<int32>>,
	direction: TextDirection,
	shaping: boolean,
): CachedShape | null {
	const bucket = table.get(lineText);
	if (bucket === null) { return null; }
	for (const c of bucket) {
		if ((c.font as int32) == (style.font as int32) && c.size == style.size &&
			c.letterSpacing == style.letterSpacing && c.direction == direction &&
			c.shaping == shaping && sameInts(c.runLens, runLens) && sameShapes(c.runShapes, runShapes) &&
			sameInts(c.breaks, breaks)) {
			return c;
		}
	}
	return null;
}

function keepShape(lineText: string, entry: CachedShape): void {
	const held = shapesThisFrame.get(lineText);
	let bucket: CachedShape[] = held === null ? new Array(0) : held;
	bucket.push(entry);
	shapesThisFrame.set(lineText, bucket);
}

function shapedLine(
	lineText: string,
	style: TextStyle,
	lineRuns: Readonly<Span<TextRun>>,
	runLens: Readonly<Span<int32>>,
	runShapes: Readonly<Span<RunShape>>,
	breaks: Readonly<Span<int32>>,
	direction: TextDirection,
	shaping: boolean,
): Result<CachedShape, TextError> {
	syncShapeEpoch();
	const now = findShape(shapesThisFrame, lineText, style, runLens, runShapes, breaks, direction, shaping);
	if (now !== null) { return Result.ok(now); }
	const before = findShape(shapesLastFrame, lineText, style, runLens, runShapes, breaks, direction, shaping);
	if (before !== null) {
		keepShape(lineText, before);
		return Result.ok(before);
	}
	const shaped = shapeText(lineText, style, lineRuns, breaks, direction);
	if (!shaped.ok) { return Result.err(shaped.error); }
	const entry: CachedShape = {
		font: style.font, size: style.size, letterSpacing: style.letterSpacing, direction: direction,
		shaping: shaping, runLens: [...runLens], runShapes: [...runShapes], breaks: [...breaks],
		shaped: shaped.value, wraps: new Array(0),
	};
	keepShape(lineText, entry);
	return Result.ok(entry);
}

// GPUI's LineLayoutCache (line_layout.rs:457-719, shape_text text_system.rs:750): the text is
// shaped one hard line at a time and a line whose text, run slice, shaping breaks and style are
// unchanged keeps its shape, so an edit shapes only the lines it touched.
export function shapeLines(
	text: string,
	style: TextStyle,
	runs: Readonly<Span<TextRun>>,
	shapingBreaks: Readonly<Span<int32>>,
	direction: TextDirection,
	ref cache: LineShapes,
): Result<void, TextError> {
	const shaping: boolean = textShapingOn();
	const fontEpoch: int32 = fontResolutionEpoch();
	const reusable: boolean = cache.fontEpoch == fontEpoch &&
		cache.shaping == shaping && cache.direction == direction &&
		cache.style.font == style.font && cache.style.size == style.size &&
		cache.style.letterSpacing == style.letterSpacing;
	const cached: int32 = reusable ? cache.lines.length as int32 : 0;
	let byText: Map<string, int32> | null = null;
	let shift: int32 = 0;
	const bytes: Readonly<Span<uint8>> = text.asBytes();
	const total: int32 = bytes.length as int32;
	refuseBreaksOutside(shapingBreaks, unitsOf(bytes, 0, total));
	let lines: Vec<ShapedLine> = new Array(0);
	cache.runMap.length = 0;
	cache.runMapStarts.length = 0;
	let start: int32 = 0;
	let unitStart: int32 = 0;
	let run: int32 = 0;
	let runStart: int32 = 0;
	while (true) {
		const newline: int32 = text.byteIndexOf("\n", start);
		const stop: int32 = newline < 0 ? total : newline + 1;
		const unitEnd: int32 = unitStart + unitsOf(bytes, start, stop);
		let hit: int32 = (lines.length as int32) - shift;
		if (hit < 0 || hit >= cached || !sameText(bytes, start, stop, cache.lines[hit].text)) {
			hit = -1;
			if (cached > 0) {
				if (byText === null) {
					let index: Map<string, int32> = new Map<string, int32>();
					for (let k: int32 = 0; k < cached; k++) { index.set(cache.lines[k].text, k); }
					byText = index;
				}
				const found = byText.get(text.byteSlice(start, stop));
				if (found !== null) {
					hit = found;
					shift = (lines.length as int32) - hit;
				}
			}
		}
		const mapStart: int32 = cache.runMap.length as int32;
		cache.runMapStarts.push(mapStart);
		const lineRun: int32 = run;
		const lineRunStart: int32 = runStart;
		let alike: boolean = hit >= 0;
		let pieces: int32 = 0;
		while (run < (runs.length as int32) && runStart < unitEnd) {
			const end: int32 = runStart + runs[run].len;
			const len: int32 = Math.min(end, unitEnd) - Math.max(runStart, unitStart);
			if (len > 0) {
				if (alike) {
					const old: ShapedLine = cache.lines[hit];
					alike = pieces < (old.runLens.length as int32) && old.runLens[pieces] == len &&
						old.runShapes[pieces] == runs[run].runShape();
				}
				cache.runMap.push(run);
				pieces = pieces + 1;
			}
			if (end > unitEnd) { break; }
			run = run + 1;
			runStart = end;
		}
		let breakCount: int32 = 0;
		for (const at of shapingBreaks) {
			if (at >= unitStart && at < unitEnd) {
				if (alike) {
					const old: ShapedLine = cache.lines[hit];
					alike = breakCount < (old.breaks.length as int32) &&
						old.breaks[breakCount] == at - unitStart;
				}
				breakCount = breakCount + 1;
			}
		}
		if (alike) {
			const old: ShapedLine = cache.lines[hit];
			alike = pieces == (old.runLens.length as int32) && breakCount == (old.breaks.length as int32);
		}
		if (alike) {
			lines.push(cache.lines[hit]);
		} else {
			let runLens: Vec<int32> = new Array(0);
			let runShapes: Vec<RunShape> = new Array(0);
			let lineRuns: Vec<TextRun> = new Array(0);
			let at: int32 = lineRunStart;
			let walked: int32 = lineRun;
			for (let k: int32 = mapStart; k < (cache.runMap.length as int32); k++) {
				const r: int32 = cache.runMap[k];
				while (walked < r) {
					at = at + runs[walked].len;
					walked = walked + 1;
				}
				const len: int32 = Math.min(at + runs[r].len, unitEnd) - Math.max(at, unitStart);
				runLens.push(len);
				runShapes.push(runs[r].runShape());
				lineRuns.push({ ...runs[r], len: len });
			}
			let breaks: Vec<int32> = new Array(0);
			for (const b of shapingBreaks) {
				if (b >= unitStart && b < unitEnd) { breaks.push(b - unitStart); }
			}
			const lineText: string = start == 0 && stop == total ? text : text.byteSlice(start, stop);
			const shaped = shapedLine(lineText, style, lineRuns, runLens, runShapes, breaks, direction, shaping);
			if (!shaped.ok) {
				return Result.err({ kind: shaped.error.kind, index: shaped.error.index + unitStart });
			}
			lines.push({
				text: lineText, runLens: runLens, runShapes: runShapes, breaks: breaks,
				shaped: shaped.value.shaped, cached: shaped.value, wrap: UNWRAPPED,
			});
		}
		if (newline < 0) { break; }
		start = stop;
		unitStart = unitEnd;
	}
	cache.style = style;
	cache.shaping = shaping;
	cache.direction = direction;
	cache.fontEpoch = fontEpoch;
	cache.lines = lines;
	return Result.ok(null);
}

function lineParagraph(shaped: ShapedText, lineStart: int32): int32 {
	if (lineStart < (shaped.glyphs.length as int32)) { return shaped.glyphs[lineStart].line; }
	return (shaped.bidi.paragraphs.length as int32) - 1;
}

function lineLevelsOf(
	levels: Readonly<Span<int32>>,
	resets: Readonly<Span<int32>>,
	paragraph: int32,
	ref out: Vec<int32>,
): void {
	const count: int32 = levels.length as int32;
	for (let k = 0; k < count; k++) { out.push(levels[k]); }
	let trailing: boolean = true;
	for (let k = count - 1; k >= 0; k--) {
		if (resets[k] == SEPARATOR_RESET) {
			out[k] = paragraph;
			trailing = true;
		} else if (resets[k] == WHITESPACE_RESET) {
			if (trailing) { out[k] = paragraph; }
		} else {
			trailing = false;
		}
	}
}

// The glyphs of one line from `first`, at their logical x, take the reflected x of UAX #9 L2.
function reflectLine(
	glyphs: Span<LaidGlyph>,
	first: int32,
	levels: Readonly<Span<int32>>,
	resets: Readonly<Span<int32>>,
	paragraph: int32,
	inkRight: float32,
): void {
	let slots: Vec<int32> = new Array(0);
	lineLevelsOf(levels, resets, paragraph, slots);
	let highest: int32 = 0;
	for (const level of slots) {
		if (level > highest) { highest = level; }
	}
	if (highest == 0) { return; }
	const total: int32 = glyphs.length as int32;
	let xs: Vec<float32> = new Array(0);
	let advances: Vec<float32> = new Array(0);
	for (let k = first; k < total; k++) {
		xs.push(glyphs[k].x);
		advances.push(glyphs[k].advance);
	}
	let placed: Vec<float32> = new Array(0);
	visualPositions(slots, xs, advances, inkRight, placed);
	for (let k = first; k < total; k++) { glyphs[k].x = placed[k - first]; }
}

function reorderRow(
	shaped: ShapedText,
	lineStart: int32,
	glyphs: Span<LaidGlyph>,
	first: int32,
	inkRight: float32,
	ref bidi: LayoutBidi,
): void {
	if ((shaped.bidi.paragraphs.length as int32) == 0) { return; }
	const paragraph: int32 = shaped.bidi.paragraphs[lineParagraph(shaped, lineStart)];
	bidi.lineLevels.push(paragraph);
	const total: int32 = glyphs.length as int32;
	const base: int32 = bidi.levels.length as int32;
	for (let k = first; k < total; k++) {
		const elided: boolean = glyphs[k].byteEnd == glyphs[k].byteStart;
		bidi.levels.push(elided ? paragraph : shaped.bidi.levels[glyphs[k].charIndex]);
		bidi.resets.push(elided ? 0 : shaped.bidi.resets[glyphs[k].charIndex]);
		bidi.logicalX.push(glyphs[k].x);
	}
	const end: int32 = base + total - first;
	reflectLine(
		glyphs, first, bidi.levels[base..end], bidi.resets[base..end], paragraph, inkRight,
	);
}

export function slotLevels(this l: TextLayout, line: int32): Vec<int32> {
	let out: Vec<int32> = new Array(0);
	if ((l.bidi.lineLevels.length as int32) == 0) { return out; }
	const first: int32 = l.lines[line].firstGlyph;
	const end: int32 = first + l.lines[line].glyphCount;
	const paragraph: int32 = l.bidi.lineLevels[line];
	lineLevelsOf(l.bidi.levels[first..end], l.bidi.resets[first..end], paragraph, out);
	return out;
}

function lineWidthOf(glyphs: Readonly<Span<LaidGlyph>>, first: int32): float32 {
	let width: float32 = 0.0;
	for (let k = first; k < (glyphs.length as int32); k++) {
		const g: LaidGlyph = glyphs[k];
		if (g.codepoint != SPACE &&
			(g.glyph != NO_GLYPH || !g.shapeStart || g.codepoint == OBJECT_REPLACEMENT)) {
			width = g.x + g.advance;
		}
	}
	return width;
}

// Ghostty's coretext.zig:436-512 (b58ef1d67): a cluster's glyph takes its grid column and keeps
// only its own offset from the cluster's shaped start, so an earlier glyph's advance never moves
// a later cell. A base is a grapheme's first glyph, a combining mark keeps its offset from it.
function forceCells(
	glyphs: Span<LaidGlyph>, first: int32, cell: float32, cellWidths: Readonly<Span<uint8>>,
	constraintWidths: Readonly<Span<uint8>>, box: CellMetrics,
): float32 {
	let cells: int32 = 0;
	let head: int32 = first;
	let headCells: int32 = 0;
	let lastShaped: float32 = 0.0;
	let lastActual: float32 = 0.0;
	for (let k = first; k < (glyphs.length as int32); k++) {
		const shaped: float32 = glyphs[k].x;
		if (glyphs[k].clusterStart || k == first) {
			glyphs[head].advance = ((cells - headCells) as float32) * cell;
			head = k;
			headCells = cells;
			glyphs[k].x = (cells as float32) * cell;
			lastShaped = shaped;
			lastActual = glyphs[k].x;
		} else {
			glyphs[k].x = lastActual + (shaped - lastShaped);
		}
		cells = cells + cellsOf(glyphs, k, first, cellWidths);
	}
	if (head < (glyphs.length as int32)) {
		glyphs[head].advance = ((cells - headCells) as float32) * cell;
	}
	fitClusters(glyphs, first, cell, cellWidths, constraintWidths, box);
	return (cells as float32) * cell;
}

// WezTerm's glyphcache.rs:747-790 (e2a98e1): a shaped cluster whose ink is wider than its cells
// plus a quarter cell shrinks about its origin, its offsets with it. A glyph of the base font
// (font_idx == 0) scales by 1 / cells, which keeps a one-cell cluster whole; any other face
// shrinks to the width. The cluster is the shaper's (harfbuzz.rs:795-809), so a ligature owns
// the cells of the graphemes it consumed.
const OVERFLOW_CELLS: float32 = 0.25;

function inkExtent(g: LaidGlyph): [float32, float32] {
	if (hasColourTables(g.face)) {
		const colour: ColourTileBox = colourTileBox(g.face, g.glyph, g.size);
		if (colour.glyph == ColourGlyph.Present) {
			return [colour.left as float32, colour.right as float32];
		}
	}
	const box = glyphInkBox(g.face, g.glyph, g.size);
	return [box[0], box[2]];
}

function fitCluster(glyphs: Span<LaidGlyph>, head: int32, end: int32, cells: int32, cell: float32): void {
	if (isSpriteFace(glyphs[head].face)) { return; }
	const origin: float32 = glyphs[head].x;
	let inked: boolean = false;
	let left: float32 = 0.0;
	let right: float32 = 0.0;
	for (let k = head; k < end; k++) {
		if (glyphs[k].glyph == NO_GLYPH) { continue; }
		const [inkLeft, inkRight] = inkExtent(glyphs[k]);
		if (!(inkRight > inkLeft)) { continue; }
		const at: float32 = glyphs[k].x - origin + glyphs[k].offsetX;
		if (!inked || at + inkLeft < left) { left = at + inkLeft; }
		if (!inked || at + inkRight > right) { right = at + inkRight; }
		inked = true;
	}
	const room: float32 = ((cells < 1 ? 1 : cells) as float32 + OVERFLOW_CELLS) * cell;
	if (!inked || right - left <= room) { return; }
	const fit: float32 = isFontFace(glyphs[head].face)
		? 1.0 / ((cells < 1 ? 1 : cells) as float32)
		: room / (right - left);
	for (let k = head; k < end; k++) {
		glyphs[k].size = glyphs[k].size * fit;
		glyphs[k].offsetX = glyphs[k].offsetX * fit;
		glyphs[k].offsetY = glyphs[k].offsetY * fit;
		glyphs[k].x = origin + (glyphs[k].x - origin) * fit;
	}
}

function fitClusters(
	glyphs: Span<LaidGlyph>, first: int32, cell: float32, cellWidths: Readonly<Span<uint8>>,
	constraintWidths: Readonly<Span<uint8>>, box: CellMetrics,
): void {
	let head: int32 = first;
	let cells: int32 = 0;
	const total: int32 = glyphs.length as int32;
	for (let k = first; k < total; k++) {
		if (k > first && glyphs[k].boundary()) {
			fitOrConstrain(glyphs, head, k, cells, cell, constraintWidths, box);
			head = k;
			cells = 0;
		}
		cells = cells + cellsOf(glyphs, k, first, cellWidths);
	}
	if (head < total) { fitOrConstrain(glyphs, head, total, cells, cell, constraintWidths, box); }
}

function fitOrConstrain(
	glyphs: Span<LaidGlyph>, head: int32, end: int32, cells: int32, cell: float32,
	constraintWidths: Readonly<Span<uint8>>, box: CellMetrics,
): void {
	if ((constraintWidths.length as int32) != 0 && constrainCluster(glyphs, head, end, constraintWidths, box)) {
		return;
	}
	fitCluster(glyphs, head, end, cells, cell);
}

const INK_PROBE_SIZE: float32 = 1024.0;

function preciseInk(g: LaidGlyph): [float32, float32, float32, float32] {
	if (hasColourTables(g.face)) {
		const colour: ColourTileBox = colourTileBox(g.face, g.glyph, g.size);
		if (colour.glyph == ColourGlyph.Present) {
			return [colour.left as float32, colour.top as float32, colour.right as float32, colour.bottom as float32];
		}
	}
	const box = glyphInkBox(g.face, g.glyph, INK_PROBE_SIZE);
	const k: float32 = g.size / INK_PROBE_SIZE;
	return [box[0] * k, box[1] * k, box[2] * k, box[3] * k];
}

// Ghostty's generic.zig:3488-3500 and coretext.zig:340-390 (b58ef1d67): the glyph's ink box is
// resized and aligned into its constraint's cells, then the shaper's own offset is added on top.
function constrainCluster(
	glyphs: Span<LaidGlyph>, head: int32, end: int32,
	constraintWidths: Readonly<Span<uint8>>, box: CellMetrics,
): boolean {
	const g: LaidGlyph = glyphs[head];
	if (g.glyph == NO_GLYPH || g.byteEnd <= g.byteStart || g.size <= 0.0 || isSpriteFace(g.face)) {
		return false;
	}
	const cells: int32 = constraintWidths[g.byteStart] as int32;
	if (cells == 0) { return false; }
	const constraint = cellConstraint(g.codepoint);
	if (constraint == null) { return false; }
	for (let k = head + 1; k < end; k++) {
		if (glyphs[k].glyph != NO_GLYPH) { return false; }
	}
	const [left, top, right, bottom] = preciseInk(g);
	if (!(right > left && bottom > top)) { return false; }
	const ink: InkBox = { x: left, y: box.baseline - bottom, width: right - left, height: bottom - top };
	const placed: InkBox = constrainInk(uniformEquivalent(constraint), ink, box, cells);
	const k: float32 = placed.width / ink.width;
	glyphs[head].size = g.size * k;
	glyphs[head].offsetX = g.offsetX + placed.x - left * k;
	glyphs[head].offsetY = g.offsetY + (box.baseline - placed.y - placed.height) - top * k;
	return true;
}

// Ghostty shapes with each codepoint's grid column as its cluster (font/shape.zig Cell.x) and
// Zed starts a run at each cell's column (terminal_element.rs): the terminal's grid decides how
// many cells a cluster takes, so never derive it here from a Unicode width table.
function cellsOf(
	glyphs: Readonly<Span<LaidGlyph>>, k: int32, first: int32, cellWidths: Readonly<Span<uint8>>,
): int32 {
	const g: LaidGlyph = glyphs[k];
	if ((cellWidths.length as int32) == 0) { return g.clusterStart || k == first ? 1 : 0; }
	if (k > first && glyphs[k - 1].byteStart == g.byteStart) { return 0; }
	let cells: int32 = 0;
	for (let b = g.byteStart; b < g.byteEnd; b++) { cells = cells + (cellWidths[b] as int32); }
	return cells;
}

function pushLine(
	shaped: ShapedText,
	from: int32,
	end: int32,
	lineIndex: int32,
	ref out: Vec<LaidGlyph>,
): void {
	let delta: float32 = from < end ? -shaped.glyphs[from].x : 0.0;
	for (let k = from; k < end; k++) {
		const g: LaidGlyph = shaped.glyphs[k];
		const x: float32 = g.x + delta;
		const advance: float32 = g.rowAdvance(x, shaped.tabStop);
		delta = delta + advance - g.advance;
		out.push({ ...g, x: x, advance: advance, line: lineIndex });
	}
}

function boundary(this g: LaidGlyph): boolean {
	return g.clusterStart && g.shapeStart;
}

function rowAdvance(this g: LaidGlyph, x: float32, stop: float32): float32 {
	if (g.codepoint != TAB || stop <= 0.0) { return g.advance; }
	const next: float32 = ((Math.floor(x / stop) as float32) + 1.0) * stop;
	return next - x;
}

function ellipsisGlyph(shaped: ShapedText): LaidGlyph {
	if ((shaped.ellipsis.length as int32) == 0) {
		const style: TextStyle = shaped.style;
		const source: CodepointFace = codepointFace(style.font, ELLIPSIS);
		const size: float32 = style.size * source.scale;
		const glyph: int32 = glyphIndex(source.face, ELLIPSIS);
		shaped.ellipsis.push({
			face: source.face, glyph: glyph, size: size, codepoint: ELLIPSIS, x: 0.0,
			advance: glyphAdvance(source.face, glyph, size), line: 0, charIndex: 0, index: 0,
			byteStart: 0, byteEnd: 0, run: NO_RUN, clusterStart: true, shapeStart: true,
			offsetX: 0.0, offsetY: 0.0,
		});
	}
	return shaped.ellipsis[0];
}

function elided(
	shaped: ShapedText,
	at: int32,
	x: float32,
	lineIndex: int32,
	run: int32,
): LaidGlyph {
	const g: LaidGlyph = shaped.glyphs[at];
	return {
		...ellipsisGlyph(shaped), x: x, line: lineIndex, charIndex: g.charIndex, index: g.index,
		byteStart: g.byteStart, byteEnd: g.byteStart, run: run,
	};
}

// GPUI's truncation (line_wrapper.rs:141-446): the line keeps what fits beside an ellipsis,
// cut only where a grapheme starts.
function trimsBeforeEllipsis(codepoint: int32): boolean {
	return isWhitespace(codepoint) ||
		(codepoint >= 0x21 && codepoint <= 0x2F) || (codepoint >= 0x3A && codepoint <= 0x40) ||
		(codepoint >= 0x5B && codepoint <= 0x60) || (codepoint >= 0x7B && codepoint <= 0x7E);
}

function isWhitespace(codepoint: int32): boolean {
	return (codepoint >= 0x09 && codepoint <= 0x0D) || codepoint == SPACE ||
		codepoint == 0x85 || codepoint == 0xA0 || codepoint == 0x1680 ||
		(codepoint >= 0x2000 && codepoint <= 0x200A) || codepoint == 0x2028 ||
		codepoint == 0x2029 || codepoint == 0x202F || codepoint == 0x205F || codepoint == 0x3000;
}

struct RowLimit {
	rows: int32;
	textBelow: boolean;
}

const NO_ROW_LIMIT: RowLimit = { rows: 0, textBelow: false };

function holdsText(glyphs: Readonly<Span<LaidGlyph>>, from: int32): boolean {
	for (let k = from; k < (glyphs.length as int32); k++) {
		if (!isWhitespace(glyphs[k].codepoint)) { return true; }
	}
	return false;
}

function pushTruncated(
	shaped: ShapedText,
	from: int32,
	to: int32,
	lineIndex: int32,
	ref out: Vec<LaidGlyph>,
	room: float32,
	truncate: Truncate,
	textBelow: boolean,
): void {
	const first: int32 = out.length as int32;
	pushLine(shaped, from, to, lineIndex, out);
	const full: float32 = lineWidthOf(out, first);
	if (!textBelow && (full <= room || to <= from)) { return; }
	let line: Vec<LaidGlyph> = new Array(0);
	for (let k = first; k < (out.length as int32); k++) { line.push(out[k]); }
	while ((out.length as int32) > first) { out.pop(); }
	const dots: float32 = ellipsisGlyph(shaped).advance;
	const count: int32 = line.length as int32;
	const content: float32 = room - dots;
	const headBudget: float32 =
		truncate == Truncate.Middle ? (content * (2.0 / 3.0)) as float32 : content;
	const tailBudget: float32 = truncate == Truncate.Middle ? content - headBudget : content;
	let head: int32 = 0;
	if (truncate != Truncate.Start) {
		while (head < count) {
			let next: int32 = head + 1;
			let right: float32 = line[head].x + line[head].advance;
			while (next < count && !line[next].boundary()) {
				const markRight: float32 = line[next].x + line[next].advance;
				if (markRight > right) { right = markRight; }
				next = next + 1;
			}
			if (right > headBudget) { break; }
			head = next;
		}
	}
	if (truncate == Truncate.End) {
		while (head > 0 && trimsBeforeEllipsis(line[head - 1].codepoint)) { head = head - 1; }
	}
	let tail: int32 = count;
	if (truncate != Truncate.End) {
		const end: float32 = line[count - 1].x + line[count - 1].advance;
		for (let at: int32 = count - 1; at >= head; at--) {
			if (end - line[at].x > tailBudget) { break; }
			if (line[at].boundary()) { tail = at; }
		}
	}
	for (let k = 0; k < head; k++) { out.push(line[k]); }
	const cut: int32 = head < count || textBelow ? head : count - 1;
	const dotsX: float32 = head > 0 ? line[head - 1].x + line[head - 1].advance : 0.0;
	const beside: int32 = head > 0 ? head - 1 : tail < count ? tail : Math.max(count - 1, 0);
	const run: int32 = shaped.glyphs[from + beside].run;
	out.push(elided(shaped, from + cut, dotsX, lineIndex, run));
	if (tail < count) {
		const shift: float32 = dotsX + dots - line[tail].x;
		for (let k = tail; k < count; k++) { out.push({ ...line[k], x: line[k].x + shift }); }
	}
}

export function wrapText(shaped: ShapedText, style: TextStyle, options: LineOptions): TextLayout {
	const noCells: Vec<uint8> = new Array(0);
	return wrapOnGrid(shaped, style, options, noCells, noCells);
}

const NO_CELL_BOX: CellMetrics = { cell: 0.0, height: 0.0, baseline: 0.0, iconHeight: 0.0, iconHeightSingle: 0.0 };

function cellBoxOf(face: int32, size: float32, metrics: FaceMetrics, cell: float32): CellMetrics {
	const height: float32 = metrics.ascent + metrics.descent + metrics.lineGap;
	const heights = faceHeights(face);
	const cap: float32 = (heights.capHeight > 0.0 ? heights.capHeight : heights.capHeightEstimate) * size;
	return {
		cell: cell,
		height: height,
		baseline: metrics.descent + metrics.lineGap,
		iconHeight: height,
		iconHeightSingle: (2.0 * cap + height) / 3.0,
	};
}

function mismatchedCells(bytes: int32, cellWidths: Readonly<Span<uint8>>): boolean {
	const widths: int32 = cellWidths.length as int32;
	if (widths == 0 || widths == bytes) { return false; }
	console.log(
		`void2d: cell widths cover ${widths} bytes, the text has ${bytes}; ` +
		`laid out one cell per cluster`,
	);
	return true;
}

function mismatchedConstraints(bytes: int32, constraintWidths: Readonly<Span<uint8>>): boolean {
	const constrained: int32 = constraintWidths.length as int32;
	if (constrained == 0 || constrained == bytes) { return false; }
	console.log(
		`void2d: constraint widths cover ${constrained} bytes, the text has ${bytes}; ` +
		`drawn with no constraints`,
	);
	return true;
}

function constraintBox(
	primary: int32, style: TextStyle, options: LineOptions, constraintWidths: Readonly<Span<uint8>>,
): CellMetrics {
	if ((constraintWidths.length as int32) == 0) { return NO_CELL_BOX; }
	return cellBoxOf(primary, style.size, faceMetrics(primary, style.size), options.forceWidth);
}

function wrapsAt(
	shaped: ShapedText, style: TextStyle, options: LineOptions, cellWidths: Readonly<Span<uint8>>,
): boolean {
	const flows: boolean = options.truncate == Truncate.None || options.maxLines > 0;
	const wrapping: boolean = style.maxWidth > 0.0 && flows &&
		!fitsUnbroken(shaped, style.maxWidth, options.forceWidth, cellWidths);
	const count: int32 = shaped.glyphs.length as int32;
	if (wrapping && count > 0 && (shaped.breaks.length as int32) == 0) {
		shaped.breaks = lineBreaks(shaped.values);
		when (voidShaper) {
			for (let k = 0; k < count; k++) {
				if (!shaped.glyphs[k].shapeStart) { shaped.breaks[k] = false; }
			}
		}
	}
	return wrapping;
}

export struct WrapKey {
	valid: boolean;
	maxWidth: float32;
	lineSpacing: float32;
	lineHeight: float32;
	options: LineOptions;
	limit: RowLimit;
	cells: Vec<uint8>;
	constraints: Vec<uint8>;
	bidi: boolean;
}

export interface LineWrap {
	key: WrapKey;
	glyphs: Vec<LaidGlyph>;
	bidi: LayoutBidi;
	rows: Vec<LineBox>;
	ink: Vec<float32>;
	width: float32;
	top: float32;
}

export const NO_INK: float32 = 1e30;

const UNWRAPPED: LineWrap = emptyWrap();

function emptyWrap(): LineWrap {
	return {
		key: {
			valid: false, maxWidth: 0.0, lineSpacing: 0.0, lineHeight: 0.0, options: PLAIN_LINES,
			limit: NO_ROW_LIMIT, cells: new Array(0), constraints: new Array(0), bidi: false,
		},
		glyphs: new Array(0),
		bidi: {
			levels: new Array(0), resets: new Array(0), logicalX: new Array(0),
			lineLevels: new Array(0),
		},
		rows: new Array(0),
		ink: new Array(0),
		width: 0.0,
		top: 0.0,
	};
}

function rowInk(ref wrap: LineWrap): void {
	wrap.ink.length = 4 * wrap.rows.length;
	for (let r: int32 = 0; r < (wrap.rows.length as int32); r++) {
		wrap.ink[4 * r] = NO_INK;
		wrap.ink[4 * r + 1] = NO_INK;
		wrap.ink[4 * r + 2] = -NO_INK;
		wrap.ink[4 * r + 3] = -NO_INK;
	}
	for (const g of wrap.glyphs) {
		if (g.glyph == NO_GLYPH) { continue; }
		const [left, top, right, bottom] = glyphInkBox(g.face, g.glyph, g.size);
		if (right <= left || bottom <= top) { continue; }
		const baseline: float32 = wrap.rows[g.line].baseline + g.offsetY;
		const penX: float32 = g.x + g.offsetX;
		const k: int32 = 4 * g.line;
		if (penX + left < wrap.ink[k]) { wrap.ink[k] = penX + left; }
		if (baseline + top < wrap.ink[k + 1]) { wrap.ink[k + 1] = baseline + top; }
		if (penX + right > wrap.ink[k + 2]) { wrap.ink[k + 2] = penX + right; }
		if (baseline + bottom > wrap.ink[k + 3]) { wrap.ink[k + 3] = baseline + bottom; }
	}
}

function wrapParagraph(
	shaped: ShapedText,
	start: int32,
	paragraphEnd: int32,
	style: TextStyle,
	options: LineOptions,
	cellWidths: Readonly<Span<uint8>>,
	constraintWidths: Readonly<Span<uint8>>,
	cellBox: CellMetrics,
	wrapping: boolean,
	limit: RowLimit,
	primary: int32,
	into: LineWrap,
): void {
	if (options.forceWidth > 0.0 && (shaped.boxes.length as int32) > 0) {
		console.log("void2d: a text box has its own width and cannot sit on a cell grid");
		unreachable;
	}
	const count: int32 = shaped.glyphs.length as int32;
	const elides: boolean = options.truncate != Truncate.None;
	let lineStart: int32 = start;
	let row: int32 = 0;
	while (true) {
		const indent: float32 = row > 0 ? options.hangingIndent : 0.0;
		row = row + 1;
		const last: boolean = row == limit.rows;
		const truncating: boolean = elides &&
			(last ? options.forceWidth <= 0.0 : limit.rows == 0 && style.maxWidth > 0.0);
		const room: float32 = style.maxWidth > 0.0 ? style.maxWidth - indent : Infinity as float32;
		const lineBreak: LineBreak = wrapping && !truncating
			? breakAfter(shaped, lineStart, paragraphEnd, room, options, cellWidths)
			: { end: paragraphEnd, next: paragraphEnd };
		const end: int32 = lineBreak.end;
		const lineIndex: int32 = into.rows.length as int32;
		const firstGlyph: int32 = into.glyphs.length as int32;
		if (truncating) {
			pushTruncated(
				shaped, lineStart, end, lineIndex, into.glyphs, room,
				limit.textBelow ? Truncate.End : options.truncate, limit.textBelow,
			);
		} else {
			pushLine(shaped, lineStart, end, lineIndex, into.glyphs);
		}
		let lineWidth: float32 = options.forceWidth > 0.0
			? forceCells(into.glyphs, firstGlyph, options.forceWidth, cellWidths, constraintWidths, cellBox)
			: lineWidthOf(into.glyphs, firstGlyph);
		reorderRow(shaped, lineStart, into.glyphs, firstGlyph, lineWidth, into.bidi);
		for (let k = firstGlyph; k < (into.glyphs.length as int32); k++) {
			into.glyphs[k].x = into.glyphs[k].x + indent;
		}
		const fixed: boolean = style.lineHeight > 0.0;
		const box: FaceMetrics = fixed || options.forceWidth > 0.0
			? faceMetrics(primary, style.size)
			: tallestFaces(
				into.glyphs[firstGlyph..(into.glyphs.length as int32)], shaped.boxes, primary, style,
			);
		const height: float32 = rowHeight(style, box);
		const leading: float32 = fixed ? (height - box.ascent - box.descent) * 0.5 : 0.0;
		const atEnd: boolean = lineStart >= count;
		const indexStart: int32 = atEnd ? shaped.units : shaped.glyphs[lineStart].index;
		const byteStart: int32 = atEnd ? shaped.bytes : shaped.glyphs[lineStart].byteStart;
		const indexEnd: int32 = end > lineStart ? unitsTo(shaped, end) : indexStart;
		const byteEnd: int32 = end > lineStart ? shaped.glyphs[end - 1].byteEnd : byteStart;
		into.rows.push({
			firstGlyph: firstGlyph,
			glyphCount: (into.glyphs.length as int32) - firstGlyph,
			x: indent,
			top: into.top,
			baseline: into.top + leading + box.ascent,
			height: height,
			width: lineWidth,
			charStart: lineStart,
			charEnd: end,
			indexStart: indexStart,
			indexEnd: indexEnd,
			byteStart: byteStart,
			byteEnd: byteEnd,
		});
		if (indent + lineWidth > into.width) { into.width = indent + lineWidth; }
		into.top = into.top + height + style.lineSpacing;
		if (last || lineBreak.next >= paragraphEnd) { break; }
		lineStart = lineBreak.next;
	}
}

function paragraphEndFrom(shaped: ShapedText, start: int32): int32 {
	const count: int32 = shaped.glyphs.length as int32;
	let end: int32 = start;
	while (end < count && shaped.glyphs[end].codepoint != NEWLINE) { end = end + 1; }
	return end;
}

function laidOut(rows: LineWrap, style: TextStyle, primary: int32): TextLayout {
	alignLines(rows.glyphs, rows.rows, style, rows.width);
	const metrics = faceMetrics(primary, style.size);
	return {
		glyphs: move rows.glyphs,
		bidi: move rows.bidi,
		lines: move rows.rows,
		ascent: metrics.ascent,
		descent: metrics.descent,
		lineHeight: rowHeight(style, metrics),
		width: rows.width,
		height: rows.top - style.lineSpacing,
		decoration: decorationMetrics(primary, style.size),
	};
}

export function wrapOnGrid(
	shaped: ShapedText, style: TextStyle, options: LineOptions, cellWidths: Readonly<Span<uint8>>,
	constraintWidths: Readonly<Span<uint8>>,
): TextLayout {
	if (mismatchedCells(shaped.bytes, cellWidths)) { return wrapText(shaped, style, options); }
	if (mismatchedConstraints(shaped.bytes, constraintWidths)) {
		const noConstraints: Vec<uint8> = new Array(0);
		return wrapOnGrid(shaped, style, options, cellWidths, noConstraints);
	}
	const primary: int32 = fontFace(style.font);
	const cellBox: CellMetrics = constraintBox(primary, style, options, constraintWidths);
	const wrapping: boolean = wrapsAt(shaped, style, options, cellWidths);
	const count: int32 = shaped.glyphs.length as int32;
	let rows: LineWrap = emptyWrap();
	let start: int32 = 0;
	while (true) {
		const paragraphEnd: int32 = paragraphEndFrom(shaped, start);
		const limit: RowLimit = options.maxLines <= 0 ? NO_ROW_LIMIT : {
			rows: options.maxLines - (rows.rows.length as int32),
			textBelow: holdsText(shaped.glyphs, paragraphEnd),
		};
		wrapParagraph(
			shaped, start, paragraphEnd, style, options, cellWidths, constraintWidths, cellBox, wrapping,
			limit, primary, rows,
		);
		if (paragraphEnd >= count || (rows.rows.length as int32) == options.maxLines) { break; }
		start = paragraphEnd + 1;
	}
	return laidOut(rows, style, primary);
}

function sameCells(a: Readonly<Span<uint8>>, b: Readonly<Span<uint8>>): boolean {
	if (a.length != b.length) { return false; }
	for (let k: int32 = 0; k < (a.length as int32); k++) {
		if (a[k] != b[k]) { return false; }
	}
	return true;
}

function wrapHolds(
	key: Readonly<WrapKey>,
	style: TextStyle,
	options: LineOptions,
	limit: RowLimit,
	cells: Readonly<Span<uint8>>,
	constraints: Readonly<Span<uint8>>,
	bidi: boolean,
): boolean {
	return key.valid && key.maxWidth == style.maxWidth && key.lineSpacing == style.lineSpacing &&
		key.lineHeight == style.lineHeight &&
		key.options == options && key.limit == limit && key.bidi == bidi &&
		sameCells(key.cells, cells) && sameCells(key.constraints, constraints);
}

function wrapLine(
	shaped: ShapedText,
	style: TextStyle,
	options: LineOptions,
	limit: RowLimit,
	cells: Readonly<Span<uint8>>,
	constraints: Readonly<Span<uint8>>,
	bidi: boolean,
	direction: TextDirection,
	primary: int32,
	rows: LineWrap,
): void {
	let held: BidiRuns = { levels: new Array(0), resets: new Array(0), paragraphs: new Array(0) };
	if (bidi) {
		let resolved: BidiRuns = { levels: new Array(0), resets: new Array(0), paragraphs: new Array(0) };
		resolveText(
			lineValues(shaped), direction, resolved.levels, resolved.resets, resolved.paragraphs,
		);
		held = move shaped.bidi;
		shaped.bidi = move resolved;
	}
	rows.glyphs.length = 0;
	rows.bidi.levels.length = 0;
	rows.bidi.resets.length = 0;
	rows.bidi.logicalX.length = 0;
	rows.bidi.lineLevels.length = 0;
	rows.rows.length = 0;
	rows.ink.length = 0;
	rows.width = 0.0;
	rows.top = 0.0;
	const wrapping: boolean = wrapsAt(shaped, style, options, cells);
	wrapParagraph(
		shaped, 0, paragraphEndFrom(shaped, 0), style, options, cells, constraints,
		constraintBox(primary, style, options, constraints), wrapping, limit, primary, rows,
	);
	if (bidi) { shaped.bidi = move held; }
	let kept: Vec<uint8> = new Array(0);
	for (const c of cells) { kept.push(c); }
	let keptConstraints: Vec<uint8> = new Array(0);
	for (const c of constraints) { keptConstraints.push(c); }
	rows.key = {
		valid: true, maxWidth: style.maxWidth, lineSpacing: style.lineSpacing,
		lineHeight: style.lineHeight, options: options, limit: limit,
		cells: kept, constraints: keptConstraints, bidi: bidi,
	};
	rowInk(rows);
}

function liveWrap(slot: WrapSlot): boolean {
	return shapeGeneration - slot.generation <= 1;
}

// GPUI's layout_wrapped_line (line_layout.rs:597-650): a wrap is kept with its shape for the
// frame that made it and the next.
function sharedWrap(
	cached: CachedShape,
	style: TextStyle,
	options: LineOptions,
	limit: RowLimit,
	cells: Readonly<Span<uint8>>,
	constraints: Readonly<Span<uint8>>,
	bidi: boolean,
): LineWrap | null {
	syncShapeEpoch();
	for (let k: int32 = 0; k < (cached.wraps.length as int32); k++) {
		const slot: WrapSlot = cached.wraps[k];
		if (liveWrap(slot) && wrapHolds(slot.wrap.key, style, options, limit, cells, constraints, bidi)) {
			cached.wraps[k].generation = shapeGeneration;
			return slot.wrap;
		}
	}
	return null;
}

function keepWrap(cached: CachedShape, wrap: LineWrap): void {
	let live: int32 = 0;
	for (let k: int32 = 0; k < (cached.wraps.length as int32); k++) {
		if (liveWrap(cached.wraps[k])) {
			cached.wraps[live] = cached.wraps[k];
			live = live + 1;
		}
	}
	cached.wraps.shrink(live);
	cached.wraps.push({ wrap: wrap, generation: shapeGeneration });
}

@noinline function missedWrap(
	cached: CachedShape,
	shaped: ShapedText,
	style: TextStyle,
	options: LineOptions,
	limit: RowLimit,
	cells: Readonly<Span<uint8>>,
	constraints: Readonly<Span<uint8>>,
	bidi: boolean,
	direction: TextDirection,
	primary: int32,
): LineWrap {
	const shared: LineWrap | null = sharedWrap(cached, style, options, limit, cells, constraints, bidi);
	if (shared !== null) { return shared; }
	const fresh: LineWrap = emptyWrap();
	wrapLine(shaped, style, options, limit, cells, constraints, bidi, direction, primary, fresh);
	keepWrap(cached, fresh);
	return fresh;
}

function sameRunIndices(shapes: LineShapes, li: int32, from: int32): boolean {
	const start: int32 = shapes.runMapStarts[li];
	const end: int32 = li + 1 < (shapes.runMapStarts.length as int32)
		? shapes.runMapStarts[li + 1]
		: shapes.runMap.length as int32;
	if (from + end - start > (shapes.writtenRuns.length as int32)) { return false; }
	for (let k: int32 = start; k < end; k++) {
		if (shapes.runMap[k] != shapes.writtenRuns[from + k - start]) { return false; }
	}
	return true;
}

function textFrom(shapes: Readonly<LineShapes>, line: int32): boolean {
	for (let li = line; li < (shapes.lines.length as int32); li++) {
		if (holdsText(shapes.lines[li].shaped.glyphs, 0)) { return true; }
	}
	return false;
}

// GPUI's WrappedLineLayout (line_layout.rs:277), cached with its wrap width per line
// (line_layout.rs:457-719): each hard line wraps on its own and keeps its rows while its shape,
// width, options and cells hold.
export function wrapLines(
	ref shapes: LineShapes,
	style: TextStyle,
	options: LineOptions,
	cellWidths: Readonly<Span<uint8>>,
	constraintWidths: Readonly<Span<uint8>>,
	ref out: TextLayout,
): void {
	const count: int32 = shapes.lines.length as int32;
	let total: int32 = 0;
	let anyBidi: boolean = false;
	for (let li: int32 = 0; li < count; li++) {
		total = total + shapes.lines[li].shaped.bytes;
		if ((shapes.lines[li].shaped.bidi.paragraphs.length as int32) > 0) { anyBidi = true; }
	}
	const gridded: boolean = !mismatchedCells(total, cellWidths) &&
		(cellWidths.length as int32) > 0;
	const constrained: boolean = !mismatchedConstraints(total, constraintWidths) &&
		(constraintWidths.length as int32) > 0;
	const primary: int32 = fontFace(style.font);
	out.bidi.levels.length = 0;
	out.bidi.resets.length = 0;
	out.bidi.logicalX.length = 0;
	out.bidi.lineLevels.length = 0;
	out.width = 0.0;
	shapes.glyphStarts.length = 0;
	shapes.rowStarts.length = 0;
	const shifts: boolean = alignShare(style.align) != 0.0;
	if (shifts || shapes.writtenShifted) { shapes.written.length = 0; }
	shapes.writtenShifted = shifts;
	let top: float32 = 0.0;
	let chars: int32 = 0;
	let units: int32 = 0;
	let bytes: int32 = 0;
	let shapedBase: int32 = 0;
	let glyphBase: int32 = 0;
	let rowBase: int32 = 0;
	for (let li: int32 = 0; li < count; li++) {
		if (options.maxLines > 0 && rowBase >= options.maxLines) { break; }
		const shaped: ShapedText = shapes.lines[li].shaped;
		const cells: Readonly<Span<uint8>> =
			cellWidths[(gridded ? bytes : 0)..(gridded ? bytes + shaped.bytes : 0)];
		const constraints: Readonly<Span<uint8>> =
			constraintWidths[(constrained ? bytes : 0)..(constrained ? bytes + shaped.bytes : 0)];
		const bidi: boolean = anyBidi && (shaped.bidi.paragraphs.length as int32) == 0;
		const limit: RowLimit = options.maxLines <= 0 ? NO_ROW_LIMIT : {
			rows: options.maxLines - rowBase, textBelow: textFrom(shapes, li + 1),
		};
		if (!wrapHolds(shapes.lines[li].wrap.key, style, options, limit, cells, constraints, bidi)) {
			shapes.lines[li].wrap = missedWrap(
				shapes.lines[li].cached, shaped, style, options, limit, cells, constraints, bidi,
				shapes.direction, primary,
			);
		}
		const wrap: LineWrap = shapes.lines[li].wrap;
		shapes.glyphStarts.push(glyphBase);
		shapes.rowStarts.push(rowBase);
		const glyphEnd: int32 = glyphBase + (wrap.glyphs.length as int32);
		const rowEnd: int32 = rowBase + (wrap.rows.length as int32);
		if ((out.glyphs.length as int32) < glyphEnd) { out.glyphs.length = glyphEnd; }
		if ((out.lines.length as int32) < rowEnd) { out.lines.length = rowEnd; }
		const there: boolean = li < (shapes.written.length as int32) &&
			shapes.written[li].wrap === wrap && shapes.written[li].glyphs == glyphBase &&
			shapes.written[li].rows == rowBase && shapes.written[li].chars == chars &&
			shapes.written[li].units == units && shapes.written[li].bytes == bytes &&
			shapes.written[li].shaped == shapedBase && shapes.written[li].top == top &&
			sameRunIndices(shapes, li, shapes.written[li].runs);
		if (there) {
			shapes.written[li].runs = shapes.runMapStarts[li];
		} else {
			lineWritings = lineWritings + 1.0;
			const writing: WrittenLine = {
				wrap: wrap, stamp: lineWritings, glyphs: glyphBase, rows: rowBase, chars: chars,
				units: units, bytes: bytes, shaped: shapedBase, top: top, runs: shapes.runMapStarts[li],
			};
			if (li < (shapes.written.length as int32)) {
				shapes.written[li] = writing;
			} else {
				shapes.written.push(writing);
			}
			for (let k: int32 = 0; k < (wrap.glyphs.length as int32); k++) {
				const g: LaidGlyph = wrap.glyphs[k];
				out.glyphs[glyphBase + k] = {
					...g,
					line: g.line + rowBase,
					charIndex: g.charIndex + chars,
					index: g.index + units,
					byteStart: g.byteStart + bytes,
					byteEnd: g.byteEnd + bytes,
					run: g.run == NO_RUN ? NO_RUN : shapes.runMap[shapes.runMapStarts[li] + g.run],
				};
			}
			for (let k: int32 = 0; k < (wrap.rows.length as int32); k++) {
				const r: LineBox = wrap.rows[k];
				out.lines[rowBase + k] = {
					...r,
					firstGlyph: r.firstGlyph + glyphBase,
					top: r.top + top,
					baseline: r.baseline + top,
					charStart: r.charStart + shapedBase,
					charEnd: r.charEnd + shapedBase,
					indexStart: r.indexStart + units,
					indexEnd: r.indexEnd + units,
					byteStart: r.byteStart + bytes,
					byteEnd: r.byteEnd + bytes,
				};
			}
		}
		for (const level of wrap.bidi.levels) { out.bidi.levels.push(level); }
		for (const reset of wrap.bidi.resets) { out.bidi.resets.push(reset); }
		for (const x of wrap.bidi.logicalX) { out.bidi.logicalX.push(x); }
		for (const level of wrap.bidi.lineLevels) { out.bidi.lineLevels.push(level); }
		if (wrap.width > out.width) { out.width = wrap.width; }
		top = top + wrap.top;
		const last: int32 = (shaped.glyphs.length as int32) - 1;
		chars = chars + (last >= 0 ? shaped.glyphs[last].charIndex + 1 : 0);
		units = units + shaped.units;
		bytes = bytes + shaped.bytes;
		shapedBase = shapedBase + (shaped.glyphs.length as int32);
		glyphBase = glyphEnd;
		rowBase = rowEnd;
	}
	out.glyphs.length = glyphBase;
	out.lines.length = rowBase;
	shapes.written.shrink(shapes.rowStarts.length as int32);
	shapes.writtenRuns.length = 0;
	for (const r of shapes.runMap) { shapes.writtenRuns.push(r); }
	alignLines(out.glyphs, out.lines, style, out.width);
	const metrics = faceMetrics(primary, style.size);
	out.ascent = metrics.ascent;
	out.descent = metrics.descent;
	out.lineHeight = rowHeight(style, metrics);
	out.height = top - style.lineSpacing;
	out.decoration = decorationMetrics(primary, style.size);
}

function unitsTo(shaped: ShapedText, end: int32): int32 {
	const last: LaidGlyph = shaped.glyphs[end - 1];
	return last.index + (last.codepoint >= 0x10000 ? 2 : 1);
}

export function layout(
	this typeof TextLayout,
	text: string,
	style: TextStyle,
	direction: TextDirection = TextDirection.Auto,
): Result<TextLayout, TextError> {
	const plain: Vec<TextRun> = new Array(0);
	return layoutRuns(text, style, plain, direction);
}

export function layoutRuns(
	text: string,
	style: TextStyle,
	runs: Readonly<Span<TextRun>>,
	direction: TextDirection = TextDirection.Auto,
): Result<TextLayout, TextError> {
	const noBreaks: Vec<int32> = new Array(0);
	const shaped = try shapeText(text, style, runs, noBreaks, direction);
	return Result.ok(wrapText(shaped, style, PLAIN_LINES));
}

export function calcTextWidth(text: string, style: TextStyle): Result<float32, TextError> {
	const laid = try TextLayout.layout(text, { ...style, maxWidth: 0.0 });
	return Result.ok(laid.width);
}

export function splitText(this l: TextLayout, text: string): string {
	let out: string = "";
	for (let i = 0; i < (l.lines.length as int32); i++) {
		if (i > 0) { out += "\n"; }
		out += text.byteSlice(l.lines[i].byteStart, l.lines[i].byteEnd);
	}
	return out;
}

// GPUI's WrapAffinity (line_layout.rs:581-588): an index two rows share at a wrap with no
// separator is the end of the upper row, or the start of the lower one.
export enum WrapAffinity {
	Upstream,
	Downstream,
}

function lineOfIndex(this l: TextLayout, index: int32, affinity: WrapAffinity): int32 {
	const last: int32 = (l.lines.length as int32) - 1;
	for (let i = 0; i < last; i++) {
		if (index < l.lines[i + 1].indexStart ||
			(index == l.lines[i].indexEnd && affinity == WrapAffinity.Upstream)) {
			return i;
		}
	}
	return last;
}

// GPUI's x_for_index (line_layout.rs:61-129), over every line: the x of the caret before
// `index`, a UTF-16 unit; past a line's last glyph it is the line's end.
export function xForIndex(
	this l: TextLayout, index: int32, affinity: WrapAffinity = WrapAffinity.Upstream,
): float32 {
	if ((l.lines.length as int32) == 0) { return 0.0; }
	const li: int32 = l.lineOfIndex(index, affinity);
	const line: LineBox = l.lines[li];
	const end: int32 = line.firstGlyph + line.glyphCount;
	if (l.isBidiLine(li)) {
		const edges = l.lineEdges(li);
		const clusters: int32 = edges.starts.length as int32;
		for (let k = line.firstGlyph; k < end; k++) {
			if (l.glyphs[k].index < index) { continue; }
			for (let j = 0; j < clusters; j++) {
				if (edges.starts[j] >= k) { return edges.edges[j]; }
			}
		}
		return edges.edges[clusters];
	}
	for (let k = line.firstGlyph; k < end; k++) {
		if (l.glyphs[k].index >= index) { return l.glyphs[k].x; }
	}
	return l.clusterEnd(line);
}

function distance(a: float32, b: float32): float32 {
	return a < b ? b - a : a - b;
}

export function selectedExtents(
	this l: TextLayout, li: int32, start: int32, end: int32, gap: float32, tail: float32,
): Vec<float32> {
	let out: Vec<float32> = new Array(0);
	const first: int32 = l.lines[li].firstGlyph;
	const stop: int32 = first + l.lines[li].glyphCount;
	let flags: Vec<boolean> = new Array(0);
	let indices: Vec<int32> = new Array(0);
	let xs: Vec<float32> = new Array(0);
	let advances: Vec<float32> = new Array(0);
	let left: float32 = l.lines[li].x;
	let right: float32 = l.lines[li].x;
	for (let k = first; k < stop; k++) {
		flags.push(l.glyphs[k].clusterStart);
		indices.push(l.glyphs[k].index);
		xs.push(l.glyphs[k].x);
		advances.push(l.glyphs[k].advance);
		if (k == first || l.glyphs[k].x < left) { left = l.glyphs[k].x; }
		if (k == first || l.glyphs[k].x + l.glyphs[k].advance > right) {
			right = l.glyphs[k].x + l.glyphs[k].advance;
		}
	}
	const rightToLeft: boolean =
		(l.bidi.lineLevels.length as int32) > 0 && (l.bidi.lineLevels[li] & 1) == 1;
	const tailLow: float32 = rightToLeft ? left - tail : right;
	const tailHigh: float32 = rightToLeft ? left : right + tail;
	const extraHigh: float32 = tail > 0.0 ? tailHigh : 0.0;
	selectedSpans(flags, indices, xs, advances, start, end, gap, tailLow, extraHigh, out);
	return out;
}

export function lineIsBidi(this l: TextLayout, li: int32): boolean {
	return l.isBidiLine(li);
}

export struct RunSegment {
	run: int32;
	x0: float32;
	right: float32;
}

export function runSegments(this l: TextLayout, li: int32): Vec<RunSegment> {
	let out: Vec<RunSegment> = new Array(0);
	const first: int32 = l.lines[li].firstGlyph;
	const end: int32 = first + l.lines[li].glyphCount;
	if (!l.isBidiLine(li)) {
		let k: int32 = first;
		while (k < end) {
			const run: int32 = l.glyphs[k].run;
			let last: int32 = k;
			while (last + 1 < end && l.glyphs[last + 1].run == run) { last = last + 1; }
			out.push({
				run: run, x0: l.glyphs[k].x, right: l.glyphs[last].x + l.glyphs[last].advance,
			});
			k = last + 1;
		}
		return out;
	}
	let order: Vec<int32> = new Array(0);
	for (let k = first; k < end; k++) { order.push(k); }
	for (let a = 1; a < (order.length as int32); a++) {
		const held: int32 = order[a];
		let b: int32 = a - 1;
		while (b >= 0 && l.glyphs[order[b]].x > l.glyphs[held].x) {
			order[b + 1] = order[b];
			b = b - 1;
		}
		order[b + 1] = held;
	}
	let p: int32 = 0;
	while (p < (order.length as int32)) {
		const run: int32 = l.glyphs[order[p]].run;
		let x0: float32 = l.glyphs[order[p]].x;
		let right: float32 = x0 + l.glyphs[order[p]].advance;
		let q: int32 = p + 1;
		while (q < (order.length as int32) && l.glyphs[order[q]].run == run) {
			const g: LaidGlyph = l.glyphs[order[q]];
			if (g.x < x0) { x0 = g.x; }
			if (g.x + g.advance > right) { right = g.x + g.advance; }
			q = q + 1;
		}
		out.push({ run: run, x0: x0, right: right });
		p = q;
	}
	return out;
}

struct LineEdges {
	starts: Vec<int32>;
	edges: Vec<float32>;
}

function isBidiLine(this l: TextLayout, li: int32): boolean {
	if ((l.bidi.lineLevels.length as int32) == 0 || l.lines[li].glyphCount == 0) { return false; }
	if ((l.bidi.lineLevels[li] & 1) == 1) { return true; }
	for (const level of l.slotLevels(li)) {
		if ((level & 1) == 1) { return true; }
	}
	return false;
}

// The strong caret of every cluster boundary of a line, then of its end: edges[j] is the
// boundary before the cluster that starts at slot starts[j].
function lineEdges(this l: TextLayout, li: int32): LineEdges {
	const first: int32 = l.lines[li].firstGlyph;
	const end: int32 = first + l.lines[li].glyphCount;
	let flags: Vec<boolean> = new Array(0);
	let xs: Vec<float32> = new Array(0);
	let advances: Vec<float32> = new Array(0);
	let starts: Vec<int32> = new Array(0);
	for (let k = first; k < end; k++) {
		flags.push(l.glyphs[k].clusterStart);
		xs.push(l.glyphs[k].x);
		advances.push(l.glyphs[k].advance);
		if (k == first || l.glyphs[k].clusterStart) { starts.push(k); }
	}
	let edges: Vec<float32> = new Array(0);
	clusterEdges(l.slotLevels(li), flags, xs, advances, l.bidi.lineLevels[li], edges);
	return { starts: starts, edges: edges };
}

function clusterEnd(this l: TextLayout, line: LineBox): float32 {
	if (line.glyphCount == 0) { return line.x; }
	let right: float32 = line.x;
	for (let k = line.firstGlyph + line.glyphCount - 1; k >= line.firstGlyph; k--) {
		const edge: float32 = l.glyphs[k].x + l.glyphs[k].advance;
		if (edge > right) { right = edge; }
		if (l.glyphs[k].clusterStart) { break; }
	}
	return right;
}

export function lineBoxAt(
	this l: TextLayout, index: int32, affinity: WrapAffinity = WrapAffinity.Upstream,
): LineBox {
	return l.lines[l.lineOfIndex(index, affinity)];
}

// Where the row left room for the box of a run; null once truncation or maxLines cut it away.
export function boxOfRun(this l: TextLayout, run: int32, box: TextBox): Bounds2D | null {
	for (const g of l.glyphs) {
		if (g.run != run || g.codepoint != OBJECT_REPLACEMENT) { continue; }
		const baseline: float32 = l.lines[g.line].baseline;
		return {
			xMin: g.x, yMin: baseline - box.ascent, xMax: g.x + box.width,
			yMax: baseline + box.descent,
		};
	}
	return null;
}

function lineUnder(this l: TextLayout, y: float32): int32 {
	let li: int32 = 0;
	while (li + 1 < (l.lines.length as int32) && y >= l.lines[li + 1].top) { li = li + 1; }
	return li;
}

export const NO_CHARACTER: int32 = -1;

// GPUI's index_for_position (line_layout.rs:833-855): the character the point is on, where
// indexAt is the caret stop nearest to it.
export function characterAt(this l: TextLayout, x: float32, y: float32): int32 {
	if ((l.lines.length as int32) == 0 || y < 0.0 || y >= l.height) { return NO_CHARACTER; }
	const line: LineBox = l.lines[l.lineUnder(y)];
	const end: int32 = line.firstGlyph + line.glyphCount;
	let found: int32 = NO_CHARACTER;
	let nearest: float32 = Infinity as float32;
	let rowLeft: float32 = Infinity as float32;
	let rowRight: float32 = -Infinity as float32;
	let k: int32 = line.firstGlyph;
	while (k < end) {
		const first: int32 = k;
		let left: float32 = l.glyphs[k].x;
		let right: float32 = left + l.glyphs[k].advance;
		k = k + 1;
		while (k < end && !l.glyphs[k].clusterStart) {
			left = Math.min(left, l.glyphs[k].x);
			right = Math.max(right, l.glyphs[k].x + l.glyphs[k].advance);
			k = k + 1;
		}
		rowLeft = Math.min(rowLeft, left);
		rowRight = Math.max(rowRight, right);
		const apart: float32 = x < left ? left - x : x < right ? -1.0 : x - right;
		if (apart <= nearest) {
			nearest = apart;
			found = l.glyphs[first].index;
		}
	}
	return rowLeft <= x && x < rowRight ? found : NO_CHARACTER;
}

// GPUI's closest_index_for_x on the line under `y`: the grapheme boundary nearest to `x`.
export function indexAt(this l: TextLayout, x: float32, y: float32): int32 {
	if ((l.lines.length as int32) == 0) { return 0; }
	const li: int32 = l.lineUnder(y);
	const line: LineBox = l.lines[li];
	const end: int32 = line.firstGlyph + line.glyphCount;
	if (l.isBidiLine(li)) {
		const edges = l.lineEdges(li);
		const clusters: int32 = edges.starts.length as int32;
		let best: int32 = l.glyphs[edges.starts[0]].index;
		let nearest: float32 = distance(x, edges.edges[0]);
		for (let j = 1; j <= clusters; j++) {
			const apart: float32 = distance(x, edges.edges[j]);
			if (apart <= nearest) {
				nearest = apart;
				best = j < clusters ? l.glyphs[edges.starts[j]].index : line.indexEnd;
			}
		}
		return best;
	}
	for (let k = line.firstGlyph; k < end; k++) {
		if (!l.glyphs[k].clusterStart) { continue; }
		let right: float32 = l.glyphs[k].x + l.glyphs[k].advance;
		let next: int32 = k + 1;
		while (next < end && !l.glyphs[next].clusterStart) {
			right = l.glyphs[next].x + l.glyphs[next].advance;
			next = next + 1;
		}
		if (x < (l.glyphs[k].x + right) * 0.5) { return l.glyphs[k].index; }
	}
	return line.indexEnd;
}

// GPUI's ShapedLine::split_at (line.rs:193-380): one line cut in two at `index` without being
// shaped again; the right half starts at x 0.
export function splitAt(this l: TextLayout, index: int32): [TextLayout, TextLayout] {
	if ((l.lines.length as int32) != 1) {
		console.log(`void2d: splitAt cuts one line, and this layout has ${l.lines.length}`);
		unreachable;
	}
	const line: LineBox = l.lines[0];
	let cut: int32 = line.firstGlyph + line.glyphCount;
	for (let k = line.firstGlyph; k < line.firstGlyph + line.glyphCount; k++) {
		if (l.glyphs[k].index >= index) {
			cut = k;
			break;
		}
	}
	while (cut > line.firstGlyph && cut < line.firstGlyph + line.glyphCount &&
		!l.glyphs[cut].shapeStart) {
		cut = cut - 1;
	}
	let left: Vec<LaidGlyph> = new Array(0);
	let right: Vec<LaidGlyph> = new Array(0);
	const bidi: boolean = (l.bidi.lineLevels.length as int32) > 0;
	const total: int32 = line.firstGlyph + line.glyphCount;
	const origin: float32 = cut < total ? (bidi ? l.bidi.logicalX[cut] : l.glyphs[cut].x) : 0.0;
	for (let k = line.firstGlyph; k < total; k++) {
		if (k < cut) {
			left.push(bidi ? { ...l.glyphs[k], x: l.bidi.logicalX[k] + line.x } : l.glyphs[k]);
		} else {
			const own: float32 = bidi ? l.bidi.logicalX[k] : l.glyphs[k].x;
			right.push({ ...l.glyphs[k], x: own - origin });
		}
	}
	const leftWidth: float32 = lineWidthOf(left, 0);
	const rightWidth: float32 = lineWidthOf(right, 0);
	let leftBidi: LayoutBidi = l.bidi;
	let rightBidi: LayoutBidi = l.bidi;
	if (bidi) {
		const paragraph: int32 = l.bidi.lineLevels[0];
		leftBidi = splitBidi(l.bidi, line.firstGlyph, cut, 0.0);
		rightBidi = splitBidi(l.bidi, cut, total, origin);
		reflectLine(left, 0, leftBidi.levels, leftBidi.resets, paragraph, leftWidth);
		reflectLine(right, 0, rightBidi.levels, rightBidi.resets, paragraph, rightWidth);
	}
	const whole: boolean = cut >= line.firstGlyph + line.glyphCount;
	const leftEnd: int32 = whole ? line.indexEnd : l.glyphs[cut].index;
	const leftByteEnd: int32 = whole ? line.byteEnd : l.glyphs[cut].byteStart;
	const leftLine: LineBox = {
		...line, firstGlyph: 0, glyphCount: left.length as int32, width: leftWidth,
		charEnd: line.charStart + (left.length as int32), indexEnd: leftEnd,
		byteEnd: leftByteEnd,
	};
	const rightLine: LineBox = {
		...line, firstGlyph: 0, glyphCount: right.length as int32, x: 0.0, width: rightWidth,
		charStart: line.charStart + (left.length as int32), indexStart: leftEnd,
		byteStart: leftByteEnd,
	};
	let leftLines: Vec<LineBox> = new Array(0);
	leftLines.push(leftLine);
	let rightLines: Vec<LineBox> = new Array(0);
	rightLines.push(rightLine);
	return [
		{ ...l, glyphs: left, bidi: leftBidi, lines: leftLines, width: leftWidth },
		{ ...l, glyphs: right, bidi: rightBidi, lines: rightLines, width: rightWidth },
	];
}

function splitBidi(whole: LayoutBidi, from: int32, to: int32, origin: float32): LayoutBidi {
	let part: LayoutBidi = {
		levels: new Array(0), resets: new Array(0), logicalX: new Array(0),
		lineLevels: new Array(0),
	};
	part.lineLevels.push(whole.lineLevels[0]);
	for (let k = from; k < to; k++) {
		part.levels.push(whole.levels[k]);
		part.resets.push(whole.resets[k]);
		part.logicalX.push(whole.logicalX[k] - origin);
	}
	return part;
}
