import {
	glyphIndex,
	glyphAdvance,
	glyphKern,
	faceMetrics,
	glyphInkBox,
} from "../void2d/face";
import {
	TextLayout,
	TextStyle,
	TextRun,
	Align,
	Truncate,
	LineOptions,
	WrapAffinity,
	PLAIN_LINES,
	NO_CHARACTER,
	NO_GLYPH,
	wrapText,
	TAB_STOP_SPACES,
	setTextShaping,
	textShapingOn,
} from "../void2d/textLayout";
import {
	DEFAULT_FONT_FAMILY,
	FontId,
	DEFAULT_FONT,
	FontStyle,
	SizeAdjust,
	addFont,
	addFallbackFont,
	resolveFont,
	fontFace,
	fallbackProbes,
} from "../void2d/font";
import { rgba } from "../void2d/types";
import { approx } from "./helpers";
import { laid, laidRuns, shapedOf, widthOf } from "./layoutHelpers";
import { glyphLookups } from "../void2d/face";
import { holdFontFile } from "./fontFile";

function held(path: string): string {
	holdFontFile(path);
	return path;
}

let loadedFont: FontId = DEFAULT_FONT;
let fontLoaded: boolean = false;

function style(): TextStyle {
	if (!fontLoaded) {
		loadedFont = try addFont(held("assets/font.ttf")) catch DEFAULT_FONT;
		fontLoaded = true;
	}
	return {
		font: loadedFont,
		size: 13.0,
		letterSpacing: 0.0,
		lineSpacing: 0.0,
		maxWidth: 0.0,
		align: Align.Left,
	};
}

function advanceOf(codepoint: int32): float32 {
	const s = style();
	const face = fontFace(s.font);
	return glyphAdvance(face, glyphIndex(face, codepoint), 13.0);
}

function kernOf(left: int32, right: int32): float32 {
	const s = style();
	const face = fontFace(s.font);
	return glyphKern(face, glyphIndex(face, left), glyphIndex(face, right), 13.0);
}

test "a pair is laid out by float advance plus its GPOS kern, never rounded" {
	const l = laid("AV", style());
	const kerned: float32 = advanceOf("A".code) + kernOf("A".code, "V".code);
	const expected: float32 = kerned + advanceOf("V".code);
	assert (l.glyphs.length as int32) == 2;
	assert approx(l.glyphs[1].x, kerned);
	assert approx(l.width, expected);
	assert l.width != Math.floor(l.width);
}

test "letter spacing is added after every glyph but not after the last" {
	const spaced = laid("AB", { ...style(), letterSpacing: 2.0 });
	const plain = laid("AB", style());
	assert approx(spaced.width, plain.width + 2.0);
}

test "letter spacing goes between graphemes, never between a letter and its mark" {
	const spaced = laid("e\u{301}x", { ...style(), letterSpacing: 4.0 });
	const plain = laid("e\u{301}x", style());
	assert approx(spaced.glyphs[1].x, plain.glyphs[1].x);
	assert approx(spaced.glyphs[2].x, plain.glyphs[2].x + 4.0);
}

test "a trailing space hangs outside the line width" {
	const hung = laid("ab ", style());
	assert approx(hung.width, laid("ab", style()).width);
}

test "wrapping breaks at the last space that fits and drops it from both lines" {
	const fits: float32 = widthOf("aa bb", style());
	const l = laid("aa bb cc", { ...style(), maxWidth: fits });
	assert (l.lines.length as int32) == 2;
	assert l.splitText("aa bb cc") == "aa bb\ncc";
	assert approx(l.lines[0].width, fits);
	assert l.glyphs[l.lines[1].firstGlyph].x == 0.0;
	assert l.glyphs[l.lines[1].firstGlyph].line == 1;
}

test "a width a hair short of the line moves the last word down" {
	const fits: float32 = widthOf("aa bb", style());
	const short: float32 = fits - (0.01 as float32);
	const l = laid("aa bb", { ...style(), maxWidth: short });
	assert l.splitText("aa bb") == "aa\nbb";
}

test "a word wider than the box overflows on its own line rather than splitting" {
	const l = laid("abcdefgh ij", { ...style(), maxWidth: 5.0 });
	assert l.splitText("abcdefgh ij") == "abcdefgh\nij";
	assert l.lines[0].width > 5.0;
}

test "ideographs wrap between any two, with no space to break at" {
	const two: float32 = widthOf("你好", style());
	const l = laid("你好世界", { ...style(), maxWidth: two });
	assert l.splitText("你好世界") == "你好\n世界";
	assert l.lines[1].charStart == 2;
}

test "a word of any alphabet stays whole, as UAX #14 keeps it" {
	const greek: string = "Ελληνικά κείμενα";
	const word: float32 = widthOf("Ελληνικά", style());
	const l = laid(greek, { ...style(), maxWidth: word });
	assert l.splitText(greek) == "Ελληνικά\nκείμενα";
}

test "a path wraps after a slash, and closing punctuation stays on its word" {
	const path: string = "src/void2d/text";
	const fits: float32 = widthOf("src/void2d", style());
	const l = laid(path, { ...style(), maxWidth: fits });
	assert l.splitText(path) == "src/\nvoid2d/\ntext";
	const shout: string = "ok plz!";
	const p = laid(shout, { ...style(), maxWidth: widthOf("ok plz", style()) });
	assert p.splitText(shout) == "ok\nplz!";
}

test "calcTextWidth ignores the wrap width" {
	const wrapped: TextStyle = { ...style(), maxWidth: 5.0 };
	assert approx(widthOf("aa bb", wrapped), laid("aa bb", style()).width);
}

test "a newline is a hard break, and a trailing one opens an empty line" {
	const l = laid("ab\ncd\n", style());
	assert (l.lines.length as int32) == 3;
	assert l.lines[1].charStart == 3;
	assert l.lines[2].glyphCount == 0;
	assert l.splitText("ab\ncd\n") == "ab\ncd\n";
}

test "the empty line after a trailing newline sits at the end of the text" {
	const l = laid("ab\n", style());
	assert (l.lines.length as int32) == 2;
	assert l.lines[1].byteStart == 3;
	assert l.lines[1].byteEnd == 3;
	assert l.lines[1].indexStart == 3 && l.lines[1].indexEnd == 3;
	assert l.indexAt(50.0, l.lines[1].top + 1.0) == 3;
	assert approx(l.xForIndex(3), l.lines[1].x);
}

test "lines advance by the line height plus lineSpacing in pixels" {
	const s: TextStyle = { ...style(), lineSpacing: 4.0 };
	const l = laid("a\nb", s);
	const m = faceMetrics(fontFace(s.font), 13.0);
	const lineHeight: float32 = m.ascent + m.descent + m.lineGap;
	assert approx(l.lineHeight, lineHeight);
	assert approx(l.lines[1].top, lineHeight + 4.0);
	assert approx(l.lines[1].baseline, lineHeight + 4.0 + m.ascent);
	assert approx(l.height, 2.0 * lineHeight + 4.0);
}

test "Center and Right with no maxWidth align each line about the origin, as h2d does" {
	const l = laid("abc\na", { ...style(), align: Align.Center });
	assert approx(l.lines[0].x, -l.lines[0].width * 0.5);
	assert approx(l.lines[1].x, -l.lines[1].width * 0.5);
	assert approx(l.glyphs[l.lines[1].firstGlyph].x, l.lines[1].x);
	const r = laid("abc\na", { ...style(), align: Align.Right });
	assert approx(r.lines[1].x, -r.lines[1].width);
}

test "Center and Right with a maxWidth align each line inside it" {
	const box: float32 = 200.0;
	const c = laid("abc\na", { ...style(), maxWidth: box, align: Align.Center });
	assert approx(c.lines[0].x, (box - c.lines[0].width) * 0.5);
	assert approx(c.lines[1].x, (box - c.lines[1].width) * 0.5);
	const r = laid("abc\na", { ...style(), maxWidth: box, align: Align.Right });
	assert approx(r.lines[1].x, box - r.lines[1].width);
	assert approx(r.glyphs[r.lines[1].firstGlyph].x, r.lines[1].x);
}

test "the Multiline aligns work inside the widest line" {
	const c = laid("abc\na", { ...style(), align: Align.MultilineCenter });
	assert approx(c.lines[0].x, 0.0);
	assert approx(c.lines[1].x, (c.width - c.lines[1].width) * 0.5);
	const r = laid("abc\na", { ...style(), align: Align.MultilineRight });
	assert approx(r.lines[1].x, r.width - r.lines[1].width);
	const left = laid("abc\na", { ...style(), align: Align.Left });
	assert left.lines[1].x == 0.0;
}

test "multi-byte text keeps byte ranges, and the caret counts UTF-16 units" {
	const l = laid("é漢b", style());
	assert (l.glyphs.length as int32) == 3;
	assert l.glyphs[0].codepoint == 0xE9;
	assert l.glyphs[1].codepoint == 0x6F22;
	assert l.glyphs[1].byteStart == 2;
	assert l.glyphs[1].byteEnd == 5;
	assert l.glyphs[2].charIndex == 2;
	assert l.glyphs[1].index == 1 && l.glyphs[2].index == 2;
	assert approx(l.xForIndex(1), l.glyphs[1].x);
	assert approx(l.xForIndex(3), l.width);
	assert l.indexAt(l.glyphs[2].x + 0.1, 0.0) == 2;
	assert l.indexAt(1000.0, 0.0) == 3;
}

test "splitText cuts wrapped lines by byte range, so an astral codepoint stays whole" {
	const fits: float32 = widthOf("a😀 bb", style());
	const l = laid("a😀 bb cc", { ...style(), maxWidth: fits });
	assert (l.lines.length as int32) == 2;
	assert l.splitText("a😀 bb cc") == "a😀 bb\ncc";
}

test "an empty string is one empty line one line tall" {
	const l = laid("", style());
	assert (l.lines.length as int32) == 1;
	assert l.width == 0.0;
	assert approx(l.height, l.lineHeight);
}

test "a carriage return draws nothing, advances nothing and breaks the kerning pair" {
	const l = laid("AV\rV", style());
	assert (l.glyphs.length as int32) == 4;
	assert l.glyphs[2].glyph == NO_GLYPH && l.glyphs[2].advance == 0.0;
	assert approx(l.glyphs[3].x, l.glyphs[2].x);
	assert approx(l.glyphs[2].x, l.glyphs[1].x + advanceOf("V".code));
}

test "a variation selector after a letter takes no glyph and no advance" {
	for (const selector of ["\u{FE0E}", "\u{FE0F}"]) {
		const l = laid(`A${selector}`, style());
		assert (l.glyphs.length as int32) == 2;
		assert l.glyphs[0].glyph != NO_GLYPH && l.glyphs[0].clusterStart;
		assert l.glyphs[1].glyph == NO_GLYPH && l.glyphs[1].advance == 0.0;
		assert !l.glyphs[1].clusterStart;
		assert approx(l.width, advanceOf("A".code));
	}
}

function unshapedLayout(text: string): TextLayout {
	const was: boolean = textShapingOn();
	setTextShaping(false);
	const l = laid(text, style());
	setTextShaping(was);
	return l;
}

test "a joiner takes no glyph, no advance and no kerning pair across it" {
	assert kernOf("A".code, "V".code) != 0.0;
	for (const joiner of ["\u{200D}", "\u{200C}"]) {
		const l = unshapedLayout(`A${joiner}V`);
		assert (l.glyphs.length as int32) == 3;
		assert l.glyphs[1].glyph == NO_GLYPH && l.glyphs[1].advance == 0.0;
		assert approx(l.glyphs[2].x, advanceOf("A".code));
		assert approx(l.width, advanceOf("A".code) + advanceOf("V".code));
	}
}

test "an ignorable cluster member leaves letter spacing where the bare letters put it" {
	const marked = laid("A\u{FE0F}B", { ...style(), letterSpacing: 4.0 });
	const bare = laid("AB", { ...style(), letterSpacing: 4.0 });
	assert approx(marked.glyphs[2].x, bare.glyphs[1].x);
	assert approx(marked.width, bare.width);
}

const SYMBOL_TEXT: string = "tests/fonts/textSymbol.ttf";
const SYMBOL_COLOUR: string = "tests/fonts/sbixSynthetic.ttf";
const BARE_PRIMARY: string = "tests/fonts/zeroLineHeight.ttf";

function symbolStyle(): TextStyle {
	const primary: FontId = try addFont(held(BARE_PRIMARY)) catch DEFAULT_FONT;
	addFallbackFont(primary, held(SYMBOL_COLOUR));
	addFallbackFont(primary, held(SYMBOL_TEXT));
	return { ...style(), font: primary };
}

function faceAt(path: string): int32 {
	return fontFace(try addFont(held(path)) catch DEFAULT_FONT);
}

test "a selector steers its base to the face of that presentation, whatever the fallback order" {
	const s = symbolStyle();
	const text = faceAt(SYMBOL_TEXT);
	const colour = faceAt(SYMBOL_COLOUR);
	assert laid("\u{2764}", s).glyphs[0].face == text;
	assert laid("\u{2764}\u{FE0E}", s).glyphs[0].face == text;
	assert laid("\u{2764}\u{FE0F}", s).glyphs[0].face == colour;
	assert laid("\u{1F600}", s).glyphs[0].face == colour;
	assert laid("\u{1F600}\u{FE0E}", s).glyphs[0].face == text;
	assert laid("\u{1F600}\u{FE0F}", s).glyphs[0].face == colour;
}

test "a selector draws nothing of its own and shares its base's face" {
	const l = laid("\u{2764}\u{FE0F}", symbolStyle());
	assert (l.glyphs.length as int32) == 2;
	assert l.glyphs[0].glyph != NO_GLYPH && l.glyphs[1].glyph == NO_GLYPH;
	assert l.glyphs[1].face == l.glyphs[0].face;
}

test "the parts of a joined sequence need not match the base's presentation" {
	const l = laid("\u{2764}\u{200D}\u{1F44D}", symbolStyle());
	const colour = faceAt(SYMBOL_COLOUR);
	assert (l.glyphs.length as int32) == 3;
	assert l.glyphs[0].face == colour && l.glyphs[2].face == colour;
	assert l.glyphs[1].glyph == NO_GLYPH;
}

test "a tab advances to the next stop, counted in spaces from the line start" {
	const stop: float32 = (TAB_STOP_SPACES as float32) * advanceOf(32);
	const l = laid("ab\tc\t\td", style());
	assert l.glyphs[2].glyph == NO_GLYPH;
	assert approx(l.glyphs[3].x, stop);
	assert approx(l.glyphs[6].x, 3.0 * stop);
	assert approx(l.width, 3.0 * stop + advanceOf("d".code));
}

test "a tab already on a stop moves a whole stop, and a trailing one adds no width" {
	const stop: float32 = (TAB_STOP_SPACES as float32) * advanceOf(32);
	const l = laid("\t\tx\t", style());
	assert approx(l.glyphs[2].x, 2.0 * stop);
	assert approx(l.width, 2.0 * stop + advanceOf("x".code));
}

test "control characters never probe the fallback faces" {
	const id: FontId = try addFont(held("assets/font.ttf")) catch DEFAULT_FONT;
	assert id != DEFAULT_FONT;
	const fresh: TextStyle = { ...style(), font: id };
	laid("x", fresh);
	const before: int32 = fallbackProbes();
	laid("x\t\r\u0001\u001B\u001F\u007Fx", fresh);
	assert fallbackProbes() == before;
}

function runOf(len: int32, font: FontId): TextRun {
	const clear = rgba(0.0, 0.0, 0.0, 0.0);
	return {
		len: len, font: font, color: rgba(1.0, 1.0, 1.0, 1.0), background: clear,
		underline: clear, strikethrough: clear,
	};
}

const INK = rgba(0.3, 0.6, 0.9, 1.0);

test "a run boundary splits the kerning pair, as a style change splits GPUI's shaping run" {
	const whole = laid("AV", style());
	assert whole.glyphs[1].x < advanceOf("A".code) - 0.5;
	const runs: TextRun[] = [
		runOf(1, style().font), { ...runOf(1, style().font), color: INK },
	];
	const split = laidRuns("AV", style(), runs);
	assert approx(split.glyphs[1].x, advanceOf("A".code));
	assert split.glyphs[0].run == 0 && split.glyphs[1].run == 1;
}

test "a run that changes only the background keeps the kerning pair, as GPUI's font runs do" {
	const whole = laid("AV", style());
	const runs: TextRun[] = [
		runOf(1, style().font), { ...runOf(1, style().font), background: INK },
	];
	const marked = laidRuns("AV", style(), runs);
	assert marked.glyphs[1].x == whole.glyphs[1].x && marked.width == whole.width;
	assert marked.glyphs[0].run == 0 && marked.glyphs[1].run == 1;
}

test "indices count UTF-16 units, so an astral codepoint spans two" {
	const font: FontId = style().font;
	const runs: TextRun[] = [runOf(1, font), runOf(2, font), runOf(1, font)];
	const l = laidRuns("a\u{1F600}b", style(), runs);
	assert l.glyphs[0].index == 0 && l.glyphs[1].index == 1 && l.glyphs[2].index == 3;
	assert l.glyphs[1].run == 1 && l.glyphs[2].run == 2;
	assert l.lines[0].indexStart == 0 && l.lines[0].indexEnd == 4;
}

test "a run draws in its own font" {
	const bold = resolveFont({
		family: DEFAULT_FONT_FAMILY, weight: 700, style: FontStyle.Normal, features: [], fallbacks: [],
		sizeAdjust: SizeAdjust.None,
	});
	assert bold.ok;
	if (!bold.ok) { return; }
	const runs: TextRun[] = [runOf(1, style().font), runOf(1, bold.value)];
	const l = laidRuns("HH", style(), runs);
	assert l.glyphs[0].face == fontFace(style().font);
	assert l.glyphs[1].face == fontFace(bold.value);
}

function wrapped(text: string, width: float32, options: LineOptions): TextLayout {
	const noRuns: TextRun[] = [];
	const noBreaks: int32[] = [];
	const wide: TextStyle = { ...style(), maxWidth: width };
	return wrapText(shapedOf(text, wide, noRuns, noBreaks), wide, options);
}

test "End truncation keeps what fits beside an ellipsis" {
	const room: float32 = widthOf("abcde", style());
	const l = wrapped("abcdefghij", room, { ...PLAIN_LINES, truncate: Truncate.End });
	const last: int32 = (l.glyphs.length as int32) - 1;
	assert (l.lines.length as int32) == 1;
	assert l.glyphs[last].codepoint == 0x2026;
	assert l.glyphs[0].codepoint == "a".code;
	assert l.lines[0].width <= room;
	assert l.glyphs[last].index == l.glyphs[last - 1].index + 1;
}

test "truncation keeps a cluster only when its marks fit too" {
	const room: float32 = 36.0;
	const l = wrapped("ae\u{20DD}xyz", room, { ...PLAIN_LINES, truncate: Truncate.End });
	assert l.lines[0].width <= room;
}

test "End truncation trims the spaces and punctuation before its ellipsis, as GPUI does" {
	const room: float32 = widthOf("hello, w", style());
	const l = wrapped("hello, world", room, { ...PLAIN_LINES, truncate: Truncate.End });
	const last: int32 = (l.glyphs.length as int32) - 1;
	assert l.glyphs[last].codepoint == 0x2026;
	assert l.glyphs[last - 1].codepoint == "o".code;
}

test "Middle truncation gives two thirds of the room to the front, as GPUI's does" {
	const room: float32 = widthOf("aaaaaaaaaaaa\u{2026}", style()) + 0.5;
	const middle: LineOptions = { ...PLAIN_LINES, truncate: Truncate.Middle };
	const l = wrapped("aaaaaaaaaaaaaaaaaaaaaaaa", room, middle);
	let head: int32 = 0;
	while (l.glyphs[head].codepoint != 0x2026) { head = head + 1; }
	const tail: int32 = (l.glyphs.length as int32) - head - 1;
	assert head == 8 && tail == 4;
}

test "Start truncation keeps the end, Middle keeps both ends" {
	const room: float32 = widthOf("abcde", style());
	const start = wrapped("abcdefghij", room, { ...PLAIN_LINES, truncate: Truncate.Start });
	assert start.glyphs[0].codepoint == 0x2026;
	assert start.glyphs[(start.glyphs.length as int32) - 1].codepoint == "j".code;
	assert start.lines[0].width <= room + 0.01;
	const middle = wrapped("abcdefghij", room, { ...PLAIN_LINES, truncate: Truncate.Middle });
	const count: int32 = middle.glyphs.length as int32;
	assert middle.glyphs[0].codepoint == "a".code;
	assert middle.glyphs[count - 1].codepoint == "j".code;
	let dots: int32 = 0;
	for (const g of middle.glyphs) { if (g.codepoint == 0x2026) { dots = dots + 1; } }
	assert dots == 1 && middle.lines[0].width <= room + 0.01;
	const fits = wrapped("abc", room, { ...PLAIN_LINES, truncate: Truncate.End });
	assert (fits.glyphs.length as int32) == 3;
}

const BROKEN: LineOptions = { ...PLAIN_LINES, wordBreak: true };

test "wordBreak cuts a word wider than the box, and only a word no break opportunity can save" {
	const room: float32 = widthOf("mmmm", style()) + 0.5;
	const text: string = "ab mmmmmmmmm cd";
	const l = wrapped(text, room, BROKEN);
	assert l.splitText(text) == "ab\nmmmm\nmmmm\nm cd";
	for (const line of l.lines) { assert line.width <= room; }
	assert l.lines[1].indexEnd == 7 && l.lines[2].indexStart == 7;
	const roomy = wrapped("aa bb cc", widthOf("aa bb", style()), BROKEN);
	assert roomy.splitText("aa bb cc") == "aa bb\ncc";
}

test "wordBreak never parts a letter from its mark, and keeps a cluster wider than the box whole" {
	const text: string = "e\u{301}e\u{301}e\u{301}";
	const l = wrapped(text, 1.0, BROKEN);
	assert l.splitText(text) == "e\u{301}\ne\u{301}\ne\u{301}";
}

test "wordBreak on a cell grid breaks at the cell the row ends in" {
	const l = wrapped("abcdefg", 30.0, { ...BROKEN, forceWidth: 10.0 });
	assert l.splitText("abcdefg") == "abc\ndef\ng";
}

function clamp(rows: int32, truncate: Truncate): LineOptions {
	return { ...PLAIN_LINES, maxLines: rows, truncate: truncate };
}

function dotsOn(l: TextLayout, li: int32): int32 {
	const line = l.lines[li];
	for (let k = 0; k < line.glyphCount; k++) {
		if (l.glyphs[line.firstGlyph + k].codepoint == 0x2026) { return k; }
	}
	return -1;
}

const WORDS: string = "aa bb cc dd ee ff";

function twoWords(): float32 {
	return widthOf("aa bb", style()) + 1.5;
}

test "maxLines keeps that many rows and ends the last in an ellipsis that fits the box" {
	const room: float32 = twoWords();
	const free = wrapped(WORDS, room, PLAIN_LINES);
	const l = wrapped(WORDS, room, clamp(2, Truncate.End));
	assert (free.lines.length as int32) == 3 && (l.lines.length as int32) == 2;
	assert dotsOn(l, 0) == -1 && l.lines[0].width == free.lines[0].width;
	const last = l.lines[1];
	assert dotsOn(l, 1) == last.glyphCount - 1 && last.width <= room;
	assert l.glyphs[last.firstGlyph].codepoint == "c".code;
	assert approx(l.height, 2.0 * free.lines[0].height);
	const whole = wrapped(WORDS, room, clamp(3, Truncate.End));
	assert (whole.glyphs.length as int32) == (free.glyphs.length as int32) && dotsOn(whole, 2) == -1;
}

test "a clamp of one row truncates as setTruncate alone does, a word wider than the box included" {
	for (const mode of [Truncate.End, Truncate.Start, Truncate.Middle]) {
		const alone = wrapped("abcdefghij", 30.0, { ...PLAIN_LINES, truncate: mode });
		const l = wrapped("abcdefghij", 30.0, clamp(1, mode));
		assert l.glyphs.length == alone.glyphs.length && l.width == alone.width;
		assert dotsOn(l, 0) == dotsOn(alone, 0) && l.lines[0].indexEnd == alone.lines[0].indexEnd;
	}
}

test "Start and Middle elide inside the last row, whose end stays the text's" {
	const room: float32 = twoWords();
	const start = wrapped(WORDS, room, clamp(2, Truncate.Start));
	const middle = wrapped(WORDS, room, clamp(2, Truncate.Middle));
	assert (start.lines.length as int32) == 2 && (middle.lines.length as int32) == 2;
	assert dotsOn(start, 1) == 0 && dotsOn(middle, 1) > 0;
	for (const l of [start, middle]) {
		assert l.glyphs[(l.glyphs.length as int32) - 1].codepoint == "f".code;
		assert l.lines[1].width <= room + 0.01;
	}
}

test "hard rows count too, and only text below the last row puts an ellipsis on it" {
	const cut = wrapped("aa\nbb\ncc", 0.0, clamp(2, Truncate.End));
	assert (cut.lines.length as int32) == 2 && dotsOn(cut, 1) == 2;
	const blank = wrapped("aa\nbb\n \n", 0.0, clamp(2, Truncate.End));
	assert (blank.lines.length as int32) == 2 && dotsOn(blank, 1) == -1;
	const empty = wrapped("aa\n\ncc", 0.0, clamp(2, Truncate.End));
	assert empty.lines[1].glyphCount == 1 && dotsOn(empty, 1) == 0;
	const head = wrapped("aa\nbb", 0.0, clamp(1, Truncate.Start));
	assert dotsOn(head, 0) == 2;
}

test "a click past the ellipsis of a clamp lands where one past setTruncate's does, at the row's end" {
	const room: float32 = twoWords();
	const alone = wrapped(WORDS, room, { ...PLAIN_LINES, truncate: Truncate.End });
	assert alone.indexAt(1000.0, 1.0) == WORDS.length;
	const l = wrapped(WORDS, room, clamp(2, Truncate.End));
	assert (l.lines.length as int32) == 2;
	const last = l.lines[1];
	assert l.indexAt(1000.0, last.top + 1.0) == WORDS.length && last.indexEnd == WORDS.length;
	assert l.lineBoxAt(WORDS.length).top == last.top;
	assert approx(l.xForIndex(WORDS.length), last.width);
}

test "maxLines without a truncation drops the rows below and puts no click in them" {
	const room: float32 = twoWords();
	const l = wrapped(WORDS + "\ngg", room, clamp(2, Truncate.None));
	assert (l.lines.length as int32) == 2 && dotsOn(l, 1) == -1;
	assert l.splitText(WORDS) == "aa bb\ncc dd";
	assert l.indexAt(1000.0, 1000.0) == 11;
}

test "a clamped row leaves room for its hanging indent" {
	const room: float32 = twoWords();
	const l = wrapped(WORDS, room, { ...clamp(2, Truncate.End), hangingIndent: 12.0 });
	assert (l.lines.length as int32) == 2 && l.lines[1].x == 12.0;
	assert 12.0 + l.lines[1].width <= room;
}

test "a clamp on a cell grid cuts at the last cell that fits, with no ellipsis" {
	const l = wrapped("ab cd ef gh", 50.0, { ...clamp(2, Truncate.End), forceWidth: 10.0 });
	assert l.splitText("ab cd ef gh") == "ab cd\nef gh" && dotsOn(l, 1) == -1;
	const cut = wrapped("ab cd ef gh", 50.0, { ...clamp(1, Truncate.End), forceWidth: 10.0 });
	assert cut.splitText("ab cd ef gh") == "ab cd" && dotsOn(cut, 0) == -1;
}

test "a hanging indent moves every continuation line, not the first" {
	const room: float32 = widthOf("aa bb", style());
	const l = wrapped("aa bb cc dd", room, { ...PLAIN_LINES, hangingIndent: 12.0 });
	assert (l.lines.length as int32) >= 2;
	assert l.lines[0].x == 0.0 && l.glyphs[0].x == 0.0;
	assert l.lines[1].x == 12.0;
	assert approx(l.glyphs[l.lines[1].firstGlyph].x, 12.0);
}

test "force_width puts each base on the cell grid and keeps a mark on its base" {
	const l = wrapped("ae\u0301b", 0.0, { ...PLAIN_LINES, forceWidth: 10.0 });
	assert l.glyphs[0].x == 0.0;
	assert l.glyphs[1].x == 10.0;
	assert l.glyphs[3].x == 20.0;
	const plain = laid("ae\u0301b", style());
	assert approx(l.glyphs[2].x - l.glyphs[1].x, plain.glyphs[2].x - plain.glyphs[1].x);
	assert l.lines[0].width == 30.0;
}

test "under force_width a row that ends in a mark ends at its last cell" {
	const l = wrapped("aé", 0.0, { ...PLAIN_LINES, forceWidth: 10.0 });
	assert l.xForIndex(3) == 20.0;
}

function cellRow(): TextStyle {
	return { ...style(), size: 20.0, maxWidth: 944.0 };
}

function laidInCells(text: string): TextLayout {
	const noRuns: TextRun[] = [];
	const noBreaks: int32[] = [];
	const cells: LineOptions = { ...PLAIN_LINES, forceWidth: 8.0 };
	return wrapText(shapedOf(text, cellRow(), noRuns, noBreaks), cellRow(), cells);
}

test "under force_width a row of 118 cells fits 118 cells, whatever the face's advances" {
	const text: string = "word ".repeat(23) + "wor";
	assert widthOf(text, cellRow()) > 944.0;
	const l = laidInCells(text);
	assert (l.lines.length as int32) == 1;
	assert l.lines[0].width == 944.0;
}

test "under force_width a row one cell too long breaks at the space its cells reach" {
	const l = laidInCells("word ".repeat(23) + "word");
	assert (l.lines.length as int32) == 2;
	assert l.lines[0].charEnd == 114 && l.lines[1].charStart == 115;
	assert l.lines[0].width == 912.0;
}

test "under force_width a primary-face glyph wider than its cell keeps its size" {
	const l = laidInCells("Wi");
	const wide = l.glyphs[0];
	const box = glyphInkBox(wide.face, wide.glyph, wide.size);
	assert wide.face == fontFace(cellRow().font);
	assert box[2] - box[0] > 8.0 * 1.25 + 2.0;
	assert wide.size == 20.0;
	assert l.glyphs[1].size == 20.0 && l.glyphs[1].x == 8.0;
	assert l.lines[0].width == 16.0;
}

when (voidShaper) {
	test "under force_width a ligature keeps its size across the cells of the graphemes it consumed" {
		const fixture: FontId = try addFont("tests/fonts/shapeFixture.ttf") catch DEFAULT_FONT;
		const row: TextStyle = { ...cellRow(), font: fixture, size: 25.0 };
		const noRuns: TextRun[] = [];
		const noBreaks: int32[] = [];
		const cells: LineOptions = { ...PLAIN_LINES, forceWidth: 8.0 };
		const l = wrapText(shapedOf("fi", row, noRuns, noBreaks), row, cells);
		const lig = l.glyphs[0];
		const box = glyphInkBox(lig.face, lig.glyph, lig.size);
		assert l.glyphs[1].glyph == NO_GLYPH;
		assert box[2] - box[0] > 8.0 * 1.25 + 1.0;
		assert lig.size == 25.0;
	}
}

test "under force_width a fallback-face glyph wider than its cell and a quarter shrinks to that width" {
	addFallbackFont(cellRow().font, "tests/fonts/NotoSansSC-subset.ttf");
	const l = laidInCells("\u4F60");
	const wide = l.glyphs[0];
	const box = glyphInkBox(wide.face, wide.glyph, wide.size);
	assert wide.face != fontFace(cellRow().font);
	assert wide.size < 20.0;
	assert box[2] - box[0] <= 8.0 * 1.25 + 1.0;
	assert box[2] - box[0] > 8.0 * 1.25 - 2.0;
}

test "under force_width a base after a fallback glyph lands on its cell, like one after a primary glyph" {
	addFallbackFont(cellRow().font, "tests/fonts/NotoSansSC-subset.ttf");
	const noRuns: TextRun[] = [];
	const noBreaks: int32[] = [];
	const cell: float32 = (widthOf("a t", cellRow()) - widthOf("t", cellRow()) + 0.5) / 2.0;
	const cells: LineOptions = { ...PLAIN_LINES, forceWidth: cell };
	const primary = wrapText(shapedOf("a tail", cellRow(), noRuns, noBreaks), cellRow(), cells);
	const fallback = wrapText(shapedOf("\u4F60 tail", cellRow(), noRuns, noBreaks), cellRow(), cells);
	assert fallback.glyphs[0].face != fontFace(cellRow().font);
	assert primary.glyphs[2].codepoint == "t".code && fallback.glyphs[2].codepoint == "t".code;
	assert primary.glyphs[2].x == 2.0 * cell;
	assert fallback.glyphs[2].x == primary.glyphs[2].x;
}

test "under force_width a row holding a taller fallback face keeps the primary face's baseline and height" {
	addFallbackFont(cellRow().font, "tests/fonts/NotoSansSC-subset.ttf");
	const own = faceMetrics(fontFace(cellRow().font), 20.0);
	const noRuns: TextRun[] = [];
	const noBreaks: int32[] = [];
	const cells: LineOptions = { ...PLAIN_LINES, forceWidth: 20.0 };
	const l = wrapText(shapedOf("ab\n\u4F60b", cellRow(), noRuns, noBreaks), cellRow(), cells);
	const fallback = faceMetrics(l.glyphs[2].face, l.glyphs[2].size);
	const height: float32 = own.ascent + own.descent + own.lineGap;
	assert l.glyphs[2].face != fontFace(cellRow().font);
	assert fallback.ascent > own.ascent;
	for (let k = 0; k < 2; k++) {
		assert approx(l.lines[k].height, height);
		assert approx(l.lines[k].baseline - l.lines[k].top, own.ascent);
	}
	assert approx(l.lines[1].top, height);
}

test "a line height centres the font in every row, and a taller fallback face moves neither row nor baseline" {
	addFallbackFont(cellRow().font, "tests/fonts/NotoSansSC-subset.ttf");
	const own = faceMetrics(fontFace(cellRow().font), 20.0);
	const text: string = "ab\n\u4F60\n";
	const natural = laid(text, cellRow());
	assert natural.lines[1].height > natural.lines[0].height;
	for (const height of [40.0 as float32, 12.0]) {
		const l = laid(text, { ...cellRow(), lineHeight: height, lineSpacing: 3.0 });
		assert (l.lines.length as int32) == 3 && l.lineHeight == height;
		for (let k = 0; k < 3; k++) {
			assert l.lines[k].height == height;
			assert approx(l.lines[k].top, (k as float32) * (height + 3.0));
			assert approx(
				l.lines[k].baseline - l.lines[k].top,
				(height - own.ascent - own.descent) / 2.0 + own.ascent,
			);
		}
		assert approx(l.height, 3.0 * height + 6.0);
	}
}

test "splitAt cuts one line without shaping it again" {
	const l = laid("abcdef", style());
	const [left, right] = l.splitAt(3);
	assert (left.glyphs.length as int32) == 3 && (right.glyphs.length as int32) == 3;
	assert right.glyphs[0].x == 0.0 && right.glyphs[0].codepoint == "d".code;
	assert approx(right.glyphs[1].x, l.glyphs[4].x - l.glyphs[3].x);
	assert left.lines[0].indexEnd == 3 && right.lines[0].indexStart == 3;
	assert approx(left.width + right.width, l.width);
}

test "each half of splitAt keeps the bytes of its own text" {
	const text: string = "ab€cd";
	const [left, right] = laid(text, style()).splitAt(3);
	assert left.splitText(text) == "ab€";
	assert right.splitText(text) == "cd";
}

test "a shaping break splits the kerning pair at its index" {
	const noRuns: TextRun[] = [];
	const breaks: int32[] = [1];
	const l = wrapText(shapedOf("AV", style(), noRuns, breaks), style(), PLAIN_LINES);
	assert approx(l.glyphs[1].x, advanceOf("A".code));
}

test "a width change wraps the shaped glyphs again and looks no glyph up" {
	const noRuns: TextRun[] = [];
	const noBreaks: int32[] = [];
	const wide: TextStyle = { ...style(), maxWidth: 400.0 };
	const shaped = shapedOf("aa bb cc dd ee ff", wide, noRuns, noBreaks);
	const one = wrapText(shaped, wide, PLAIN_LINES);
	const room: float32 = widthOf("aa bb", style());
	const before: uint32 = glyphLookups();
	const narrow = wrapText(shaped, { ...wide, maxWidth: room }, PLAIN_LINES);
	assert glyphLookups() == before;
	assert (one.lines.length as int32) == 1 && (narrow.lines.length as int32) > 1;
}

test "a text that fits its width keeps a line per paragraph and finds no break" {
	const noRuns: TextRun[] = [];
	const noBreaks: int32[] = [];
	const wide: TextStyle = { ...style(), maxWidth: widthOf("aa bb", style()) + 1.0 };
	const shaped = shapedOf("aa bb\ncc", wide, noRuns, noBreaks);
	const fits = wrapText(shaped, wide, PLAIN_LINES);
	assert (fits.lines.length as int32) == 2 && (shaped.breaks.length as int32) == 0;
	const room: float32 = widthOf("aa", style()) + 1.0;
	const narrow = wrapText(shaped, { ...wide, maxWidth: room }, PLAIN_LINES);
	assert (narrow.lines.length as int32) == 3 && (shaped.breaks.length as int32) > 0;
}

test "a tab on a wrapped line finds its stop from that line's start" {
	const stop: float32 = (TAB_STOP_SPACES as float32) * advanceOf(32);
	const l = wrapped("aa bb\tc", widthOf("aa", style()) + 1.0, PLAIN_LINES);
	const second = l.lines[1];
	const tab = l.glyphs[second.firstGlyph + 2];
	assert tab.codepoint == 9;
	assert approx(tab.x + tab.advance, stop);
}

test "the caret, the hit test and the line box agree across lines" {
	const room: float32 = widthOf("aa bb", style());
	const l = wrapped("aa bb cc", room, PLAIN_LINES);
	const second = l.lines[1];
	assert second.indexStart == 6;
	assert approx(l.xForIndex(6), l.glyphs[second.firstGlyph].x);
	assert l.lineBoxAt(7).top == second.top;
	assert l.indexAt(0.0, second.top + 1.0) == 6;
	assert l.indexAt(1000.0, second.top + 1.0) == second.indexEnd;
	assert l.indexAt(l.glyphs[1].x + 0.1, 0.0) == 1;
}

test "the character under a point is the one its box holds, not the caret stop nearest to it" {
	const l = wrapped("aa e\u{301}b", widthOf("aa", style()) + 1.0, PLAIN_LINES);
	const second = l.lines[1];
	const y: float32 = second.top + 1.0;
	const b: float32 = l.glyphs[second.firstGlyph + 2].x;
	assert l.characterAt(b - 0.1, y) == 3 && l.indexAt(b - 0.1, y) == 5;
	assert l.characterAt(0.0, y) == 3 && l.characterAt(b, y) == 5;
	assert l.characterAt(0.0, 0.0) == 0;
	for (const x of [-0.1 as float32, second.width]) { assert l.characterAt(x, y) == NO_CHARACTER; }
	for (const off of [-0.1 as float32, l.height]) { assert l.characterAt(1.0, off) == NO_CHARACTER; }
	const empty = laid("a\n", style());
	assert empty.characterAt(0.0, empty.lines[1].top + 1.0) == NO_CHARACTER;
}

test "a point between two spaced letters is on one of them, one on an ellipsis on the text it hides" {
	const spaced = laid("ab", { ...style(), letterSpacing: 4.0 });
	const gap: float32 = spaced.glyphs[0].x + spaced.glyphs[0].advance;
	assert spaced.characterAt(gap + 1.0, 0.0) == 0 && spaced.characterAt(gap + 3.0, 0.0) == 1;
	const l = wrapped("abcdefghij", 40.0, { ...PLAIN_LINES, truncate: Truncate.End });
	const dots = l.glyphs[(l.glyphs.length as int32) - 1];
	assert dots.codepoint == 0x2026 && l.characterAt(dots.x + 1.0, 0.0) == dots.index;
}

test "a wrapped row measures its tabs from its own start" {
	const room: float32 = widthOf("yy\tzz", style()) - 1.0;
	const l = wrapped("xxxxx yy\tzz", room, PLAIN_LINES);
	assert (l.lines.length as int32) == 3;
	for (const line of l.lines) { assert line.width <= room; }
}

test "a tab at size 0 advances nothing and places every glyph at a number" {
	const l = laid("a\tb", { ...style(), size: 0.0 });
	for (const g of l.glyphs) { assert g.x == g.x && g.advance == g.advance; }
	assert l.width == l.width;
}

test "a click past a row that wraps with no separator keeps the caret on that row" {
	const l = wrapped("well-known", widthOf("well-", style()) + 1.0, PLAIN_LINES);
	assert (l.lines.length as int32) == 2;
	const first = l.lines[0];
	assert first.indexEnd == 5 && l.lines[1].indexStart == 5;
	const index: int32 = l.indexAt(1000.0, first.top + 1.0);
	assert index == 5;
	assert l.lineBoxAt(index).top == first.top;
	assert approx(l.xForIndex(index), first.x + first.width);
	assert l.lineBoxAt(index, WrapAffinity.Downstream).top == l.lines[1].top;
	assert l.xForIndex(index, WrapAffinity.Downstream) == l.lines[1].x;
}

test "the row under a click tells the affinity of an index two rows share" {
	const l = wrapped("well-known", widthOf("well-", style()) + 1.0, PLAIN_LINES);
	const lower: float32 = l.lineBoxAt(5, WrapAffinity.Downstream).top;
	assert l.indexAt(1000.0, 1.0) == 5 && 1.0 < lower;
	assert l.indexAt(0.0, lower + 1.0) == 5;
}

test "the index past a last separator is on the empty row below it" {
	const l = laid("a\n", style());
	assert (l.lines.length as int32) == 2;
	for (const affinity of [WrapAffinity.Upstream, WrapAffinity.Downstream]) {
		assert l.lineBoxAt(1, affinity).top == l.lines[0].top;
		assert l.lineBoxAt(2, affinity).top == l.lines[1].top;
	}
	assert l.xForIndex(2) == l.lines[1].x;
}

test "a wrap affinity moves only an index two rows share" {
	const l = wrapped("aa bb\ncc", widthOf("aa", style()) + 1.0, PLAIN_LINES);
	assert (l.lines.length as int32) == 3;
	for (let i = 0; i <= 8; i++) {
		assert l.lineBoxAt(i, WrapAffinity.Downstream).top == l.lineBoxAt(i).top;
		assert l.xForIndex(i, WrapAffinity.Downstream) == l.xForIndex(i);
	}
}
