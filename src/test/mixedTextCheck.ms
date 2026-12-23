import { DEFAULT_FONT, fontFace } from "../void2d/font";
import { decorationMetrics } from "../void2d/face";
import { Align, LineBox, NO_GLYPH, TextRun, Truncate } from "../void2d/textLayout";
import { labelTexts } from "../void2d/labelText";
import { Bounds2D, Color, rgba } from "../void2d/types";
import { NodeRef, Scene2D } from "../void2d/node";
import "../void2d/scene";
import { textBox, textHeight, textWidth, xForIndex } from "../void2d/render";
import { approx } from "./helpers";

const s: Scene2D = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
const WHITE: Color = rgba(1.0, 1.0, 1.0, 1.0);

function run(len: int32, size: float32): TextRun {
	return { len: len, font: DEFAULT_FONT, size: size, color: WHITE };
}

function icon(width: float32, ascent: float32, descent: float32): TextRun {
	return { ...run(1, 0.0), box: { width: width, ascent: ascent, descent: descent } };
}

function of(text: string, runs: TextRun[]): NodeRef {
	const n = s.add(s.label(text, 16.0, WHITE));
	n.setTextRuns(runs);
	return n;
}

function plain(text: string, size: float32): NodeRef {
	return s.add(s.label(text, size, WHITE));
}

// How far the pen moves over the text, its trailing spaces included, which textWidth leaves out.
function advanceOf(text: string, size: float32): float32 {
	return plain(text, size).xForIndex(text.length as int32);
}

function boxIn(n: NodeRef, run: int32): Bounds2D {
	const at = n.textBox(run);
	if (at === null) {
		console.log(`mixedTextCheck: run ${run} has no box`);
		unreachable;
	}
	return at;
}

test "a run of its own size lays out as a label of that size" {
	const mixed = of("small LARGE", [run(6, 0.0), run(5, 40.0)]);
	assert approx(mixed.textWidth(), advanceOf("small ", 16.0) + advanceOf("LARGE", 40.0));
	for (const g of mixed.textLayout().glyphs) {
		assert g.size == (g.index < 6 ? 16.0 : 40.0);
	}
	assert mixed.textHeight() == plain("LARGE", 40.0).textHeight();
	assert of("LARGE", [run(5, 40.0)]).textHeight() == plain("LARGE", 40.0).textHeight();
}

test "each line is as tall as its own largest run, and its runs share one baseline" {
	const n = of("one\nTWO three\nfour", [run(4, 0.0), run(3, 32.0), run(11, 0.0)]);
	const small: LineBox = plain("x", 16.0).textLayout().lines[0];
	const large: LineBox = plain("x", 32.0).textLayout().lines[0];
	const rows = n.textLayout().lines;
	assert rows[0].height == small.height && rows[2].height == small.height;
	assert rows[1].height == large.height;
	assert rows[1].baseline == rows[1].top + large.baseline;
	assert rows[2].top == rows[0].height + rows[1].height;
}

test "a smaller run leaves the line at the label's own height" {
	const n = of("name note", [run(5, 0.0), run(4, 9.0)]);
	assert n.textHeight() == plain("name note", 16.0).textHeight();
	assert n.textWidth() < plain("name note", 16.0).textWidth();
}

test "a set line height holds with a larger run and a taller box in the line" {
	const n = of("a\u{FFFC}B", [run(1, 0.0), icon(20.0, 60.0, 10.0), run(1, 48.0)]);
	n.setLineHeight(20.0);
	assert n.textHeight() == 20.0;
}

test "an underline takes the thickness and place of its run's size" {
	const n = of("ab", [
		{ ...run(1, 0.0), underline: WHITE }, { ...run(1, 48.0), underline: WHITE },
	]);
	const line: LineBox = n.textLayout().lines[0];
	const drawn = labelTexts[s.payloads[n.id.index]].decorations;
	const large = decorationMetrics(fontFace(DEFAULT_FONT), 48.0);
	assert (drawn.length as int32) == 2;
	assert drawn[0].h == decorationMetrics(fontFace(DEFAULT_FONT), 16.0).underlineThickness;
	assert drawn[1].h == large.underlineThickness;
	assert approx(drawn[1].y, line.baseline + large.underlineTop);
}

test "a box keeps its room in the line and draws nothing" {
	const n = of("take \u{FFFC} now", [run(5, 0.0), icon(24.0, 30.0, 6.0), run(4, 0.0)]);
	const before: float32 = advanceOf("take ", 16.0);
	assert approx(n.textWidth(), before + 24.0 + advanceOf(" now", 16.0));
	const line: LineBox = n.textLayout().lines[0];
	assert line.baseline == 30.0 && line.height >= 36.0;
	const at: Bounds2D = boxIn(n, 1);
	assert approx(at.xMin, before) && approx(at.xMax, before + 24.0);
	assert at.yMin == line.baseline - 30.0 && at.yMax == line.baseline + 6.0;
	assert n.textLayout().glyphs[5].glyph == NO_GLYPH;
}

test "a line that ends in a box is as wide as the box's far edge, and is centred by it" {
	const n = of("ab\u{FFFC}", [run(2, 0.0), icon(30.0, 10.0, 0.0)]);
	assert n.textWidth() == boxIn(n, 1).xMax;
	n.setMaxWidth(200.0).setTextAlign(Align.Center);
	assert approx(boxIn(n, 1).xMax, 200.0 - n.textLayout().lines[0].x);
	n.setMaxWidth(boxIn(n, 1).xMax - boxIn(n, 1).xMin + 4.0).setTruncate(Truncate.End);
	assert n.textBox(1) === null;
}

test "a box cut away has no place even where the ellipsis takes its run" {
	const n = of("\u{FFFC}", [icon(90.0, 10.0, 0.0)]);
	n.setMaxWidth(40.0).setTruncate(Truncate.End);
	assert n.textLayout().glyphs[0].codepoint != 0xFFFC;
	assert n.textBox(0) === null;
}

test "the caret stands on either side of a box and a click picks the nearer" {
	const n = of("a\u{FFFC}b", [run(1, 0.0), icon(40.0, 10.0, 0.0), run(1, 0.0)]);
	const at: Bounds2D = boxIn(n, 1);
	assert n.xForIndex(1) == at.xMin && n.xForIndex(2) == at.xMax;
	assert n.indexAt(at.xMin + 10.0, 5.0) == 1;
	assert n.indexAt(at.xMin + 30.0, 5.0) == 2;
}

test "a line may break before and after a box, and a box moves whole" {
	const n = of("aaa\u{FFFC}bbb", [run(3, 0.0), icon(50.0, 20.0, 0.0), run(3, 0.0)]);
	n.setMaxWidth(60.0);
	const rows = n.textLayout().lines;
	assert (rows.length as int32) == 3;
	assert rows[1].indexStart == 3 && rows[1].indexEnd == 4;
	assert boxIn(n, 1).xMin == 0.0 && boxIn(n, 1).yMin >= rows[0].height;
}

test "a box that truncation or a row limit cut away has no place" {
	const n = of("a long enough line \u{FFFC}", [run(19, 0.0), icon(10.0, 10.0, 0.0)]);
	n.setMaxWidth(60.0).setTruncate(Truncate.End);
	assert n.textBox(1) === null;
	const rows = of("first\n\u{FFFC}", [run(6, 0.0), icon(10.0, 10.0, 0.0)]);
	assert rows.textBox(1) !== null;
	rows.setMaxLines(1);
	assert rows.textBox(1) === null;
}

test "a box whose picture has no size yet takes no room and shows no glyph" {
	const n = of("a\u{FFFC}b", [run(1, 0.0), icon(0.0, 0.0, 0.0), run(1, 0.0)]);
	assert n.textWidth() == plain("a", 16.0).textWidth() + plain("b", 16.0).textWidth();
	assert n.textLayout().glyphs[1].glyph == NO_GLYPH;
	n.setTextRuns([run(1, 0.0), icon(32.0, 24.0, 0.0), run(1, 0.0)]);
	assert boxIn(n, 1).xMax - boxIn(n, 1).xMin == 32.0;
}

test "two labels of one text and other run sizes do not share a shape" {
	const one = of("alike", [run(5, 20.0)]);
	const other = of("alike", [run(5, 30.0)]);
	assert one.textWidth() == plain("alike", 20.0).textWidth();
	assert other.textWidth() == plain("alike", 30.0).textWidth();
	other.setTextRuns([run(5, 20.0)]);
	assert other.textWidth() == one.textWidth();
}
