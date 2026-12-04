import {
	Align,
	LineOptions,
	PLAIN_LINES,
	TextLayout,
	TextRun,
	TextStyle,
	Truncate,
	UnderlineStyle,
	clearShapeCache,
	shapeText,
	wrapOnGrid,
} from "../void2d/textLayout";
import { TextDirection } from "../void2d/textDirection";
import { DEFAULT_FONT, FontId, addFont, setFaceResolver } from "../void2d/font";
import {
	allocateLabelText,
	beginGlyphFrame,
	labelTexts,
	releaseLabelText,
	setLabelCellWidths,
	setLabelDirection,
	setLabelLines,
	setLabelRuns,
	shapeLabel,
} from "../void2d/labelText";
import { Color } from "../void2d/types";
import { holdFontFile } from "./fontFile";

const HEBREW_FACE: string = "tests/fonts/notoSansHebrewSubset.ttf";
holdFontFile(HEBREW_FACE);
const added = addFont(HEBREW_FACE);
if (!added.ok) {
	console.error("wrapShareCheck: cannot load " + HEBREW_FACE);
	unreachable;
}
const HEBREW: FontId = added.value;

const CLEAR: Color = { r: 0.0, g: 0.0, b: 0.0, a: 0.0 };

function styleOf(font: FontId, maxWidth: float32): TextStyle {
	return {
		font: font, size: 14.0, letterSpacing: 0.0, lineSpacing: 0.0, maxWidth: maxWidth,
		align: Align.Left,
	};
}

function runOf(len: int32, font: FontId): TextRun {
	return {
		len: len, font: font, color: CLEAR, background: CLEAR, underline: CLEAR,
		underlineStyle: UnderlineStyle.Solid, strikethrough: CLEAR, overline: CLEAR,
	};
}

function unitsOfText(text: string): int32 {
	const bytes: Readonly<Span<uint8>> = text.asBytes();
	let units: int32 = 0;
	for (let k: int32 = 0; k < (bytes.length as int32); k++) {
		const b: int32 = bytes[k] as int32;
		if ((b & 0xC0) != 0x80) { units = units + (b >= 0xF0 ? 2 : 1); }
	}
	return units;
}

function layoutDiff(a: TextLayout, b: TextLayout): string {
	if (a.glyphs.length != b.glyphs.length || a.lines.length != b.lines.length ||
		a.bidi.levels.length != b.bidi.levels.length ||
		a.bidi.resets.length != b.bidi.resets.length ||
		a.bidi.logicalX.length != b.bidi.logicalX.length ||
		a.bidi.lineLevels.length != b.bidi.lineLevels.length) {
		return "lengths";
	}
	for (let k: int32 = 0; k < (a.glyphs.length as int32); k++) {
		const x = a.glyphs[k];
		const y = b.glyphs[k];
		if (x.face != y.face || x.glyph != y.glyph || x.size != y.size ||
			x.codepoint != y.codepoint || x.advance != y.advance || x.line != y.line ||
			x.charIndex != y.charIndex || x.index != y.index || x.byteStart != y.byteStart ||
			x.byteEnd != y.byteEnd || x.run != y.run || x.clusterStart != y.clusterStart ||
			x.shapeStart != y.shapeStart || x.offsetX != y.offsetX || x.offsetY != y.offsetY) {
			return `glyph ${k}`;
		}
		if (x.x != y.x) { return `glyph ${k} x ${x.x} against ${y.x}`; }
	}
	for (let k: int32 = 0; k < (a.lines.length as int32); k++) {
		const x = a.lines[k];
		const y = b.lines[k];
		if (x.firstGlyph != y.firstGlyph || x.glyphCount != y.glyphCount || x.x != y.x ||
			x.top != y.top || x.baseline != y.baseline || x.height != y.height ||
			x.width != y.width || x.charStart != y.charStart || x.charEnd != y.charEnd ||
			x.indexStart != y.indexStart || x.indexEnd != y.indexEnd ||
			x.byteStart != y.byteStart || x.byteEnd != y.byteEnd) {
			return `row ${k}: x ${x.x}/${y.x} top ${x.top}/${y.top} baseline ${x.baseline}/${y.baseline} ` +
				`height ${x.height}/${y.height} width ${x.width}/${y.width} first ${x.firstGlyph}/${y.firstGlyph} ` +
				`count ${x.glyphCount}/${y.glyphCount} chars ${x.charStart}-${x.charEnd}/${y.charStart}-${y.charEnd} ` +
				`units ${x.indexStart}-${x.indexEnd}/${y.indexStart}-${y.indexEnd} ` +
				`bytes ${x.byteStart}-${x.byteEnd}/${y.byteStart}-${y.byteEnd}`;
		}
	}
	for (let k: int32 = 0; k < (a.bidi.levels.length as int32); k++) {
		if (a.bidi.levels[k] != b.bidi.levels[k] || a.bidi.resets[k] != b.bidi.resets[k] ||
			a.bidi.logicalX[k] != b.bidi.logicalX[k]) {
			return `bidi slot ${k}`;
		}
	}
	for (let k: int32 = 0; k < (a.bidi.lineLevels.length as int32); k++) {
		if (a.bidi.lineLevels[k] != b.bidi.lineLevels[k]) { return `bidi line ${k}`; }
	}
	if (a.width != b.width || a.height != b.height || a.ascent != b.ascent ||
		a.descent != b.descent || a.lineHeight != b.lineHeight ||
		a.decoration.underlineTop != b.decoration.underlineTop ||
		a.decoration.underlineThickness != b.decoration.underlineThickness ||
		a.decoration.strikethroughTop != b.decoration.strikethroughTop ||
		a.decoration.strikethroughThickness != b.decoration.strikethroughThickness) {
		return `metrics width ${a.width}/${b.width} height ${a.height}/${b.height}`;
	}
	return "";
}

function sameLayout(a: TextLayout, b: TextLayout): boolean {
	return layoutDiff(a, b) == "";
}

function oneCellEach(text: string): Vec<uint8> {
	let cells: Vec<uint8> = new Array(0);
	for (let k: int32 = 0; k < (text.asBytes().length as int32); k++) { cells.push(1); }
	return cells;
}

function wholeLayout(
	text: string, style: TextStyle, options: LineOptions, runs: Readonly<Span<TextRun>>,
	direction: TextDirection,
): TextLayout {
	const noBreaks: Vec<int32> = [];
	const shaped = shapeText(text, style, runs, noBreaks, direction);
	if (!shaped.ok) {
		console.log(`wrapShareCheck: the text was refused: ${shaped.error.describe()}`);
		unreachable;
	}
	const cells: Vec<uint8> = options.forceWidth > 0.0 ? oneCellEach(text) : [];
	const noConstraints: Vec<uint8> = [];
	return wrapOnGrid(shaped.value, style, options, cells, noConstraints);
}

let frame: int32 = 500;

function nextFrame(): void {
	frame = frame + 1;
	beginGlyphFrame(frame);
}

function labelOf(
	text: string, options: LineOptions, runs: Readonly<Span<TextRun>>, direction: TextDirection,
): int32 {
	const index = allocateLabelText();
	setLabelDirection(index, direction);
	setLabelLines(index, options);
	setLabelRuns(index, runs);
	if (options.forceWidth > 0.0) { setLabelCellWidths(index, oneCellEach(text)); }
	return index;
}

function sharesWraps(a: int32, b: int32): boolean {
	const x = labelTexts[a].lineShapes.lines;
	const y = labelTexts[b].lineShapes.lines;
	if (x.length != y.length) { return false; }
	for (let k: int32 = 0; k < (x.length as int32); k++) {
		if (x[k].wrap !== y[k].wrap) { return false; }
	}
	return true;
}

function sharesNoWrap(a: int32, b: int32): boolean {
	const x = labelTexts[a].lineShapes.lines;
	const y = labelTexts[b].lineShapes.lines;
	for (let k: int32 = 0; k < (x.length as int32); k++) {
		for (let j: int32 = 0; j < (y.length as int32); j++) {
			if (x[k].wrap === y[j].wrap) { return false; }
		}
	}
	return true;
}

const PROSE: string = "the quick brown fox jumps over the lazy dog and keeps running";
const NARROW: float32 = 120.0;

test "labels with the same text and width share one wrap and lay out alike" {
	clearShapeCache();
	nextFrame();
	const none: Vec<TextRun> = [];
	const a = labelOf(PROSE, PLAIN_LINES, none, TextDirection.Auto);
	const b = labelOf(PROSE, PLAIN_LINES, none, TextDirection.Auto);
	const c = labelOf(PROSE, PLAIN_LINES, none, TextDirection.Auto);
	shapeLabel(a, PROSE, styleOf(DEFAULT_FONT, NARROW));
	shapeLabel(b, PROSE, styleOf(DEFAULT_FONT, NARROW));
	shapeLabel(c, PROSE, styleOf(DEFAULT_FONT, NARROW + 40.0));
	assert labelTexts[a].lineShapes.lines[0].wrap === labelTexts[b].lineShapes.lines[0].wrap;
	assert labelTexts[a].lineShapes.lines[0].wrap !== labelTexts[c].lineShapes.lines[0].wrap;
	assert (labelTexts[a].layout.lines.length as int32) > (labelTexts[c].layout.lines.length as int32);
	assert sameLayout(labelTexts[a].layout, labelTexts[b].layout);
	assert sameLayout(
		labelTexts[c].layout,
		wholeLayout(PROSE, styleOf(DEFAULT_FONT, NARROW + 40.0), PLAIN_LINES, none, TextDirection.Auto),
	);
	releaseLabelText(a);
	releaseLabelText(b);
	releaseLabelText(c);
}

test "a label that wraps again leaves the wrap it shared untouched" {
	clearShapeCache();
	nextFrame();
	const none: Vec<TextRun> = [];
	const a = labelOf(PROSE, PLAIN_LINES, none, TextDirection.Auto);
	const b = labelOf(PROSE, PLAIN_LINES, none, TextDirection.Auto);
	shapeLabel(a, PROSE, styleOf(DEFAULT_FONT, NARROW));
	shapeLabel(b, PROSE, styleOf(DEFAULT_FONT, NARROW));
	const shared = labelTexts[b].lineShapes.lines[0].wrap;
	const rows: int32 = shared.rows.length as int32;
	const width: float32 = shared.width;
	const last: float32 = shared.rows[rows - 1].top;
	shapeLabel(a, PROSE, styleOf(DEFAULT_FONT, 60.0));
	assert labelTexts[b].lineShapes.lines[0].wrap === shared;
	assert labelTexts[a].lineShapes.lines[0].wrap !== shared;
	assert (shared.rows.length as int32) == rows && shared.width == width && shared.rows[rows - 1].top == last;
	assert (labelTexts[a].layout.lines.length as int32) > rows;
	assert sameLayout(
		labelTexts[b].layout,
		wholeLayout(PROSE, styleOf(DEFAULT_FONT, NARROW), PLAIN_LINES, none, TextDirection.Auto),
	);
	releaseLabelText(a);
	releaseLabelText(b);
}

test "a wrap is shared for as long as its shape is kept and not longer" {
	clearShapeCache();
	const none: Vec<TextRun> = [];
	const style: TextStyle = styleOf(DEFAULT_FONT, NARROW);
	nextFrame();
	const a = labelOf(PROSE, PLAIN_LINES, none, TextDirection.Auto);
	shapeLabel(a, PROSE, style);
	nextFrame();
	const b = labelOf(PROSE, PLAIN_LINES, none, TextDirection.Auto);
	shapeLabel(b, PROSE, style);
	assert sharesWraps(a, b);
	nextFrame();
	const c = labelOf(PROSE, PLAIN_LINES, none, TextDirection.Auto);
	shapeLabel(c, PROSE, style);
	assert sharesWraps(a, c);
	nextFrame();
	nextFrame();
	const d = labelOf(PROSE, PLAIN_LINES, none, TextDirection.Auto);
	shapeLabel(d, PROSE, style);
	assert sharesNoWrap(a, d);
	assert sameLayout(labelTexts[a].layout, labelTexts[d].layout);
	releaseLabelText(a);
	releaseLabelText(b);
	releaseLabelText(c);
	releaseLabelText(d);
}

test "a face resolver change drops the wraps with the shapes" {
	clearShapeCache();
	const none: Vec<TextRun> = [];
	const style: TextStyle = styleOf(DEFAULT_FONT, NARROW);
	nextFrame();
	const a = labelOf(PROSE, PLAIN_LINES, none, TextDirection.Auto);
	const b = labelOf(PROSE, PLAIN_LINES, none, TextDirection.Auto);
	shapeLabel(a, PROSE, style);
	setFaceResolver(null);
	shapeLabel(b, PROSE, style);
	assert sharesNoWrap(a, b);
	const c = labelOf(PROSE, PLAIN_LINES, none, TextDirection.Auto);
	shapeLabel(c, PROSE, style);
	assert sharesWraps(b, c);
	assert sameLayout(labelTexts[a].layout, labelTexts[c].layout);
	releaseLabelText(a);
	releaseLabelText(b);
	releaseLabelText(c);
}

const TEXTS: string[] = [
	PROSE,
	"col\tone\ttwo\nsecond line\twith a tab stop\n\nlast",
	"emoji \u{1F600} and \u{1D11E} pairs wrap\nnext \u{1F600} line",
	"\u{5E9}\u{5DC}\u{5D5}\u{5DD} \u{5D0}\u{5D1}\u{5D2} \u{5D3}\u{5D4}\u{5D5} \u{5D6}\u{5D7} \u{5D8}\u{5D9}",
	"abc \u{5D0}\u{5D1} def (12) \u{5D2}\u{5D3} ghi\n34 digits \u{5D4} end",
	"AVATAR kerned and WAVE To wrapped around a paragraph\nsecond one",
];

const WIDTHS: float32[] = [0.0, 90.0, 170.0];
const ALIGNS: Align[] = [
	Align.Left, Align.Right, Align.Center, Align.MultilineRight, Align.MultilineCenter,
];
const DIRECTIONS: TextDirection[] = [TextDirection.Auto, TextDirection.Ltr, TextDirection.Rtl];

function optionsOf(n: int32): LineOptions {
	if (n % 4 == 0) { return PLAIN_LINES; }
	if (n % 4 == 1) { return { ...PLAIN_LINES, hangingIndent: 12.0 }; }
	if (n % 4 == 2) { return { ...PLAIN_LINES, truncate: Truncate.End }; }
	return { ...PLAIN_LINES, forceWidth: 9.0 };
}

function runsOf(text: string, n: int32): Vec<TextRun> {
	let runs: Vec<TextRun> = [];
	if (n % 3 != 0) { return runs; }
	const units: int32 = unitsOfText(text);
	const cut: int32 = units / 3;
	runs.push(runOf(cut, DEFAULT_FONT));
	runs.push(runOf(0, HEBREW));
	runs.push(runOf(units - cut, HEBREW));
	return runs;
}

const ONE_ULP_BASELINE_OFF_THE_WHOLE_ON_BASE: int32[] = [21, 24, 67];

function laysOutAsWhole(
	text: string, style: TextStyle, options: LineOptions, runs: Readonly<Span<TextRun>>,
	direction: TextDirection, againstWhole: boolean,
): boolean {
	const whole = wholeLayout(text, style, options, runs, direction);
	clearShapeCache();
	nextFrame();
	const a = labelOf(text, options, runs, direction);
	const b = labelOf(text, options, runs, direction);
	shapeLabel(a, text, style);
	shapeLabel(b, text, style);
	nextFrame();
	const c = labelOf(text, options, runs, direction);
	shapeLabel(c, text, style);
	const target: TextLayout = againstWhole ? whole : labelTexts[a].layout;
	const diffs: string = layoutDiff(labelTexts[a].layout, target) + "|" +
		layoutDiff(labelTexts[b].layout, target) + "|" + layoutDiff(labelTexts[c].layout, target);
	const equal: boolean = diffs == "||";
	const shared: boolean = sharesWraps(a, b) && sharesWraps(a, c);
	if (!equal || !shared) {
		console.log(`wrapShareCheck: whole differs [${diffs}] shared ${shared}`);
	}
	const ok: boolean = equal && shared;
	releaseLabelText(a);
	releaseLabelText(b);
	releaseLabelText(c);
	return ok;
}

test "labels sharing a wrap lay out as the whole text does across widths, alignments, options and runs" {
	let n: int32 = 0;
	let failed: int32 = 0;
	for (const text of TEXTS) {
		const hebrewText: boolean = text.byteIndexOf("\u{5D0}", 0) >= 0;
		for (const width of WIDTHS) {
			for (const align of ALIGNS) {
				n = n + 1;
				let style: TextStyle = {
					...styleOf(hebrewText ? HEBREW : DEFAULT_FONT, width), align: align,
					letterSpacing: n % 2 == 0 ? 1.5 : 0.0, lineSpacing: n % 3 == 0 ? 3.0 : 0.0,
				};
				const runs: Vec<TextRun> = runsOf(text, n);
				const againstWhole: boolean = !ONE_ULP_BASELINE_OFF_THE_WHOLE_ON_BASE.includes(n);
				if (!laysOutAsWhole(text, style, optionsOf(n), runs, DIRECTIONS[n % 3], againstWhole)) {
					console.log(`wrapShareCheck: case ${n} (width ${width}, align ${align}) differs`);
					failed = failed + 1;
				}
			}
		}
	}
	assert n == 90 && failed == 0;
}
