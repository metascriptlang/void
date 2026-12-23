import { TextStyle } from "../textStyle";
import { glyphIndex, glyphAdvance } from "../face";
import { CodepointFace, codepointFace } from "../font";
import { isWhitespace } from "./codepoints";
import { LaidGlyph, ShapedText } from "./layout";
import { Truncate } from "./lineOptions";
import { boundary, lineWidthOf, pushLine } from "./rowGlyphs";
import { NO_RUN } from "./runs";

const ELLIPSIS: int32 = 0x2026;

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

function trimsBeforeEllipsis(codepoint: int32): boolean {
	return isWhitespace(codepoint) ||
		(codepoint >= 0x21 && codepoint <= 0x2F) || (codepoint >= 0x3A && codepoint <= 0x40) ||
		(codepoint >= 0x5B && codepoint <= 0x60) || (codepoint >= 0x7B && codepoint <= 0x7E);
}

function headWithin(line: Readonly<Span<LaidGlyph>>, budget: float32): int32 {
	const count: int32 = line.length as int32;
	let head: int32 = 0;
	while (head < count) {
		let next: int32 = head + 1;
		let right: float32 = line[head].x + line[head].advance;
		while (next < count && !line[next].boundary()) {
			const markRight: float32 = line[next].x + line[next].advance;
			if (markRight > right) { right = markRight; }
			next = next + 1;
		}
		if (right > budget) { break; }
		head = next;
	}
	return head;
}

function tailWithin(line: Readonly<Span<LaidGlyph>>, head: int32, budget: float32): int32 {
	const count: int32 = line.length as int32;
	const end: float32 = line[count - 1].x + line[count - 1].advance;
	let tail: int32 = count;
	for (let at: int32 = count - 1; at >= head; at--) {
		if (end - line[at].x > budget) { break; }
		if (line[at].boundary()) { tail = at; }
	}
	return tail;
}

// GPUI's truncation (line_wrapper.rs:141-446): the line keeps what fits beside an ellipsis,
// cut only where a grapheme starts.
export function pushTruncated(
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
	out.length = first;
	const dots: float32 = ellipsisGlyph(shaped).advance;
	const count: int32 = line.length as int32;
	const content: float32 = room - dots;
	const headBudget: float32 =
		truncate == Truncate.Middle ? (content * (2.0 / 3.0)) as float32 : content;
	const tailBudget: float32 = truncate == Truncate.Middle ? content - headBudget : content;
	let head: int32 = truncate == Truncate.Start ? 0 : headWithin(line, headBudget);
	if (truncate == Truncate.End) {
		while (head > 0 && trimsBeforeEllipsis(line[head - 1].codepoint)) { head = head - 1; }
	}
	const tail: int32 = truncate == Truncate.End ? count : tailWithin(line, head, tailBudget);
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
