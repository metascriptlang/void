import { Align, TextStyle } from "../textStyle";
import { faceMetrics, FaceMetrics } from "../face";
import { NO_GLYPH, LaidGlyph, LineBox } from "./layout";
import { OBJECT_REPLACEMENT, TextBox } from "./runs";

export function tallestFaces(
	glyphs: Readonly<Span<LaidGlyph>>, boxes: Readonly<Span<TextBox>>, primary: int32,
	style: TextStyle,
): FaceMetrics {
	const own: FaceMetrics = faceMetrics(primary, style.size);
	let ascent: float32 = own.ascent;
	let descent: float32 = own.descent;
	let lineGap: float32 = own.lineGap;
	let measuredFace: int32 = primary;
	let measuredSize: float32 = style.size;
	for (let i = 0; i < (glyphs.length as int32); i++) {
		const face: int32 = glyphs[i].face;
		const size: float32 = glyphs[i].size;
		if (glyphs[i].codepoint == OBJECT_REPLACEMENT && (boxes.length as int32) > 0) {
			ascent = Math.max(ascent, boxes[glyphs[i].run].ascent);
			descent = Math.max(descent, boxes[glyphs[i].run].descent);
		}
		if (glyphs[i].glyph == NO_GLYPH || (face == measuredFace && size == measuredSize)) {
			continue;
		}
		const m: FaceMetrics = faceMetrics(face, size);
		if (m.ascent > ascent) { ascent = m.ascent; }
		if (m.descent > descent) { descent = m.descent; }
		if (face == primary && m.lineGap > lineGap) { lineGap = m.lineGap; }
		measuredFace = face;
		measuredSize = size;
	}
	return { ascent: ascent, descent: descent, lineGap: lineGap };
}

export function rowHeight(style: TextStyle, face: FaceMetrics): float32 {
	return style.lineHeight > 0.0 ? style.lineHeight : face.ascent + face.descent + face.lineGap;
}

export function alignShare(align: Align): float32 {
	return match (align) {
		Align.Left => 0.0,
		Align.Center | Align.MultilineCenter => 0.5,
		Align.Right | Align.MultilineRight => 1.0,
	};
}

export function alignLines(
	glyphs: Span<LaidGlyph>,
	lines: Span<LineBox>,
	style: TextStyle,
	widest: float32,
): void {
	const multiline: boolean = style.align == Align.MultilineCenter ||
		style.align == Align.MultilineRight;
	const span: float32 = multiline ? widest : (style.maxWidth > 0.0 ? style.maxWidth : 0.0);
	const share: float32 = alignShare(style.align);
	if (share == 0.0) { return; }
	for (let i = 0; i < (lines.length as int32); i++) {
		const indent: float32 = lines[i].x;
		const x: float32 = (span - indent - lines[i].width) * share;
		lines[i].x = indent + x;
		const first: int32 = lines[i].firstGlyph;
		for (let k = first; k < first + lines[i].glyphCount; k++) {
			glyphs[k].x = glyphs[k].x + x;
		}
	}
}
