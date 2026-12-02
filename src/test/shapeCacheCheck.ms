import {
	Align, TextLayout, TextStyle, clearShapeCache, setTextShaping, shapeTextCalls, textShapingOn,
} from "../void2d/textLayout";
import { TextDirection } from "../void2d/textDirection";
import { DEFAULT_FONT, FontId, addFont, setFaceResolver } from "../void2d/font";
import {
	allocateLabelText, beginGlyphFrame, labelTexts, releaseLabelText, setLabelDirection, shapeLabel,
} from "../void2d/labelText";

const LABELS: int32 = 5;
const WIDE: float32 = 0.0;
const NARROW: float32 = 80.0;
const HEBREW: string[] = [
	"\u{5D0}\u{5D1}", "\u{5D2}\u{5D3}", "\u{5D4}\u{5D5}", "\u{5D6}\u{5D7}", "\u{5D8}\u{5D9}",
	"\u{5DA}\u{5DB}", "\u{5DC}\u{5DD}", "\u{5DE}\u{5DF}",
];

function styleOf(font: FontId, maxWidth: float32): TextStyle {
	return {
		font: font, size: 13.0, letterSpacing: 0.0, lineSpacing: 0.0, maxWidth: maxWidth,
		align: Align.Left,
	};
}

function oneLine(k: int32): string { return `the quick brown fox jumps over row ${k}`; }

function twoLines(k: int32): string { return `${oneLine(k)}\n${oneLine(k + 1)}\nlast line`; }

function mixedLine(k: int32): string {
	return `abc ${HEBREW[k]} def ${HEBREW[k + 1]} ghi ${k}`;
}

function sameLayout(a: TextLayout, b: TextLayout): boolean {
	if (a.glyphs.length != b.glyphs.length || a.lines.length != b.lines.length) { return false; }
	for (let k: int32 = 0; k < (a.glyphs.length as int32); k++) {
		const x = a.glyphs[k];
		const y = b.glyphs[k];
		if (x.face != y.face || x.glyph != y.glyph || x.size != y.size || x.x != y.x ||
			x.advance != y.advance || x.line != y.line || x.charIndex != y.charIndex ||
			x.index != y.index) {
			return false;
		}
	}
	for (let k: int32 = 0; k < (a.lines.length as int32); k++) {
		const x = a.lines[k];
		const y = b.lines[k];
		if (x.firstGlyph != y.firstGlyph || x.glyphCount != y.glyphCount || x.x != y.x ||
			x.top != y.top || x.baseline != y.baseline || x.height != y.height ||
			x.width != y.width) {
			return false;
		}
	}
	if (a.bidi.levels.length != b.bidi.levels.length || a.bidi.lineLevels.length != b.bidi.lineLevels.length) {
		return false;
	}
	for (let k: int32 = 0; k < (a.bidi.levels.length as int32); k++) {
		if (a.bidi.levels[k] != b.bidi.levels[k] || a.bidi.logicalX[k] != b.bidi.logicalX[k]) { return false; }
	}
	return a.ascent == b.ascent && a.descent == b.descent && a.lineHeight == b.lineHeight &&
		a.width == b.width && a.height == b.height;
}

function freshLayout(text: string, style: TextStyle, direction: TextDirection): TextLayout {
	clearShapeCache();
	const index = allocateLabelText();
	setLabelDirection(index, direction);
	shapeLabel(index, text, style);
	const layout: TextLayout = labelTexts[index].layout;
	releaseLabelText(index);
	return layout;
}

let frame: int32 = 100;

function rotates(
	texts: string[], font: FontId, direction: TextDirection, frame2Calls: int32, frame3Calls: int32,
): boolean {
	const shaping: boolean = textShapingOn();
	setTextShaping(false);
	clearShapeCache();
	let labels: int32[] = [];
	for (let i: int32 = 0; i < LABELS; i++) {
		const index = allocateLabelText();
		setLabelDirection(index, direction);
		labels.push(index);
	}
	frame = frame + 1;
	beginGlyphFrame(frame);
	for (let i: int32 = 0; i < LABELS; i++) { shapeLabel(labels[i], texts[i], styleOf(font, WIDE)); }
	let ok: boolean = true;
	for (let step: int32 = 1; step <= 2; step++) {
		frame = frame + 1;
		beginGlyphFrame(frame);
		const before: int32 = shapeTextCalls();
		for (let i: int32 = 0; i < LABELS; i++) {
			shapeLabel(labels[i], texts[i + step], styleOf(font, NARROW));
		}
		if (shapeTextCalls() - before != (step == 1 ? frame2Calls : frame3Calls)) {
			console.log(`shapeCache: frame ${step + 1} shaped ${shapeTextCalls() - before} lines`);
			ok = false;
		}
	}
	for (let i: int32 = 0; i < LABELS; i++) {
		const text: string = texts[i + 2];
		const held: TextLayout = labelTexts[labels[i]].layout;
		if (!sameLayout(held, freshLayout(text, styleOf(font, NARROW), direction))) {
			console.log(`shapeCache: label ${i} differs from a fresh label for ${text}`);
			ok = false;
		}
	}
	for (let i: int32 = 0; i < LABELS; i++) { releaseLabelText(labels[i]); }
	setTextShaping(shaping);
	return ok;
}

function hebrewFont(): FontId {
	const added = addFont("tests/fonts/notoSansHebrewSubset.ttf");
	if (added.ok) { return added.value; }
	console.log("the Hebrew subset did not load");
	unreachable;
}

function series(make: (k: int32) => string): string[] {
	let out: string[] = [];
	for (let k: int32 = 0; k < LABELS + 2; k++) { out.push(make(k)); }
	return out;
}

test "a label given the text another label shaped last frame shapes nothing again" {
	assert rotates(series(oneLine), DEFAULT_FONT, TextDirection.Auto, 1, 1);
}

test "lines that move between multi-line labels are shaped once" {
	assert rotates(series(twoLines), DEFAULT_FONT, TextDirection.Auto, 1, 1);
}

test "a mixed-direction line keeps its bidi levels when another label reuses it" {
	assert rotates(series(mixedLine), hebrewFont(), TextDirection.Auto, 1, 1);
}

test "a right-to-left line keeps its bidi levels when another label reuses it" {
	assert rotates(series(mixedLine), hebrewFont(), TextDirection.Rtl, 1, 1);
}

function shapesOf(index: int32, text: string): int32 {
	const before: int32 = shapeTextCalls();
	shapeLabel(index, text, styleOf(DEFAULT_FONT, WIDE));
	return shapeTextCalls() - before;
}

test "two brackets of one frame share the table, and a face resolver change drops it" {
	const shaping: boolean = textShapingOn();
	setTextShaping(false);
	clearShapeCache();
	const a = allocateLabelText();
	const b = allocateLabelText();
	frame = frame + 1;
	beginGlyphFrame(frame);
	assert shapesOf(a, oneLine(70)) == 1;
	beginGlyphFrame(frame);
	beginGlyphFrame(frame);
	assert shapesOf(b, oneLine(70)) == 0;
	setFaceResolver(null);
	assert shapesOf(a, oneLine(71)) == 1;
	assert shapesOf(b, oneLine(71)) == 0;
	frame = frame + 1;
	beginGlyphFrame(frame);
	setFaceResolver(null);
	assert shapesOf(a, oneLine(70)) == 1;
	releaseLabelText(a);
	releaseLabelText(b);
	setTextShaping(shaping);
}
