import { reflectLine } from "./bidiRows";
import { LaidGlyph, LineBox, LayoutBidi, TextLayout, emptyLayoutBidi } from "./layout";
import { lineWidthOf } from "./rowGlyphs";
import { stop } from "../stop";

// GPUI's ShapedLine::split_at (line.rs:193-380): one line cut in two at `index` without being
// shaped again; the right half starts at x 0.
export function splitAt(this l: TextLayout, index: int32): [TextLayout, TextLayout] {
	if ((l.lines.length as int32) != 1) {
		stop(`splitAt cuts one line, and this layout has ${l.lines.length}`);
	}
	const line: LineBox = l.lines[0];
	const end: int32 = line.firstGlyph + line.glyphCount;
	const cut: int32 = l.cutBefore(line, index);
	const whole: boolean = cut >= end;
	const origin: float32 =
		whole ? 0.0 : l.isResolved() ? l.bidi.logicalX[cut] : l.glyphs[cut].x;
	const charCut: int32 = line.charStart + cut - line.firstGlyph;
	const indexCut: int32 = whole ? line.indexEnd : l.glyphs[cut].index;
	const byteCut: int32 = whole ? line.byteEnd : l.glyphs[cut].byteStart;
	const left: LineBox = { ...line, charEnd: charCut, indexEnd: indexCut, byteEnd: byteCut };
	const right: LineBox = {
		...line, x: 0.0, charStart: charCut, indexStart: indexCut, byteStart: byteCut,
	};
	return [l.half(left, line.firstGlyph, cut, 0.0), l.half(right, cut, end, origin)];
}

function isResolved(this l: TextLayout): boolean {
	return (l.bidi.lineLevels.length as int32) > 0;
}

function cutBefore(this l: TextLayout, line: LineBox, index: int32): int32 {
	const end: int32 = line.firstGlyph + line.glyphCount;
	let cut: int32 = line.firstGlyph;
	while (cut < end && l.glyphs[cut].index < index) { cut = cut + 1; }
	while (cut > line.firstGlyph && cut < end && !l.glyphs[cut].shapeStart) { cut = cut - 1; }
	return cut;
}

function half(
	this l: TextLayout, row: LineBox, from: int32, to: int32, origin: float32,
): TextLayout {
	const resolved: boolean = l.isResolved();
	let glyphs: Vec<LaidGlyph> = new Array(0);
	for (let k = from; k < to; k++) {
		const x: float32 = resolved ? l.bidi.logicalX[k] + row.x : l.glyphs[k].x;
		glyphs.push({ ...l.glyphs[k], x: x - origin });
	}
	const width: float32 = lineWidthOf(glyphs, 0);
	let bidi: LayoutBidi = emptyLayoutBidi();
	if (resolved) {
		bidi = splitBidi(l.bidi, from, to, origin);
		reflectLine(glyphs, 0, bidi.levels, bidi.resets, l.bidi.lineLevels[0], width);
	}
	let lines: Vec<LineBox> = new Array(0);
	lines.push({ ...row, firstGlyph: 0, glyphCount: to - from, width: width });
	return { ...l, glyphs: glyphs, bidi: bidi, lines: lines, width: width };
}

function splitBidi(whole: LayoutBidi, from: int32, to: int32, origin: float32): LayoutBidi {
	let part: LayoutBidi = emptyLayoutBidi();
	part.lineLevels.push(whole.lineLevels[0]);
	for (let k = from; k < to; k++) {
		part.levels.push(whole.levels[k]);
		part.resets.push(whole.resets[k]);
		part.logicalX.push(whole.logicalX[k] - origin);
	}
	return part;
}
