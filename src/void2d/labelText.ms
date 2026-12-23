import {
	AtlasError,
	GlyphAtlas,
	GlyphTile,
	GlyphPage,
	GlyphPageHandle,
	PageKind,
	NO_GLYPH_PAGE,
	GLYPH_PAGE_SIZE,
	quantizeX,
	snapBaseline,
	transientRefusal,
} from "./glyphAtlas";
import {
	Align,
	TextLayout,
	TextStyle,
	TextRun,
	UnderlineStyle,
	LaidGlyph,
	LineBox,
	RunSegment,
	LineOptions,
	LineShapes,
	LineWrap,
	TextError,
	TextErrorKind,
	WrapAffinity,
	describe,
	emptyLineShapes,
	lineIsBidi,
	runSegments,
	selectedExtents,
	xForIndex,
	NO_GLYPH,
	NO_RUN,
	PLAIN_LINES,
	advanceShapeFrame,
	shapeLines,
	textShapingOn,
	wrapLines,
} from "./textLayout";
import {
	ColourGlyph,
	ColourTileBox,
	decorationMetrics,
	faceMetrics,
	glyphAdvance,
	glyphIndex,
	hasColourTables,
	colourTileBox,
	isSpriteFace,
} from "./face";
import { TextDirection } from "./textDirection";
import { DEFAULT_FONT, fontFace, fontResolutionEpoch } from "./font";
import { Transform2D, Color } from "./types";
import { Clip, NO_CLIP } from "./displayList";

when (voidSdfText) {
	import { acquireSdf } from "./glyphAtlas";
	import { SDF_EM } from "./textSdf";
}

when (voidColourEmoji) {
	import { acquireColour, colourBucket, colourKey } from "./glyphAtlas";
}

when (voidTextOutline) {
	import { acquireOutline, COVERAGE_OUTLINE_PER_PX } from "./glyphAtlas";
	import { outlineLane, deviceOutlineWidth } from "./textOutline";
}

when (voidSdfText && voidTextOutline) {
	import { acquireSdfOutline, SDF_OUTLINE_PER_TEXEL } from "./glyphAtlas";
}

export const NO_LABEL_TEXT: int32 = -1;
const MAX_GLYPH_PAGES: int32 = 16;

export enum TextRegime {
	PixelExact,
	Sdf,
	Bitmap,
}

export struct PlacedGlyph {
	tile: int32;
	page: GlyphPage;
	x: float32;
	y: float32;
	w: float32;
	h: float32;
	u0: float32;
	v0: float32;
	u1: float32;
	v1: float32;
	run: int32;
}

export struct PlacedLine {
	wrap: LineWrap;
	stamp: float64;
	top: float32;
	x: float32;
	first: int32;
	count: int32;
	colour: int32;
	emitAt: int32;
	emitCount: int32;
	emitPage: GlyphPage;
}

export const NOT_EMITTED: int32 = -1;

export struct LineEmitKey {
	world: Transform2D;
	col: Color;
	scale: float32;
	shiftX: float32;
	shiftY: float32;
	context: int32;
	serial: int32;
	clip: Clip;
}

export const NO_LINE_EMIT_KEY: LineEmitKey = {
	world: { a: 0.0, b: 0.0, c: 0.0, d: 0.0, tx: 0.0, ty: 0.0 },
	col: { r: 0.0, g: 0.0, b: 0.0, a: 0.0 },
	scale: 0.0,
	shiftX: 0.0,
	shiftY: 0.0,
	context: -1,
	serial: -1,
	clip: NO_CLIP,
};

struct PlacementKey {
	a: float32;
	b: float32;
	c: float32;
	d: float32;
	scale: float32;
	fracX: float32;
	fracY: float32;
	outline: float32;
}

const NO_PLACEMENT_KEY: PlacementKey = {
	a: 0.0, b: 0.0, c: 0.0, d: 0.0, scale: 0.0, fracX: 0.0, fracY: 0.0, outline: 0.0,
};

export enum DecorationKind {
	Background,
	Underline,
	WavyUnderline,
	Strikethrough,
	DoubleUnderline,
	DottedUnderline,
	DashedUnderline,
	Overline,
}

export struct Decoration {
	kind: DecorationKind;
	x: float32;
	y: float32;
	w: float32;
	h: float32;
	color: Color;
	cell: float32;
}

export struct TextHighlight {
	start: int32;
	length: int32;
	color: Color;
}

// What one row shows of a highlight; `highlight` past the last one is the selection. Kept in
// highlight order, then row order.
export struct HighlightSpan {
	highlight: int32;
	row: int32;
	x0: float32;
	x1: float32;
}

export interface LabelText {
	text: string;
	stale: boolean;
	layout: TextLayout;
	style: TextStyle;
	placed: Vec<PlacedGlyph>;
	placedValid: boolean;
	placementRetryable: boolean;
	coverageInSdf: boolean;
	colourGlyphs: int32;
	regime: TextRegime;
	key: PlacementKey;
	refused: int32;
	runs: Vec<TextRun>;
	decorations: Vec<Decoration>;
	lineShapes: LineShapes;
	shapedText: string;
	shapedWithShaping: boolean;
	reshape: boolean;
	direction: TextDirection;
	textRefused: boolean;
	textRefusal: TextError;
	options: LineOptions;
	shapingBreaks: Vec<int32>;
	cellWidths: Vec<uint8>;
	constraintWidths: Vec<uint8>;
	highlights: Vec<TextHighlight>;
	selection: TextHighlight;
	cursorIndex: int32;
	cursorAffinity: WrapAffinity;
	cursorColor: Color;
	cursorBlinkTime: float32;
	blinkClock: float32;
	rowsXMax: float32;
	selectionStale: boolean;
	highlightSpans: Vec<HighlightSpan>;
	cursorX: float32;
	outlineWidth: float32;
	outlineColor: Color;
	placedOutline: Vec<PlacedGlyph>;
	placedLines: Vec<PlacedLine>;
	emitKey: LineEmitKey;
	linesEmitted: boolean;
	emitRunColours: Vec<Color>;
}

export const NO_CURSOR: int32 = -1;
export const CURSOR_WIDTH: float32 = 2.0;
export const CURSOR_BLINK_TIME: float32 = 0.5;

export const glyphAtlas: GlyphAtlas = GlyphAtlas.create(GLYPH_PAGE_SIZE, MAX_GLYPH_PAGES);
export let labelTexts: Vec<LabelText> = [];
let freeLabelTexts: Vec<int32> = [];
let refusedGlyphs: int32 = 0;
let refusalReports: int32 = 0;
let previousPlaced: Vec<PlacedGlyph> = [];
let previousLines: Vec<PlacedLine> = [];
const NOT_KEPT: int32 = -1;

export function firstGlyphPageHandle(): GlyphPageHandle {
	return glyphAtlas.ensurePage();
}

export function glyphPageHandle(page: GlyphPage): GlyphPageHandle {
	return glyphAtlas.pageHandle(page);
}

export function glyphPageKind(page: GlyphPage): PageKind {
	return glyphAtlas.pageKind(page);
}

export function beginGlyphFrame(frame: int32): void {
	glyphAtlas.beginFrame(frame);
	advanceShapeFrame(frame);
}

export function markGlyphPageDrawn(page: GlyphPage): void {
	glyphAtlas.markDrawn(page);
}

export function glyphRasterizations(): int32 {
	return glyphAtlas.rasterizations;
}

export function glyphRefusals(): int32 {
	return refusedGlyphs;
}

export function glyphRefusalReports(): int32 {
	return refusalReports;
}

function emptyLayout(): TextLayout {
	return {
		glyphs: new Array(0),
		bidi: {
			levels: new Array(0), resets: new Array(0), logicalX: new Array(0),
			lineLevels: new Array(0),
		},
		lines: new Array(0),
		ascent: 0.0,
		descent: 0.0,
		lineHeight: 0.0,
		width: 0.0,
		height: 0.0,
		decoration: {
			underlineTop: 0.0,
			underlineThickness: 0.0,
			strikethroughTop: 0.0,
			strikethroughThickness: 0.0,
		},
	};
}

export function allocateLabelText(): int32 {
	const style: TextStyle = {
		font: DEFAULT_FONT,
		size: 0.0,
		letterSpacing: 0.0,
		lineSpacing: 0.0,
		maxWidth: 0.0,
		align: Align.Left,
	};
	const entry: LabelText = {
		text: "",
		stale: true,
		layout: emptyLayout(),
		style: style,
		placed: new Array(0),
		placedValid: false,
		placementRetryable: false,
		coverageInSdf: false,
		colourGlyphs: 0,
		regime: TextRegime.Bitmap,
		key: NO_PLACEMENT_KEY,
		refused: 0,
		runs: new Array(0),
		decorations: new Array(0),
		lineShapes: emptyLineShapes(style),
		shapedText: "",
		shapedWithShaping: false,
		reshape: true,
		direction: TextDirection.Auto,
		textRefused: false,
		textRefusal: { kind: TextErrorKind.ArabicNeedsShaper, index: 0 },
		options: PLAIN_LINES,
		shapingBreaks: new Array(0),
		cellWidths: new Array(0),
		constraintWidths: new Array(0),
		highlights: new Array(0),
		selection: { start: 0, length: 0, color: { r: 0.0, g: 0.0, b: 0.0, a: 0.0 } },
		cursorIndex: NO_CURSOR,
		cursorAffinity: WrapAffinity.Upstream,
		cursorColor: { r: 0.0, g: 0.0, b: 0.0, a: 0.0 },
		cursorBlinkTime: CURSOR_BLINK_TIME,
		blinkClock: 0.0,
		rowsXMax: 0.0,
		selectionStale: true,
		highlightSpans: new Array(0),
		cursorX: 0.0,
		outlineWidth: 0.0,
		outlineColor: { r: 0.0, g: 0.0, b: 0.0, a: 0.0 },
		placedOutline: new Array(0),
		placedLines: new Array(0),
		emitKey: NO_LINE_EMIT_KEY,
		linesEmitted: false,
		emitRunColours: new Array(0),
	};
	if ((freeLabelTexts.length as int32) > 0) {
		const index: int32 = freeLabelTexts.pop();
		labelTexts[index] = entry;
		return index;
	}
	labelTexts.push(entry);
	return (labelTexts.length as int32) - 1;
}

function releasePlacement(entry: LabelText): void {
	for (const p of entry.placed) { glyphAtlas.release(p.tile); }
	for (const p of entry.placedOutline) { glyphAtlas.release(p.tile); }
	entry.placed.length = 0;
	entry.placedOutline.length = 0;
	entry.placedLines.length = 0;
	entry.placedValid = false;
	entry.placementRetryable = false;
}

export function releaseLabelGlyphs(index: int32): void {
	releasePlacement(labelTexts[index]);
}

export function releaseLabelText(index: int32): void {
	releasePlacement(labelTexts[index]);
	labelTexts[index].layout = emptyLayout();
	labelTexts[index].lineShapes = emptyLineShapes(labelTexts[index].style);
	freeLabelTexts.push(index);
}

// A font that arrived since the text was shaped may draw it with another face, so it is laid out
// again, as Flutter's paragraphs are (systemFontsDidChange, rendering/paragraph.dart:881).
export function fontsChanged(this entry: LabelText): boolean {
	return entry.lineShapes.fontEpoch != fontResolutionEpoch();
}

function shapeStale(entry: LabelText, text: string, style: TextStyle): boolean {
	const shapedWith: TextStyle = entry.lineShapes.style;
	return entry.reshape || entry.fontsChanged() || (entry.lineShapes.lines.length as int32) == 0 ||
		!text.equals(entry.shapedText) ||
		entry.shapedWithShaping != textShapingOn() || style.font != shapedWith.font ||
		style.size != shapedWith.size || style.letterSpacing != shapedWith.letterSpacing;
}

// A width, alignment or line-option change wraps the shaped text again; only a change to what
// is shaped looks glyphs up (T1 "a width change lays out no glyph again").
export function shapeLabel(index: int32, text: string, style: TextStyle): void {
	const entry: LabelText = labelTexts[index];
	entry.placedValid = false;
	if (shapeStale(entry, text, style)) {
		const shaped = shapeLines(
			text, style, entry.runs, entry.shapingBreaks, entry.direction, entry.lineShapes,
		);
		entry.shapedText = text;
		entry.shapedWithShaping = textShapingOn();
		entry.reshape = false;
		entry.textRefused = !shaped.ok;
		if (!shaped.ok) {
			entry.textRefusal = shaped.error;
			console.log(`void2d: label text is not drawn: ${shaped.error.describe()}`);
			const noRuns: Vec<TextRun> = new Array(0);
			const noBreaks: Vec<int32> = new Array(0);
			entry.lineShapes = emptyLineShapes(style);
			const empty = shapeLines("", style, noRuns, noBreaks, entry.direction, entry.lineShapes);
			if (!empty.ok) {
				console.log(`void2d: the empty text was refused: ${empty.error.describe()}`);
				unreachable;
			}
		}
	}
	entry.style = style;
	entry.selectionStale = true;
	wrapLines(
		entry.lineShapes, style, entry.options, entry.cellWidths, entry.constraintWidths, entry.layout,
	);
	entry.decorations = entry.runDecorations();
}

function decorated(runs: Readonly<Span<TextRun>>): boolean {
	for (const run of runs) {
		if (run.background.a > 0.0 || run.underline.a > 0.0 || run.strikethrough.a > 0.0 ||
			run.overline.a > 0.0) {
			return true;
		}
	}
	return false;
}

// GPUI's segments (line.rs:790-937): one per run per line; the backgrounds fill the line box,
// underline and strikethrough sit where the run's face puts them. A dotted or dashed underline
// repeats per cell as Ghostty's sprites do (font/sprite/draw/special.zig:15-140), the grid's
// cell, or else the run's `0` advance as CSS's `ch`.
function runDecorations(this entry: LabelText): Vec<Decoration> {
	let out: Vec<Decoration> = new Array(0);
	if (!decorated(entry.runs)) { return out; }
	for (let li = 0; li < (entry.layout.lines.length as int32); li++) {
		const segments: Vec<RunSegment> = entry.layout.runSegments(li);
		const line: LineBox = entry.layout.lines[li];
		entry.lineDecorations(line, segments, DecorationKind.Background, out);
		entry.lineDecorations(line, segments, DecorationKind.Underline, out);
		entry.lineDecorations(line, segments, DecorationKind.Strikethrough, out);
		entry.lineDecorations(line, segments, DecorationKind.Overline, out);
	}
	return out;
}

function underlineKind(run: TextRun): DecorationKind {
	return match (run.underlineStyle) {
		UnderlineStyle.Solid => DecorationKind.Underline,
		UnderlineStyle.Double => DecorationKind.DoubleUnderline,
		UnderlineStyle.Dotted => DecorationKind.DottedUnderline,
		UnderlineStyle.Dashed => DecorationKind.DashedUnderline,
		UnderlineStyle.Wavy => DecorationKind.WavyUnderline,
	};
}

function cellOf(face: int32, size: float32, gridCell: float32): float32 {
	if (gridCell > 0.0) { return gridCell; }
	return glyphAdvance(face, glyphIndex(face, "0".code), size);
}

function slotColor(run: TextRun, slot: DecorationKind): Color {
	return match (slot) {
		DecorationKind.Background => run.background,
		DecorationKind.Underline => run.underline,
		DecorationKind.Overline => run.overline,
		DecorationKind.Strikethrough => run.strikethrough,
		_ => {
			console.log(`void2d: no run colour for decoration slot ${slot}`);
			unreachable;
		},
	};
}

function lineDecorations(
	this entry: LabelText,
	line: LineBox,
	segments: Readonly<Span<RunSegment>>,
	slot: DecorationKind,
	ref out: Vec<Decoration>,
): void {
	const gridCell: float32 = entry.options.forceWidth;
	let open: boolean = false;
	let openKind: DecorationKind = slot;
	let openX: float32 = 0.0;
	let openRight: float32 = 0.0;
	let openY: float32 = 0.0;
	let openH: float32 = 0.0;
	let openCell: float32 = 0.0;
	let openColor: Color = { r: 0.0, g: 0.0, b: 0.0, a: 0.0 };
	for (const segment of segments) {
		const run: int32 = segment.run;
		const x0: float32 = segment.x0;
		const right: float32 = segment.right;
		let color: Color = { r: 0.0, g: 0.0, b: 0.0, a: 0.0 };
		let kind: DecorationKind = slot;
		let y: float32 = line.top;
		let h: float32 = line.height;
		let cell: float32 = 0.0;
		if (run != NO_RUN) {
			color = slotColor(entry.runs[run], slot);
		}
		if (color.a > 0.0 && slot != DecorationKind.Background) {
			const style: TextRun = entry.runs[run];
			const face: int32 = fontFace(style.font);
			const size: float32 = style.size > 0.0 ? style.size : entry.style.size;
			const deco = decorationMetrics(face, size);
			if (slot == DecorationKind.Underline) {
				kind = underlineKind(style);
				y = line.baseline + deco.underlineTop;
				h = deco.underlineThickness;
				if (kind == DecorationKind.DoubleUnderline) {
					y = y - h;
					h = h * 3.0;
				}
				if (kind == DecorationKind.DottedUnderline || kind == DecorationKind.DashedUnderline) {
					cell = cellOf(face, size, gridCell);
				}
			} else if (slot == DecorationKind.Overline) {
				y = line.baseline - faceMetrics(face, size).ascent;
				h = deco.underlineThickness;
			} else {
				y = line.baseline + deco.strikethroughTop;
				h = deco.strikethroughThickness;
			}
		}
		const same: boolean = open && color.a > 0.0 && kind == openKind && y == openY &&
			h == openH && cell == openCell && color.r == openColor.r && color.g == openColor.g &&
			color.b == openColor.b && color.a == openColor.a;
		if (same) {
			openRight = right;
			continue;
		}
		if (open) {
			out.push({
				kind: openKind, x: openX, y: openY, w: openRight - openX, h: openH,
				color: openColor, cell: openCell,
			});
		}
		open = color.a > 0.0;
		openKind = kind;
		openX = x0;
		openRight = right;
		openY = y;
		openH = h;
		openCell = cell;
		openColor = color;
	}
	if (open) {
		out.push({
			kind: openKind, x: openX, y: openY, w: openRight - openX, h: openH, color: openColor,
			cell: openCell,
		});
	}
}

function shapesAlike(stored: Readonly<Span<TextRun>>, runs: Readonly<Span<TextRun>>): boolean {
	if (stored.length != runs.length) { return false; }
	for (let r: int32 = 0; r < (runs.length as int32); r++) {
		if (stored[r].len != runs[r].len || stored[r].font != runs[r].font ||
			stored[r].size != runs[r].size || stored[r].box != runs[r].box) {
			return false;
		}
	}
	return true;
}

function decorationsDiffer(stored: Readonly<Span<TextRun>>, runs: Readonly<Span<TextRun>>): boolean {
	for (let r: int32 = 0; r < (runs.length as int32); r++) {
		if (stored[r].background != runs[r].background || stored[r].underline != runs[r].underline ||
			stored[r].underlineStyle != runs[r].underlineStyle ||
			stored[r].strikethrough != runs[r].strikethrough ||
			stored[r].overline != runs[r].overline) {
			return true;
		}
	}
	return false;
}

export function setLabelRuns(index: int32, runs: Readonly<Span<TextRun>>): boolean {
	const entry: LabelText = labelTexts[index];
	if (entry.reshape || !shapesAlike(entry.runs, runs)) {
		let kept: Vec<TextRun> = new Array(0);
		for (const run of runs) { kept.push(run); }
		entry.runs = kept;
		entry.reshape = true;
		return true;
	}
	const redecorates: boolean = decorationsDiffer(entry.runs, runs);
	for (let r: int32 = 0; r < (runs.length as int32); r++) { entry.runs[r] = runs[r]; }
	if (redecorates) {
		entry.decorations = entry.runDecorations();
	}
	return false;
}

export function setLabelShapingBreaks(index: int32, breaks: Readonly<Span<int32>>): void {
	let kept: Vec<int32> = new Array(0);
	for (const at of breaks) { kept.push(at); }
	labelTexts[index].shapingBreaks = kept;
	labelTexts[index].reshape = true;
}

export function setLabelCellWidths(index: int32, widths: Readonly<Span<uint8>>): void {
	let kept: Vec<uint8> = new Array(0);
	for (const width of widths) { kept.push(width); }
	labelTexts[index].cellWidths = kept;
}

export function setLabelConstraintWidths(index: int32, widths: Readonly<Span<uint8>>): void {
	let kept: Vec<uint8> = new Array(0);
	for (const width of widths) { kept.push(width); }
	labelTexts[index].constraintWidths = kept;
}

export function setLabelDirection(index: int32, direction: TextDirection): void {
	labelTexts[index].direction = direction;
	labelTexts[index].reshape = true;
}

export function labelDirection(index: int32): TextDirection {
	return labelTexts[index].direction;
}

export function labelRefusal(index: int32): Result<void, TextError> {
	if (labelTexts[index].textRefused) { return Result.err(labelTexts[index].textRefusal); }
	return Result.ok(null);
}

export function setLabelOutline(index: int32, width: float32, color: Color): void {
	when (voidTextOutline) {
		const entry: LabelText = labelTexts[index];
		entry.outlineWidth = width;
		entry.outlineColor = color;
	} else {
		if (width > 0.0) {
			console.log(
				"void2d text outline: setOutline needs the outline module; " +
				"build with -d:voidTextOutline",
			);
			unreachable;
		}
	}
}

export function setLabelLines(index: int32, options: LineOptions): void {
	labelTexts[index].options = options;
}

export function labelLines(index: int32): LineOptions {
	return labelTexts[index].options;
}

export function setLabelSelection(index: int32, start: int32, length: int32, color: Color): void {
	labelTexts[index].selection = { start: start, length: length, color: color };
	labelTexts[index].selectionStale = true;
}

export function setLabelHighlights(index: int32, highlights: Readonly<Span<TextHighlight>>): void {
	labelTexts[index].highlights = [...highlights];
	labelTexts[index].selectionStale = true;
}

// Whether the label draws a highlight or a selection.
export function highlighted(this entry: LabelText): boolean {
	return entry.selection.length > 0 || (entry.highlights.length as int32) > 0;
}

export function highlightColor(this entry: LabelText, highlight: int32): Color {
	return highlight < (entry.highlights.length as int32)
		? entry.highlights[highlight].color
		: entry.selection.color;
}

export const EMPTY_ROW_WIDTH: float32 = 4.0;
const SPAN_GAP: float32 = 2.0;

export function rowEnd(this layout: TextLayout, li: int32): float32 {
	const line: LineBox = layout.lines[li];
	if (line.glyphCount == 0) { return line.x; }
	let right: float32 = line.x;
	if (layout.lineIsBidi(li)) {
		for (let k = line.firstGlyph; k < line.firstGlyph + line.glyphCount; k++) {
			const edge: float32 = layout.glyphs[k].x + layout.glyphs[k].advance;
			if (edge > right) { right = edge; }
		}
		return right;
	}
	for (let k = line.firstGlyph + line.glyphCount - 1; k >= line.firstGlyph; k--) {
		const edge: float32 = layout.glyphs[k].x + layout.glyphs[k].advance;
		if (edge > right) { right = edge; }
		if (layout.glyphs[k].clusterStart) { break; }
	}
	return right;
}

function xOnRow(this layout: TextLayout, li: int32, index: int32): float32 {
	const line: LineBox = layout.lines[li];
	const end: int32 = line.firstGlyph + line.glyphCount;
	for (let k = line.firstGlyph; k < end; k++) {
		if (layout.glyphs[k].index >= index) { return layout.glyphs[k].x; }
	}
	return layout.rowEnd(li);
}

function rowSpans(
	entry: LabelText, li: int32, start: int32, end: int32, highlight: int32,
	ref out: Vec<HighlightSpan>,
): void {
	const count: int32 = entry.layout.lines.length as int32;
	const line: LineBox = entry.layout.lines[li];
	const owned: int32 = li + 1 < count ? entry.layout.lines[li + 1].indexStart : line.indexEnd;
	if (end <= line.indexStart || start >= owned) { return; }
	const tails: boolean = end > line.indexEnd && owned > line.indexEnd;
	if (entry.layout.lineIsBidi(li)) {
		const gap: float32 = entry.style.letterSpacing + SPAN_GAP;
		const tail: float32 = tails ? EMPTY_ROW_WIDTH : 0.0;
		const edges = entry.layout.selectedExtents(li, start, end, gap, tail);
		for (let k: int32 = 0; k + 1 < (edges.length as int32); k += 2) {
			out.push({ highlight: highlight, row: li, x0: edges[k], x1: edges[k + 1] });
		}
		return;
	}
	const lineEnd: float32 = entry.layout.rowEnd(li);
	const x0: float32 = start <= line.indexStart ? line.x : entry.layout.xOnRow(li, start);
	let x1: float32 = end >= line.indexEnd ? lineEnd : entry.layout.xOnRow(li, end);
	if (tails) { x1 = x1 + EMPTY_ROW_WIDTH; }
	if (x1 > x0) { out.push({ highlight: highlight, row: li, x0: x0, x1: x1 }); }
}

function firstRowPast(layout: TextLayout, index: int32): int32 {
	let lo: int32 = 0;
	let hi: int32 = layout.lines.length as int32;
	while (lo < hi) {
		const mid: int32 = (lo + hi) >> 1;
		if (layout.lines[mid].indexStart <= index) { lo = mid + 1; } else { hi = mid; }
	}
	return lo;
}

function spansOf(
	entry: LabelText, range: TextHighlight, highlight: int32, ref out: Vec<HighlightSpan>,
): void {
	if (range.length <= 0) { return; }
	const end: int32 = range.start + range.length;
	const past: int32 = firstRowPast(entry.layout, end - 1);
	for (let li: int32 = Math.max(0, firstRowPast(entry.layout, range.start) - 1); li < past; li++) {
		rowSpans(entry, li, range.start, end, highlight, out);
	}
}

export function refreshSelection(entry: LabelText): void {
	if (!entry.selectionStale) { return; }
	entry.selectionStale = false;
	const rows: int32 = entry.layout.lines.length as int32;
	const count: int32 = entry.highlights.length as int32;
	let spans: Vec<HighlightSpan> = new Array(0);
	for (let h: int32 = 0; h < count; h++) { spansOf(entry, entry.highlights[h], h, spans); }
	spansOf(entry, entry.selection, count, spans);
	entry.highlightSpans = spans;
	entry.cursorX = entry.cursorIndex == NO_CURSOR || rows == 0
		? 0.0
		: entry.layout.xForIndex(entry.cursorIndex, entry.cursorAffinity);
}

export function setLabelCursor(
	index: int32, at: int32, color: Color, affinity: WrapAffinity,
): void {
	labelTexts[index].cursorIndex = at;
	labelTexts[index].cursorAffinity = affinity;
	labelTexts[index].cursorColor = color;
	labelTexts[index].blinkClock = 0.0;
	labelTexts[index].selectionStale = true;
}

export function setLabelBlinkTime(index: int32, seconds: float32): void {
	labelTexts[index].cursorBlinkTime = seconds;
	labelTexts[index].blinkClock = 0.0;
}

export function advanceBlink(index: int32, dt: float32): void {
	labelTexts[index].blinkClock = labelTexts[index].blinkClock + dt;
}

// h2d's TextInput blink (h2d/TextInput.hx `cursorBlinkTime`): on for one period, off for the next.
export function cursorShown(entry: LabelText): boolean {
	if (entry.cursorIndex == NO_CURSOR) { return false; }
	if (entry.cursorBlinkTime <= 0.0) { return true; }
	return blinkPeriods(entry.blinkClock, entry.cursorBlinkTime) % 2 == 0;
}

function blinkPeriods(clock: float32, period: float32): int32 {
	return Math.floor(clock / period) as int32;
}

// Seconds of advanceBlink after which cursorShown flips; Infinity for a caret that does not blink.
export function blinkDueSeconds(entry: LabelText): float32 {
	if (entry.cursorIndex == NO_CURSOR || entry.cursorBlinkTime <= 0.0) { return Infinity as float32; }
	const clock: float32 = entry.blinkClock;
	const period: float32 = entry.cursorBlinkTime;
	const now: int32 = blinkPeriods(clock, period);
	let due: float32 = (((now + 1) as float64) * (period as float64) - (clock as float64)) as float32;
	let nudge: float32 = (clock + due) * 0.0000001;
	for (let k: int32 = 0; blinkPeriods(clock + due, period) == now; k++) {
		if (k == 64) {
			console.log(`void2d: a caret at ${clock} s of a ${period} s blink never flips`);
			unreachable;
		}
		due = due + nudge;
		nudge = nudge * 2.0;
	}
	return due;
}

export function isPixelExact(world: Transform2D): boolean {
	return world.b == 0.0 && world.c == 0.0 && world.a == world.d && world.a > 0.0;
}

let sdfRegime: boolean = false;
const IDENTITY_NOISE: float32 = 0.00001;

export function setSdfRegime(on: boolean): void {
	when (voidSdfText) {
		sdfRegime = on;
	} else {
		if (on) {
			console.log("void2d: the SDF text regime was asked for without -d:voidSdfText");
			unreachable;
		}
	}
}

export function translationOnly(world: Transform2D): boolean {
	return Math.abs(world.a - 1.0) < IDENTITY_NOISE && Math.abs(world.d - 1.0) < IDENTITY_NOISE &&
		Math.abs(world.b) < IDENTITY_NOISE && Math.abs(world.c) < IDENTITY_NOISE;
}

export function regimeOf(world: Transform2D): TextRegime {
	when (voidSdfText) {
		if (sdfRegime) {
			return translationOnly(world) ? TextRegime.PixelExact : TextRegime.Sdf;
		}
	}
	return isPixelExact(world) ? TextRegime.PixelExact : TextRegime.Bitmap;
}

function fraction(value: float32): float32 {
	return value - (Math.floor(value) as float32);
}

function placementKey(
	world: Transform2D,
	scale: float32,
	regime: TextRegime,
	outline: float32,
): PlacementKey {
	const exact: boolean = regime == TextRegime.PixelExact;
	return {
		a: world.a,
		b: world.b,
		c: world.c,
		d: world.d,
		scale: scale,
		fracX: exact ? fraction(world.tx * scale) : 0.0,
		fracY: exact ? fraction(world.ty * scale) : 0.0,
		outline: outline,
	};
}

function sameKey(a: PlacementKey, b: PlacementKey): boolean {
	return a.a == b.a && a.b == b.b && a.c == b.c && a.d == b.d && a.scale == b.scale &&
		a.fracX == b.fracX && a.fracY == b.fracY && a.outline == b.outline;
}

// Early exits, not one struct compare: this runs for every label on every frame.
function placementCurrent(entry: LabelText, world: Transform2D, scale: float32): boolean {
	if (!entry.placedValid) { return false; }
	if (entry.key.outline != outlineWidthOf(entry)) { return false; }
	const regime: TextRegime = regimeOf(world);
	if (entry.regime != regime) { return false; }
	if (regime == TextRegime.Sdf && !entry.coverageInSdf) { return true; }
	if (entry.key.scale != scale) { return false; }
	if (entry.key.a != world.a || entry.key.b != world.b) { return false; }
	if (entry.key.c != world.c || entry.key.d != world.d) { return false; }
	if (regime != TextRegime.PixelExact) { return true; }
	return entry.key.fracX == fraction(world.tx * scale) &&
		entry.key.fracY == fraction(world.ty * scale);
}

export function uvRect(this t: GlyphTile): [float32, float32, float32, float32] {
	const size: float32 = GLYPH_PAGE_SIZE as float32;
	return [
		(t.x as float32) / size,
		(t.y as float32) / size,
		((t.x + t.width) as float32) / size,
		((t.y + t.height) as float32) / size,
	];
}

function placedGlyph(
	g: LaidGlyph,
	tileIndex: int32,
	t: GlyphTile,
	baseline: float32,
	devicePerLocal: float32,
	pixelExact: boolean,
	whole: int32,
	baselineDevice: int32,
): PlacedGlyph {
	const [u0, v0, u1, v1] = t.uvRect();
	const w: float32 = t.width as float32;
	const h: float32 = t.height as float32;
	if (pixelExact) {
		return {
			tile: tileIndex, page: t.page,
			x: (whole + t.left) as float32, y: (baselineDevice + t.top) as float32,
			w: w, h: h, u0: u0, v0: v0, u1: u1, v1: v1, run: g.run,
		};
	}
	return {
		tile: tileIndex, page: t.page,
		x: g.x + g.offsetX + (t.left as float32) / devicePerLocal,
		y: baseline + g.offsetY + (t.top as float32) / devicePerLocal,
		w: w / devicePerLocal, h: h / devicePerLocal,
		u0: u0, v0: v0, u1: u1, v1: v1, run: g.run,
	};
}

when (voidSdfText) {
	function sdfPlacedGlyph(g: LaidGlyph, baseline: float32): Result<PlacedGlyph, AtlasError> {
		const acquired = glyphAtlas.acquireSdf(g.face, g.glyph);
		if (!acquired.ok) { return Result.err(acquired.error); }
		const t: GlyphTile = glyphAtlas.tile(acquired.value);
		const [u0, v0, u1, v1] = t.uvRect();
		const k: float32 = g.size / SDF_EM;
		return Result.ok({
			tile: acquired.value, page: t.page,
			x: g.x + g.offsetX + (t.left as float32) * k,
			y: baseline + g.offsetY + (t.top as float32) * k,
			w: (t.width as float32) * k, h: (t.height as float32) * k,
			u0: u0, v0: v0, u1: u1, v1: v1, run: g.run,
		});
	}
} else {
	function sdfPlacedGlyph(g: LaidGlyph, baseline: float32): Result<PlacedGlyph, AtlasError> {
		console.log("void2d: a label chose the SDF text regime in a build without -d:voidSdfText");
		unreachable;
	}
}

when (voidTextOutline) {
	function outlineWidthOf(entry: LabelText): float32 {
		return entry.outlineColor.a > 0.0 && entry.outlineWidth > 0.0 ? entry.outlineWidth : 0.0;
	}

	function outlineLaneFor(
		widthLocal: float32,
		devicePerLocal: float32,
		pixelExact: boolean,
	): Result<int32, AtlasError> {
		return outlineLane(
			deviceOutlineWidth(widthLocal, devicePerLocal, pixelExact), COVERAGE_OUTLINE_PER_PX,
		);
	}

	function outlinePlacedGlyph(
		g: LaidGlyph,
		baseline: float32,
		devicePerLocal: float32,
		pixelExact: boolean,
		lane: int32,
		variant: int32,
		whole: int32,
		baselineDevice: int32,
	): Result<PlacedGlyph, AtlasError> {
		const acquired = glyphAtlas.acquireOutline({
			kind: PageKind.Coverage,
			face: g.face, glyph: g.glyph, sizePx: g.size * devicePerLocal, variant: variant,
			outline: lane,
		});
		if (!acquired.ok) { return Result.err(acquired.error); }
		return Result.ok(placedGlyph(
			g, acquired.value, glyphAtlas.tile(acquired.value), baseline, devicePerLocal,
			pixelExact, whole, baselineDevice,
		));
	}
} else {
	function outlineWidthOf(entry: LabelText): float32 {
		return 0.0;
	}

	function outlineLaneFor(
		widthLocal: float32,
		devicePerLocal: float32,
		pixelExact: boolean,
	): Result<int32, AtlasError> {
		return Result.ok(0);
	}

	function outlinePlacedGlyph(
		g: LaidGlyph,
		baseline: float32,
		devicePerLocal: float32,
		pixelExact: boolean,
		lane: int32,
		variant: int32,
		whole: int32,
		baselineDevice: int32,
	): Result<PlacedGlyph, AtlasError> {
		console.log(
			"void2d text outline: a label placed an outline in a build without -d:voidTextOutline",
		);
		unreachable;
	}
}

when (voidSdfText && voidTextOutline) {
	function sdfOutlinePlacedGlyph(
		g: LaidGlyph,
		baseline: float32,
		widthLocal: float32,
	): Result<PlacedGlyph, AtlasError> {
		const lane = outlineLane(widthLocal * SDF_EM / g.size, SDF_OUTLINE_PER_TEXEL);
		if (!lane.ok) { return Result.err(lane.error); }
		const acquired = glyphAtlas.acquireSdfOutline(g.face, g.glyph, lane.value);
		if (!acquired.ok) { return Result.err(acquired.error); }
		const t: GlyphTile = glyphAtlas.tile(acquired.value);
		const [u0, v0, u1, v1] = t.uvRect();
		const k: float32 = g.size / SDF_EM;
		return Result.ok({
			tile: acquired.value, page: t.page,
			x: g.x + g.offsetX + (t.left as float32) * k,
			y: baseline + g.offsetY + (t.top as float32) * k,
			w: (t.width as float32) * k, h: (t.height as float32) * k,
			u0: u0, v0: v0, u1: u1, v1: v1, run: g.run,
		});
	}
} else {
	function sdfOutlinePlacedGlyph(
		g: LaidGlyph,
		baseline: float32,
		widthLocal: float32,
	): Result<PlacedGlyph, AtlasError> {
		console.log(
			"void2d text outline: a label chose the SDF outline without SDF text and outline both",
		);
		unreachable;
	}
}

when (voidColourEmoji) {
	function mayDrawColour(face: int32): boolean {
		return hasColourTables(face);
	}

	function colourTileSize(sizePx: float32, bucketed: boolean): float32 {
		return bucketed ? colourBucket(sizePx) : sizePx;
	}

	function colourBoxOf(g: LaidGlyph, tileSize: float32): ColourTileBox {
		return colourTileBox(g.face, g.glyph, tileSize);
	}

	function colourPlacedGlyph(
		g: LaidGlyph,
		box: ColourTileBox,
		tileSize: float32,
		sizePx: float32,
		baseline: float32,
		devicePerLocal: float32,
		pixelExact: boolean,
		fracX: float32,
		fracY: float32,
	): Result<PlacedGlyph, AtlasError> {
		const acquired = glyphAtlas.acquireColour(
			colourKey(g.face, g.glyph, tileSize),
			box.right - box.left, box.bottom - box.top, box.left, box.top,
		);
		if (!acquired.ok) { return Result.err(acquired.error); }
		const t: GlyphTile = glyphAtlas.tile(acquired.value);
		if (!pixelExact) {
			return Result.ok(placedGlyph(
				g, acquired.value, t, baseline, tileSize / g.size, false, 0, 0,
			));
		}
		const k: float32 = sizePx / tileSize;
		const [u0, v0, u1, v1] = t.uvRect();
		return Result.ok({
			tile: acquired.value, page: t.page,
			x: (snapBaseline(fracX + (g.x + g.offsetX) * devicePerLocal) as float32) +
				(t.left as float32) * k,
			y: (snapBaseline(fracY + (baseline + g.offsetY) * devicePerLocal) as float32) +
				(t.top as float32) * k,
			w: (t.width as float32) * k, h: (t.height as float32) * k,
			u0: u0, v0: v0, u1: u1, v1: v1, run: g.run,
		});
	}
} else {
	function mayDrawColour(face: int32): boolean {
		return false;
	}

	function colourTileSize(sizePx: float32, bucketed: boolean): float32 {
		return sizePx;
	}

	function colourBoxOf(g: LaidGlyph, tileSize: float32): ColourTileBox {
		return { left: 0, top: 0, right: 0, bottom: 0, glyph: ColourGlyph.Absent, ppem: 0 };
	}

	function colourPlacedGlyph(
		g: LaidGlyph,
		box: ColourTileBox,
		tileSize: float32,
		sizePx: float32,
		baseline: float32,
		devicePerLocal: float32,
		pixelExact: boolean,
		fracX: float32,
		fracY: float32,
	): Result<PlacedGlyph, AtlasError> {
		console.log("void2d: a label placed a colour glyph in a build without -d:voidColourEmoji");
		unreachable;
	}
}

function sameWriting(this entry: LabelText, li: int32): boolean {
	return entry.placedLines[li].stamp == entry.lineShapes.written[li].stamp;
}

function setPlacedLine(this entry: LabelText, li: int32, line: PlacedLine): void {
	if (li < (entry.placedLines.length as int32)) {
		entry.placedLines[li] = line;
	} else {
		entry.placedLines.push(line);
	}
}

// The glyphs placed past `keptEnd` replace [oldStart, oldEnd); the lines from `below` on keep theirs.
function moveIntoPlace(
	this entry: LabelText, oldStart: int32, oldEnd: int32, keptEnd: int32, below: int32,
): void {
	const added: int32 = (entry.placed.length as int32) - keptEnd;
	const moved: int32 = added - (oldEnd - oldStart);
	if (moved == 0) {
		for (let k: int32 = 0; k < added; k++) { entry.placed[oldStart + k] = entry.placed[keptEnd + k]; }
		entry.placed.shrink(keptEnd);
		return;
	}
	previousPlaced.length = 0;
	for (let k: int32 = keptEnd; k < keptEnd + added; k++) { previousPlaced.push(entry.placed[k]); }
	for (let k: int32 = oldEnd; k < keptEnd; k++) { previousPlaced.push(entry.placed[k]); }
	entry.placed.shrink(oldStart);
	for (const p of previousPlaced) { entry.placed.push(p); }
	for (let li: int32 = below; li < (entry.placedLines.length as int32); li++) {
		entry.placedLines[li].first = entry.placedLines[li].first + moved;
	}
}

export function placeLabel(index: int32, world: Transform2D, scale: float32): LabelText {
	const entry: LabelText = labelTexts[index];
	if (placementCurrent(entry, world, scale)) { return entry; }
	const regime: TextRegime = regimeOf(world);
	const pixelExact: boolean = regime == TextRegime.PixelExact;
	const linear: float32 = pixelExact
		? world.a
		: Math.sqrt(Math.abs(world.a * world.d - world.b * world.c)) as float32;
	const devicePerLocal: float32 = linear * scale;
	const fracX: float32 = fraction(world.tx * scale);
	const fracY: float32 = fraction(world.ty * scale);
	let refused: int32 = 0;
	let retryable: boolean = false;
	let refusal: string = "";
	const outlineWidth: float32 = outlineWidthOf(entry);
	let outlineLaneValue: int32 = 0;
	let outlineLaneChecked: boolean = false;
	let coverageInSdf: boolean = false;
	let colourGlyphs: int32 = 0;
	const bucketed: boolean = !translationOnly(world);
	const key: PlacementKey = placementKey(world, scale, regime, outlineWidth);
	const keeps: boolean = entry.refused == 0 && regime != TextRegime.Sdf && outlineWidth == 0.0 &&
		entry.regime == regime && sameKey(entry.key, key) && (entry.placedLines.length as int32) > 0;
	const shapes: LineShapes = entry.lineShapes;
	const atlas: GlyphAtlas = glyphAtlas;
	const lineCount: int32 = shapes.glyphStarts.length as int32;
	let from: int32 = 0;
	let until: int32 = lineCount;
	let oldStart: int32 = 0;
	let oldEnd: int32 = 0;
	let keptEnd: int32 = 0;
	let keepsBelow: boolean = false;
	if (keeps) {
		const held: int32 = entry.placedLines.length as int32;
		while (from < lineCount && from < held && entry.sameWriting(from)) {
			colourGlyphs = colourGlyphs + entry.placedLines[from].colour;
			from = from + 1;
		}
		if (held == lineCount) {
			while (until > from && entry.sameWriting(until - 1)) {
				until = until - 1;
				colourGlyphs = colourGlyphs + entry.placedLines[until].colour;
			}
		}
		keepsBelow = until < lineCount;
		const heldUntil: int32 = keepsBelow ? until : held;
		keptEnd = entry.placed.length as int32;
		oldStart = from < held ? entry.placedLines[from].first : keptEnd;
		oldEnd = heldUntil < held ? entry.placedLines[heldUntil].first : keptEnd;
		if (oldStart == 0 && !keepsBelow) {
			swap(previousPlaced, entry.placed);
		} else {
			previousPlaced.length = 0;
			for (let k: int32 = oldStart; k < oldEnd; k++) { previousPlaced.push(entry.placed[k]); }
		}
		previousLines.length = 0;
		for (let li: int32 = from; li < heldUntil; li++) { previousLines.push(entry.placedLines[li]); }
		if (!keepsBelow) {
			entry.placed.shrink(oldStart);
			entry.placedLines.shrink(from);
		}
		entry.placedValid = false;
	} else {
		releasePlacement(entry);
	}
	const ahead: int32 = keepsBelow ? keptEnd - oldStart : 0;
	if (devicePerLocal > 0.0 || regime == TextRegime.Sdf) {
		for (let li: int32 = from; li < until; li++) {
			const glyphStart: int32 = shapes.glyphStarts[li];
			const glyphEnd: int32 = li + 1 < lineCount
				? shapes.glyphStarts[li + 1]
				: entry.layout.glyphs.length as int32;
			const rowStart: int32 = shapes.rowStarts[li];
			const hasRow: boolean = rowStart < (entry.layout.lines.length as int32);
			const top: float32 = hasRow ? entry.layout.lines[rowStart].top : 0.0;
			const x: float32 = hasRow ? entry.layout.lines[rowStart].x : 0.0;
			const wrap: LineWrap = shapes.lines[li].wrap;
			const stamp: float64 = shapes.written[li].stamp;
			const first: int32 = (entry.placed.length as int32) - ahead;
			const colourBefore: int32 = colourGlyphs;
			const old: PlacedLine = keeps && li - from < (previousLines.length as int32)
				? previousLines[li - from]
				: {
					wrap: wrap, stamp: stamp, top: top, x: x, first: NOT_KEPT, count: 0, colour: 0,
					emitAt: NOT_EMITTED, emitCount: 0, emitPage: NO_GLYPH_PAGE,
				};
			if (old.first != NOT_KEPT && old.wrap === wrap && old.top == top && old.x == x) {
				let k: int32 = old.first - oldStart;
				for (let gi: int32 = glyphStart; gi < glyphEnd; gi++) {
					if (entry.layout.glyphs[gi].glyph == NO_GLYPH) { continue; }
					entry.placed.push({ ...previousPlaced[k], run: entry.layout.glyphs[gi].run });
					k = k + 1;
				}
				if (k != old.first - oldStart + old.count) {
					console.log(
						`void2d: a kept line placed ${old.count} glyphs and now draws ` +
						`${k - (old.first - oldStart)}`,
					);
					unreachable;
				}
				colourGlyphs = colourGlyphs + old.colour;
				previousLines[li - from].first = NOT_KEPT;
				entry.setPlacedLine(li, {
					wrap: wrap, stamp: stamp, top: top, x: x, first: first,
					count: (entry.placed.length as int32) - ahead - first,
					colour: colourGlyphs - colourBefore,
					emitAt: old.emitAt, emitCount: old.emitCount, emitPage: old.emitPage,
				});
				continue;
			}
			for (let gi: int32 = glyphStart; gi < glyphEnd; gi++) {
				const g: LaidGlyph = entry.layout.glyphs[gi];
				if (g.glyph == NO_GLYPH) { continue; }
				const baseline: float32 = entry.layout.lines[g.line].baseline;
				if (devicePerLocal > 0.0 && mayDrawColour(g.face)) {
					const sizePx: float32 = g.size * devicePerLocal;
					let tileSize: float32 = colourTileSize(sizePx, bucketed);
					let colourBox: ColourTileBox = colourBoxOf(g, tileSize);
					if (colourBox.glyph == ColourGlyph.Refused && tileSize != sizePx) {
						tileSize = sizePx;
						colourBox = colourBoxOf(g, tileSize);
					}
					if (colourBox.glyph == ColourGlyph.Refused) {
						refused = refused + 1;
						refusal = AtlasError.ColourRefused.toString();
						continue;
					}
					if (colourBox.glyph == ColourGlyph.Present) {
						let coloured = colourPlacedGlyph(
							g, colourBox, tileSize, sizePx, baseline, devicePerLocal, pixelExact, fracX, fracY,
						);
						if (!coloured.ok && coloured.error == AtlasError.TooLarge && tileSize != sizePx) {
							tileSize = sizePx;
							colourBox = colourBoxOf(g, tileSize);
							coloured = colourPlacedGlyph(
								g, colourBox, tileSize, sizePx, baseline, devicePerLocal, pixelExact, fracX,
								fracY,
							);
						}
						if (!coloured.ok) {
							refused = refused + 1;
							refusal = coloured.error.toString();
							retryable = retryable || transientRefusal(coloured.error);
							continue;
						}
						entry.placed.push(coloured.value);
						colourGlyphs = colourGlyphs + 1;
						coverageInSdf = coverageInSdf || regime == TextRegime.Sdf;
						continue;
					}
				}
				if (regime == TextRegime.Sdf) {
					const sdf = sdfPlacedGlyph(g, baseline);
					if (sdf.ok) {
						entry.placed.push(sdf.value);
						if (outlineWidth > 0.0) {
							const outlined = sdfOutlinePlacedGlyph(g, baseline, outlineWidth);
							if (!outlined.ok) {
								refused = refused + 1;
								refusal = outlined.error.toString();
								retryable = retryable || transientRefusal(outlined.error);
							} else if (outlined.value.w > 0.0) {
								entry.placedOutline.push(outlined.value);
							} else {
								atlas.release(outlined.value.tile);
							}
						}
						continue;
					}
					if (sdf.error != AtlasError.SdfCubicOutline || devicePerLocal <= 0.0) {
						refused = refused + 1;
						refusal = sdf.error.toString();
						retryable = retryable || transientRefusal(sdf.error);
						continue;
					}
					coverageInSdf = true;
				}
				let variant: int32 = 0;
				let whole: int32 = 0;
				let baselineDevice: int32 = 0;
				if (pixelExact) {
					const penDevice: float32 = fracX + (g.x + g.offsetX) * devicePerLocal;
					if (isSpriteFace(g.face)) {
						whole = snapBaseline(penDevice);
					} else {
						const q = quantizeX(penDevice);
						variant = q.variant;
						whole = q.whole;
					}
					baselineDevice = snapBaseline(fracY + (baseline + g.offsetY) * devicePerLocal);
				}
				const acquired = atlas.acquire({
					kind: PageKind.Coverage,
					face: g.face, glyph: g.glyph, sizePx: g.size * devicePerLocal, variant: variant,
					outline: 0,
				});
				if (!acquired.ok) {
					refused = refused + 1;
					refusal = acquired.error.toString();
					retryable = retryable || transientRefusal(acquired.error);
					continue;
				}
				const tileIndex: int32 = acquired.value;
				const t: GlyphTile = atlas.tile(tileIndex);
				entry.placed.push(placedGlyph(
					g, tileIndex, t, baseline, devicePerLocal, pixelExact, whole, baselineDevice,
				));
				if (outlineWidth > 0.0 && !outlineLaneChecked) {
					outlineLaneChecked = true;
					const lane = outlineLaneFor(outlineWidth, devicePerLocal, pixelExact);
					if (lane.ok) {
						outlineLaneValue = lane.value;
					} else {
						refused = refused + 1;
						refusal = lane.error.toString();
						retryable = retryable || transientRefusal(lane.error);
					}
				}
				if (outlineLaneValue > 0 && t.width > 0 && !isSpriteFace(g.face)) {
					const outlined = outlinePlacedGlyph(
						g, baseline, devicePerLocal, pixelExact, outlineLaneValue, variant, whole,
						baselineDevice,
					);
					if (!outlined.ok) {
						refused = refused + 1;
						refusal = outlined.error.toString();
						retryable = retryable || transientRefusal(outlined.error);
					} else if (outlined.value.w > 0.0) {
						entry.placedOutline.push(outlined.value);
					} else {
						atlas.release(outlined.value.tile);
					}
				}
			}
			entry.setPlacedLine(li, {
				wrap: wrap, stamp: stamp, top: top, x: x, first: first,
				count: (entry.placed.length as int32) - ahead - first, colour: colourGlyphs - colourBefore,
				emitAt: NOT_EMITTED, emitCount: 0, emitPage: NO_GLYPH_PAGE,
			});
		}
	}
	for (const old of previousLines) {
		if (old.first == NOT_KEPT) { continue; }
		for (let k: int32 = old.first - oldStart; k < old.first - oldStart + old.count; k++) {
			atlas.release(previousPlaced[k].tile);
		}
	}
	previousLines.length = 0;
	if (keepsBelow) { entry.moveIntoPlace(oldStart, oldEnd, keptEnd, until); }
	refusedGlyphs = refusedGlyphs + refused;
	if (refused > 0 && refused != entry.refused) {
		refusalReports = refusalReports + 1;
		console.log(
			`void2d: ${refused} of ${entry.layout.glyphs.length} glyphs of a label are not ` +
			`drawn, the glyph atlas refused them (${refusal})`,
		);
	}
	entry.refused = refused;
	entry.placedValid = refused == 0;
	entry.placementRetryable = retryable;
	entry.coverageInSdf = coverageInSdf;
	entry.colourGlyphs = colourGlyphs;
	entry.regime = regime;
	entry.key = key;
	return entry;
}
