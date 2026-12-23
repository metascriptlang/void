import { reflectLine } from "./bidiRows";
import { LaidGlyph, LineBox, LayoutBidi, TextLayout } from "./layout";
import { lineWidthOf } from "./rowGlyphs";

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
