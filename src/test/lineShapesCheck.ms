import {
	DEFAULT_FONT, FontId, addFallbackFont, addFont,
} from "../void2d/font";
import { holdFontFile } from "./fontFile";
import {
	Align,
	LineOptions,
	LineShapes,
	PLAIN_LINES,
	TextLayout,
	TextRun,
	TextStyle,
	Truncate,
	UnderlineStyle,
	emptyLineShapes,
	shapeLines,
	shapeText,
	wrapLines,
	wrapOnGrid,
} from "../void2d/textLayout";
import { TextDirection } from "../void2d/textDirection";
import { Color } from "../void2d/types";

const PRIMARY_FACE = "assets/font.ttf";
const SUPPLEMENTARY_FACE = "tests/fonts/lineShapesFallback.ttf";
holdFontFile(PRIMARY_FACE);
holdFontFile(SUPPLEMENTARY_FACE);
const fixture = addFont(PRIMARY_FACE);
if (!fixture.ok) {
	console.error("lineShapesCheck: cannot load " + PRIMARY_FACE);
	unreachable;
}
addFallbackFont(fixture.value, SUPPLEMENTARY_FACE);

const STYLE: TextStyle = {
	font: fixture.value, size: 18.0, letterSpacing: 0.0, lineSpacing: 0.0, maxWidth: 0.0,
	align: Align.Left,
};
const CLEAR: Color = { r: 0.0, g: 0.0, b: 0.0, a: 0.0 };

function runOf(len: int32, font: FontId): TextRun {
	return {
		len: len, font: font, color: CLEAR, background: CLEAR, underline: CLEAR,
		underlineStyle: UnderlineStyle.Solid, strikethrough: CLEAR, overline: CLEAR,
	};
}

let reused: TextLayout = {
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
		underlineTop: 0.0, underlineThickness: 0.0, strikethroughTop: 0.0,
		strikethroughThickness: 0.0,
	},
};

function byLines(
	text: string,
	style: TextStyle,
	options: LineOptions,
	cells: Readonly<Span<uint8>>,
	runs: Readonly<Span<TextRun>>,
	breaks: Readonly<Span<int32>>,
	direction: TextDirection,
	ref cache: LineShapes,
): TextLayout {
	const shaped = shapeLines(text, style, runs, breaks, direction, cache);
	if (!shaped.ok) {
		console.log(`lineShapesCheck: the text was refused: ${shaped.error.describe()}`);
		unreachable;
	}
	const noConstraints: Vec<uint8> = new Array(0);
	wrapLines(cache, style, options, cells, noConstraints, reused);
	return reused;
}

function sameLayout(a: TextLayout, b: TextLayout): boolean {
	if (a.glyphs.length != b.glyphs.length || a.lines.length != b.lines.length) {
		console.log(`lineShapesCheck: ${a.glyphs.length} glyphs in ${a.lines.length} rows, ` +
			`the whole has ${b.glyphs.length} in ${b.lines.length}`);
		return false;
	}
	for (let k: int32 = 0; k < (a.glyphs.length as int32); k++) {
		const x = a.glyphs[k];
		const y = b.glyphs[k];
		if (x.face != y.face || x.glyph != y.glyph || x.size != y.size ||
			x.codepoint != y.codepoint || x.x != y.x || x.advance != y.advance || x.line != y.line ||
			x.charIndex != y.charIndex || x.index != y.index || x.byteStart != y.byteStart ||
			x.byteEnd != y.byteEnd || x.run != y.run || x.clusterStart != y.clusterStart ||
			x.shapeStart != y.shapeStart || x.offsetX != y.offsetX || x.offsetY != y.offsetY) {
			console.log(`lineShapesCheck: glyph ${k} differs`);
			return false;
		}
	}
	for (let k: int32 = 0; k < (a.lines.length as int32); k++) {
		const x = a.lines[k];
		const y = b.lines[k];
		if (x.firstGlyph != y.firstGlyph || x.glyphCount != y.glyphCount || x.x != y.x ||
			x.top != y.top || x.baseline != y.baseline || x.height != y.height ||
			x.width != y.width || x.charStart != y.charStart || x.charEnd != y.charEnd ||
			x.indexStart != y.indexStart || x.indexEnd != y.indexEnd ||
			x.byteStart != y.byteStart || x.byteEnd != y.byteEnd) {
			console.log(`lineShapesCheck: row ${k} differs`);
			return false;
		}
	}
	if (a.bidi.levels.length != b.bidi.levels.length ||
		a.bidi.lineLevels.length != b.bidi.lineLevels.length) {
		console.log("lineShapesCheck: the BiDi levels differ in length");
		return false;
	}
	for (let k: int32 = 0; k < (a.bidi.levels.length as int32); k++) {
		if (a.bidi.levels[k] != b.bidi.levels[k] || a.bidi.resets[k] != b.bidi.resets[k] ||
			a.bidi.logicalX[k] != b.bidi.logicalX[k]) {
			console.log(`lineShapesCheck: BiDi slot ${k} differs`);
			return false;
		}
	}
	for (let k: int32 = 0; k < (a.bidi.lineLevels.length as int32); k++) {
		if (a.bidi.lineLevels[k] != b.bidi.lineLevels[k]) { return false; }
	}
	return a.width == b.width && a.height == b.height && a.ascent == b.ascent &&
		a.lineHeight == b.lineHeight;
}

function wholeLayout(
	text: string,
	style: TextStyle,
	options: LineOptions,
	cells: Readonly<Span<uint8>>,
	runs: Readonly<Span<TextRun>>,
	breaks: Readonly<Span<int32>>,
	direction: TextDirection,
): TextLayout {
	const shaped = shapeText(text, style, runs, breaks, direction);
	if (!shaped.ok) {
		console.log(`lineShapesCheck: the text was refused: ${shaped.error.describe()}`);
		unreachable;
	}
	const noConstraints: Vec<uint8> = new Array(0);
	return wrapOnGrid(shaped.value, style, options, cells, noConstraints);
}

function laysOutWhole(
	text: string,
	style: TextStyle,
	options: LineOptions,
	cells: Readonly<Span<uint8>>,
	runs: Readonly<Span<TextRun>>,
	breaks: Readonly<Span<int32>>,
	direction: TextDirection,
	ref cache: LineShapes,
): boolean {
	return sameLayout(
		byLines(text, style, options, cells, runs, breaks, direction, cache),
		wholeLayout(text, style, options, cells, runs, breaks, direction),
	);
}

function matchesWhole(
	text: string,
	runs: Readonly<Span<TextRun>>,
	breaks: Readonly<Span<int32>>,
	ref cache: LineShapes,
): boolean {
	const noCells: Vec<uint8> = new Array(0);
	return laysOutWhole(
		text, STYLE, PLAIN_LINES, noCells, runs, breaks, TextDirection.Auto, cache,
	);
}

function oneCellEach(text: string): Vec<uint8> {
	let cells: Vec<uint8> = new Array(0);
	for (let k: int32 = 0; k < (text.asBytes().length as int32); k++) { cells.push(1); }
	return cells;
}

const TEXTS: string[] = [
	"",
	"one line",
	"two\nlines",
	"trailing newline\n",
	"\n\nblank lines\n\n",
	"tab\tstop on one line\nnone here",
	"crlf\r\nline",
	"emoji \u{1F600} and \u{1D11E} pairs\nnext \u{1F600}",
	"AVATAR kerned\nWAVE To",
];

test "the text laid out one line at a time equals the text laid out whole" {
	const noRuns: Vec<TextRun> = new Array(0);
	const noBreaks: Vec<int32> = new Array(0);
	for (const text of TEXTS) {
		let cache: LineShapes = emptyLineShapes(STYLE);
		assert matchesWhole(text, noRuns, noBreaks, cache);
		assert matchesWhole(text, noRuns, noBreaks, cache);
	}
}

test "runs that cross lines, an empty run and shaping breaks keep their indices" {
	const text: string = "let total = 1;\nconst name = \"x\";\nreturn";
	const second: FontId = DEFAULT_FONT;
	let runs: Vec<TextRun> = new Array(0);
	runs.push(runOf(4, DEFAULT_FONT));
	runs.push(runOf(14, second));
	runs.push(runOf(0, second));
	runs.push(runOf(15, DEFAULT_FONT));
	runs.push(runOf(6, second));
	let breaks: Vec<int32> = new Array(0);
	breaks.push(2);
	breaks.push(20);
	let cache: LineShapes = emptyLineShapes(STYLE);
	assert matchesWhole(text, runs, breaks, cache);
	assert matchesWhole(text, runs, breaks, cache);
}

test "runs of other sizes and a box keep their rows when laid out one line at a time" {
	const text: string = "title\nbody \u{FFFC} text\nend";
	const noBreaks: Vec<int32> = new Array(0);
	let runs: Vec<TextRun> = new Array(0);
	runs.push({ ...runOf(6, DEFAULT_FONT), size: 30.0 });
	runs.push(runOf(5, DEFAULT_FONT));
	runs.push({ ...runOf(1, DEFAULT_FONT), box: { width: 24.0, ascent: 32.0, descent: 4.0 } });
	runs.push(runOf(9, DEFAULT_FONT));
	let cache: LineShapes = emptyLineShapes(STYLE);
	assert matchesWhole(text, runs, noBreaks, cache);
	const title = cache.lines[0].shaped;
	const body = cache.lines[1].shaped;
	runs[2].box.width = 40.0;
	assert matchesWhole(text, runs, noBreaks, cache);
	assert cache.lines[0].shaped === title;
	assert cache.lines[1].shaped !== body;
	runs[0].size = 0.0;
	assert matchesWhole(text, runs, noBreaks, cache);
	assert cache.lines[0].shaped !== title;
}

test "an edit lays out only its line again and the layout still equals the whole" {
	const noRuns: Vec<TextRun> = new Array(0);
	const noBreaks: Vec<int32> = new Array(0);
	let cache: LineShapes = emptyLineShapes(STYLE);
	assert matchesWhole("alpha\nbeta\ngamma", noRuns, noBreaks, cache);
	const kept = cache.lines[2].shaped;
	const keptRows = cache.lines[2].wrap;
	assert matchesWhole("alpha\nbetas\ngamma", noRuns, noBreaks, cache);
	assert cache.lines[2].shaped === kept;
	assert cache.lines[2].wrap === keptRows;
	assert matchesWhole("alpha\nbetas\ngamma\ndelta", noRuns, noBreaks, cache);
	assert matchesWhole("alphabetas\ngamma\ndelta", noRuns, noBreaks, cache);
}

test "an edit that keeps a line's length shapes that line again" {
	const noRuns: Vec<TextRun> = new Array(0);
	const noBreaks: Vec<int32> = new Array(0);
	let cache: LineShapes = emptyLineShapes(STYLE);
	assert matchesWhole("alpha\nbeta\ngamma", noRuns, noBreaks, cache);
	assert matchesWhole("alpha\nbetz\ngamma", noRuns, noBreaks, cache);
	assert matchesWhole("alpha\nzeta\ngamma", noRuns, noBreaks, cache);
	assert matchesWhole("alpha\nzeta\ngammo", noRuns, noBreaks, cache);
}

test "a line inserted above keeps the shapes of the lines below it" {
	const noRuns: Vec<TextRun> = new Array(0);
	const noBreaks: Vec<int32> = new Array(0);
	let cache: LineShapes = emptyLineShapes(STYLE);
	assert matchesWhole("alpha\nbeta\ngamma", noRuns, noBreaks, cache);
	const beta = cache.lines[1].shaped;
	const gamma = cache.lines[2].shaped;
	assert matchesWhole("new\nalpha\nbeta\ngamma", noRuns, noBreaks, cache);
	assert cache.lines[2].shaped === beta;
	assert cache.lines[3].shaped === gamma;
	assert matchesWhole("alpha\nbeta\ngamma", noRuns, noBreaks, cache);
	assert cache.lines[1].shaped === beta;
}

test "a line whose runs or shaping breaks change shapes again although its text is kept" {
	const text: string = "alpha\nbeta\ngamma";
	let runs: Vec<TextRun> = new Array(0);
	runs.push(runOf(6, DEFAULT_FONT));
	runs.push(runOf(5, DEFAULT_FONT));
	runs.push(runOf(5, DEFAULT_FONT));
	const noBreaks: Vec<int32> = new Array(0);
	let cache: LineShapes = emptyLineShapes(STYLE);
	assert matchesWhole(text, runs, noBreaks, cache);
	const alpha = cache.lines[0].shaped;
	const beta = cache.lines[1].shaped;
	let split: Vec<TextRun> = new Array(0);
	split.push(runOf(6, DEFAULT_FONT));
	split.push(runOf(2, DEFAULT_FONT));
	split.push(runOf(3, DEFAULT_FONT));
	split.push(runOf(5, DEFAULT_FONT));
	assert matchesWhole(text, split, noBreaks, cache);
	assert cache.lines[0].shaped === alpha;
	assert cache.lines[1].shaped !== beta;
	const splitBeta = cache.lines[1].shaped;
	let breaks: Vec<int32> = new Array(0);
	breaks.push(8);
	assert matchesWhole(text, split, breaks, cache);
	assert cache.lines[0].shaped === alpha;
	assert cache.lines[1].shaped !== splitBeta;
	const brokenBeta = cache.lines[1].shaped;
	let moved: Vec<int32> = new Array(0);
	moved.push(9);
	assert matchesWhole(text, split, moved, cache);
	assert cache.lines[1].shaped !== brokenBeta;
	const movedBeta = cache.lines[1].shaped;
	let resplit: Vec<TextRun> = new Array(0);
	resplit.push(runOf(6, DEFAULT_FONT));
	resplit.push(runOf(3, DEFAULT_FONT));
	resplit.push(runOf(2, DEFAULT_FONT));
	resplit.push(runOf(5, DEFAULT_FONT));
	assert matchesWhole(text, resplit, moved, cache);
	assert cache.lines[0].shaped === alpha;
	assert cache.lines[1].shaped !== movedBeta;
}

test "runs of the same lengths and fonts shape apart when a colour parts them and a background does not" {
	const text: string = "AVAV\nWAVE";
	const noBreaks: Vec<int32> = new Array(0);
	const lit: Color = { r: 0.3, g: 0.6, b: 0.9, a: 1.0 };
	const plain: TextRun = runOf(1, STYLE.font);
	const marked: Vec<TextRun> = [plain, { ...plain, background: lit }, { ...plain, len: 7 }];
	const inked: Vec<TextRun> = [plain, { ...plain, color: lit }, { ...plain, len: 7 }];
	let cache: LineShapes = emptyLineShapes(STYLE);
	assert matchesWhole(text, marked, noBreaks, cache);
	const kerned = reused.glyphs[1].x;
	const wave = cache.lines[1].shaped;
	assert matchesWhole(text, inked, noBreaks, cache);
	assert reused.glyphs[1].x > kerned && cache.lines[1].shaped === wave;
	let other: LineShapes = emptyLineShapes(STYLE);
	assert matchesWhole(text, marked, noBreaks, other);
	assert reused.glyphs[1].x == kerned;
}

test "a style change shapes every line again" {
	const noRuns: Vec<TextRun> = new Array(0);
	const noBreaks: Vec<int32> = new Array(0);
	const noCells: Vec<uint8> = new Array(0);
	let cache: LineShapes = emptyLineShapes(STYLE);
	assert matchesWhole("alpha\nbeta", noRuns, noBreaks, cache);
	const bigger: TextStyle = { ...STYLE, size: 30.0 };
	assert laysOutWhole(
		"alpha\nbeta", bigger, PLAIN_LINES, noCells, noRuns, noBreaks, TextDirection.Auto, cache,
	);
}

test "an edit that keeps a line's length writes no other line's records again" {
	const runs: Vec<TextRun> = [runOf(6, DEFAULT_FONT), runOf(5, DEFAULT_FONT), runOf(5, DEFAULT_FONT)];
	const noBreaks: Vec<int32> = [];
	let cache: LineShapes = emptyLineShapes(STYLE);
	assert matchesWhole("alpha\nbeta\ngamma", runs, noBreaks, cache);
	const above: int32 = reused.glyphs[0].codepoint;
	const below: int32 = reused.glyphs[13].codepoint;
	reused.glyphs[0].codepoint = -7;
	reused.glyphs[13].codepoint = -7;
	const noCells: Vec<uint8> = [];
	byLines("alpha\nzeta\ngamma", STYLE, PLAIN_LINES, noCells, runs, noBreaks, TextDirection.Auto, cache);
	assert reused.glyphs[0].codepoint == -7 && reused.glyphs[13].codepoint == -7;
	reused.glyphs[0].codepoint = above;
	reused.glyphs[13].codepoint = below;
	assert matchesWhole("alpha\nzeta\ngamma", runs, noBreaks, cache);
}

test "an empty run put before a kept line renumbers that line's runs" {
	const noBreaks: Vec<int32> = [];
	let cache: LineShapes = emptyLineShapes(STYLE);
	const two: Vec<TextRun> = [runOf(6, DEFAULT_FONT), runOf(4, DEFAULT_FONT)];
	assert matchesWhole("alpha\nbeta", two, noBreaks, cache);
	const three: Vec<TextRun> = [runOf(6, DEFAULT_FONT), runOf(0, DEFAULT_FONT), runOf(4, DEFAULT_FONT)];
	assert matchesWhole("alpha\nbeta", three, noBreaks, cache);
	assert matchesWhole("alpha\nbeta", two, noBreaks, cache);
}

const EDIT_PIECES: string[] = ["a", " ", "\n", "fi", "WAV", "\t", "\u{1F600}", "x\ny", "."];

test "400 seeded edits lay out as the whole text does, whatever the alignment" {
	const noBreaks: Vec<int32> = [];
	const noCells: Vec<uint8> = [];
	const aligns: Align[] = [Align.Left, Align.Right, Align.MultilineCenter, Align.Left];
	let seed: uint32 = 2463534242;
	const next = (below: int32): int32 => {
		seed = seed ^ (seed << 13);
		seed = seed ^ (seed >> 17);
		seed = seed ^ (seed << 5);
		return (seed % (below as uint32)) as int32;
	};
	let cache: LineShapes = emptyLineShapes(STYLE);
	let text: string[] = ["let", " ", "total", "\n", "one", "\n", "\n", "two three four", "\n", "end"];
	for (let edit: int32 = 0; edit < 400; edit++) {
		const at: int32 = next(text.length as int32);
		const piece: string = EDIT_PIECES[next(EDIT_PIECES.length as int32)];
		const kind: int32 = next(3);
		if (kind == 0) { text[at] = piece; }
		if (kind == 1) { text.splice(at, 0, piece); }
		if (kind == 2 && (text.length as int32) > 4) { text.splice(at, 1); }
		const joined: string = text.join("");
		const units: int32 = joined.length as int32;
		let cut: int32 = units > 1 ? next(units) : 0;
		const at16: int32 = units > 0 ? joined.charCodeAt(cut) as int32 : 0;
		if (at16 >= 0xDC00 && at16 < 0xE000) { cut = cut - 1; }
		const runs: Vec<TextRun> = next(4) == 0
			? [runOf(cut, DEFAULT_FONT), runOf(0, DEFAULT_FONT), runOf(units - cut, DEFAULT_FONT)]
			: [runOf(units, DEFAULT_FONT)];
		const align: Align = aligns[(edit / 25) % 4];
		const style: TextStyle = { ...STYLE, maxWidth: (edit / 50) % 2 == 0 ? 0.0 : 90.0, align: align };
		if (!laysOutWhole(joined, style, PLAIN_LINES, noCells, runs, noBreaks, TextDirection.Auto, cache)) {
			console.log(`lineShapesCheck: edit ${edit}, kind ${kind} at ${at}: ${JSON.stringify(joined)}`);
			assert false;
		}
	}
}

const PROSE: string = "the quick brown fox jumps over the lazy dog\n\nshort\n" +
	"a second paragraph that wraps more than once at this width\ttab\n";

test "wrapped, indented, truncated and aligned rows equal the whole text's rows" {
	const noRuns: Vec<TextRun> = new Array(0);
	const noBreaks: Vec<int32> = new Array(0);
	const noCells: Vec<uint8> = new Array(0);
	const hanging: LineOptions = { ...PLAIN_LINES, hangingIndent: 12.0 };
	for (const align of [Align.Left, Align.Right, Align.Center, Align.MultilineCenter]) {
		const style: TextStyle = { ...STYLE, maxWidth: 160.0, lineSpacing: 3.0, align: align };
		let cache: LineShapes = emptyLineShapes(style);
		for (const options of [PLAIN_LINES, hanging]) {
			assert laysOutWhole(
				PROSE, style, options, noCells, noRuns, noBreaks, TextDirection.Auto, cache,
			);
		}
	}
	for (const truncate of [Truncate.End, Truncate.Start, Truncate.Middle]) {
		const style: TextStyle = { ...STYLE, maxWidth: 120.0 };
		let cache: LineShapes = emptyLineShapes(style);
		const options: LineOptions = { ...PLAIN_LINES, truncate: truncate };
		assert laysOutWhole(
			PROSE, style, options, noCells, noRuns, noBreaks, TextDirection.Auto, cache,
		);
	}
}

test "a width change wraps every line again from its kept shape" {
	const noRuns: Vec<TextRun> = new Array(0);
	const noBreaks: Vec<int32> = new Array(0);
	const noCells: Vec<uint8> = new Array(0);
	const narrow: TextStyle = { ...STYLE, maxWidth: 140.0 };
	let cache: LineShapes = emptyLineShapes(narrow);
	assert laysOutWhole(
		PROSE, narrow, PLAIN_LINES, noCells, noRuns, noBreaks, TextDirection.Auto, cache,
	);
	const kept = cache.lines[0].shaped;
	const wide: TextStyle = { ...narrow, maxWidth: 300.0 };
	assert laysOutWhole(
		PROSE, wide, PLAIN_LINES, noCells, noRuns, noBreaks, TextDirection.Auto, cache,
	);
	assert cache.lines[0].shaped === kept;
}

test "one line option changed alone wraps every kept line again" {
	const none: Vec<TextRun> = new Array(0);
	const noBreaks: Vec<int32> = new Array(0);
	const noCells: Vec<uint8> = new Array(0);
	const auto = TextDirection.Auto;
	const style: TextStyle = { ...STYLE, maxWidth: 60.0 };
	const changes: LineOptions[] = [
		{ ...PLAIN_LINES, wordBreak: true },
		{ ...PLAIN_LINES, maxLines: 3 },
	];
	let cache: LineShapes = emptyLineShapes(style);
	for (const options of changes) {
		assert laysOutWhole(PROSE, style, PLAIN_LINES, noCells, none, noBreaks, auto, cache);
		const plainWidth: float32 = reused.width;
		const plainRows: int32 = reused.lines.length as int32;
		assert laysOutWhole(PROSE, style, options, noCells, none, noBreaks, auto, cache);
		assert reused.width != plainWidth || (reused.lines.length as int32) != plainRows;
	}
}

test "a clamp follows the rows above and the text below, though its own line is kept" {
	const none: Vec<TextRun> = new Array(0);
	const noBreaks: Vec<int32> = new Array(0);
	const noCells: Vec<uint8> = new Array(0);
	const style: TextStyle = { ...STYLE, maxWidth: 120.0 };
	const texts: string[] = [
		"alpha beta gamma delta epsilon", "alpha beta gamma delta epsilon\nbelow",
		"above\nalpha beta gamma delta epsilon", "one\ntwo\nthree", "one\ntwo\nthree\n\n",
		"one\ntwo\nthree\n\nfour", PROSE,
	];
	for (const truncate of [Truncate.End, Truncate.None, Truncate.Start, Truncate.Middle]) {
		let cache: LineShapes = emptyLineShapes(style);
		for (const rows of [3, 2, 1, 3]) {
			const options: LineOptions = { ...PLAIN_LINES, truncate: truncate, maxLines: rows };
			for (const text of texts) {
				assert laysOutWhole(
					text, style, options, noCells, none, noBreaks, TextDirection.Auto, cache,
				);
				assert (reused.lines.length as int32) <= rows;
			}
		}
	}
}

test "a line height change alone lays every kept line out again" {
	const none: Vec<TextRun> = new Array(0);
	const noBreaks: Vec<int32> = new Array(0);
	const noCells: Vec<uint8> = new Array(0);
	const auto = TextDirection.Auto;
	let cache: LineShapes = emptyLineShapes(STYLE);
	for (const height of [0.0 as float32, 40.0, 12.0, 0.0]) {
		const style: TextStyle = { ...STYLE, maxWidth: 160.0, lineHeight: height };
		assert laysOutWhole(PROSE, style, PLAIN_LINES, noCells, none, noBreaks, auto, cache);
		assert height == 0.0 || reused.lineHeight == height && reused.lines[1].top == height;
	}
}

test "a grid of cells per byte lays out per line as the whole grid" {
	const noRuns: Vec<TextRun> = new Array(0);
	const noBreaks: Vec<int32> = new Array(0);
	const grid: LineOptions = { ...PLAIN_LINES, forceWidth: 9.0 };
	const text: string = "$ ls -la\ntotal 48\ndrwxr-xr-x  2 user  staff  64 Oct 29 .\n";
	let cache: LineShapes = emptyLineShapes(STYLE);
	const cells: Vec<uint8> = oneCellEach(text);
	assert laysOutWhole(text, STYLE, grid, cells, noRuns, noBreaks, TextDirection.Auto, cache);
	const wrapping: TextStyle = { ...STYLE, maxWidth: 200.0 };
	assert laysOutWhole(text, wrapping, grid, cells, noRuns, noBreaks, TextDirection.Auto, cache);
}

test "a plain single hard line keeps cached glyphs unaligned while its result owns the alignment" {
	const text = "one plain hard line with several wrapped rows";
	const noRuns: Vec<TextRun> = [];
	const noBreaks: Vec<int32> = [];
	const noCells: Vec<uint8> = [];
	const base: TextStyle = { ...STYLE, maxWidth: 120.0 };
	let cache = emptyLineShapes(base);
	for (const align of [Align.Right, Align.Center, Align.MultilineRight, Align.Left]) {
		const style: TextStyle = { ...base, align };
		for (const truncate of [Truncate.None, Truncate.End, Truncate.Middle]) {
			const options: LineOptions = { ...PLAIN_LINES, truncate };
			assert laysOutWhole(
				text, style, options, noCells, noRuns, noBreaks,
				TextDirection.Auto, cache,
			);
			assert cache.lines.length == 1;
			assert cache.lines[0].wrap.glyphs[0].x == 0.0;
			assert cache.lines[0].wrap.rows[0].x == 0.0;
		}
	}
}

test "a single hard line with empty style runs remaps the run indices" {
	const text = "one hard line";
	const noBreaks: Vec<int32> = [];
	const noCells: Vec<uint8> = [];
	const runs: Vec<TextRun> = [
		runOf(0, DEFAULT_FONT),
		runOf(4, DEFAULT_FONT),
		runOf(0, DEFAULT_FONT),
		runOf(9, DEFAULT_FONT),
	];
	let cache = emptyLineShapes(STYLE);
	assert laysOutWhole(
		text, STYLE, PLAIN_LINES, noCells, runs, noBreaks,
		TextDirection.Auto, cache,
	);
	assert reused.glyphs[0].run == 1;
	assert reused.glyphs[4].run == 3;
}

when (voidBidi) {
	const HEBREW_FACE: string = "tests/fonts/notoSansHebrewSubset.ttf";
	const MIXED: string = "plain line\n\u{5E9}\u{5DC}\u{5D5}\u{5DD} (12) end\n\n34 digits\n";

	test "BiDi rows per line equal the rows of the whole text" {
		holdFontFile(HEBREW_FACE);
		const added = addFont(HEBREW_FACE);
		assert added.ok;
		const style: TextStyle = { ...STYLE, font: added.value };
		const noRuns: Vec<TextRun> = new Array(0);
		const noBreaks: Vec<int32> = new Array(0);
		const noCells: Vec<uint8> = new Array(0);
		for (const direction of [TextDirection.Auto, TextDirection.Rtl, TextDirection.Ltr]) {
			let cache: LineShapes = emptyLineShapes(style);
			assert laysOutWhole(
				MIXED, style, PLAIN_LINES, noCells, noRuns, noBreaks, direction, cache,
			);
			assert laysOutWhole(
				MIXED, style, PLAIN_LINES, noCells, noRuns, noBreaks, direction, cache,
			);
			assert laysOutWhole(
				"plain line\n34 digits", style, PLAIN_LINES, noCells, noRuns, noBreaks, direction,
				cache,
			);
		}
	}
}
