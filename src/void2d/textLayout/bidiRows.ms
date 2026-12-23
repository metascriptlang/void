import { SEPARATOR_RESET, WHITESPACE_RESET } from "../textDirection";
import { visualPositions } from "../bidiLayout";
import { LaidGlyph, LayoutBidi, TextLayout, ShapedText } from "./layout";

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
export function reflectLine(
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

export function reorderRow(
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

export function isBidiLine(this l: TextLayout, li: int32): boolean {
	if ((l.bidi.lineLevels.length as int32) == 0 || l.lines[li].glyphCount == 0) { return false; }
	if ((l.bidi.lineLevels[li] & 1) == 1) { return true; }
	for (const level of l.slotLevels(li)) {
		if ((level & 1) == 1) { return true; }
	}
	return false;
}
