import { TextStyle } from "../textStyle";
import { glyphInkBox } from "../face";
import { isWhitespace } from "./codepoints";
import { NO_GLYPH, LaidGlyph, LineBox, LayoutBidi } from "./layout";
import { LineOptions, PLAIN_LINES } from "./lineOptions";

export struct RowLimit {
	rows: int32;
	textBelow: boolean;
}

export const NO_ROW_LIMIT: RowLimit = { rows: 0, textBelow: false };

export function holdsText(glyphs: Readonly<Span<LaidGlyph>>, from: int32): boolean {
	for (let k = from; k < (glyphs.length as int32); k++) {
		if (!isWhitespace(glyphs[k].codepoint)) { return true; }
	}
	return false;
}

export struct WrapKey {
	valid: boolean;
	maxWidth: float32;
	lineSpacing: float32;
	lineHeight: float32;
	options: LineOptions;
	limit: RowLimit;
	cells: Vec<uint8>;
	constraints: Vec<uint8>;
	bidi: boolean;
}

export interface LineWrap {
	key: WrapKey;
	glyphs: Vec<LaidGlyph>;
	bidi: LayoutBidi;
	rows: Vec<LineBox>;
	ink: Vec<float32>;
	width: float32;
	top: float32;
}

export const NO_INK: float32 = 1e30;
export const UNWRAPPED: LineWrap = emptyWrap();

export function emptyWrap(): LineWrap {
	return {
		key: {
			valid: false, maxWidth: 0.0, lineSpacing: 0.0, lineHeight: 0.0, options: PLAIN_LINES,
			limit: NO_ROW_LIMIT, cells: new Array(0), constraints: new Array(0), bidi: false,
		},
		glyphs: new Array(0),
		bidi: {
			levels: new Array(0), resets: new Array(0), logicalX: new Array(0),
			lineLevels: new Array(0),
		},
		rows: new Array(0),
		ink: new Array(0),
		width: 0.0,
		top: 0.0,
	};
}

export function rowInk(ref wrap: LineWrap): void {
	wrap.ink.length = 4 * wrap.rows.length;
	for (let r: int32 = 0; r < (wrap.rows.length as int32); r++) {
		wrap.ink[4 * r] = NO_INK;
		wrap.ink[4 * r + 1] = NO_INK;
		wrap.ink[4 * r + 2] = -NO_INK;
		wrap.ink[4 * r + 3] = -NO_INK;
	}
	for (const g of wrap.glyphs) {
		if (g.glyph == NO_GLYPH) { continue; }
		const [left, top, right, bottom] = glyphInkBox(g.face, g.glyph, g.size);
		if (right <= left || bottom <= top) { continue; }
		const baseline: float32 = wrap.rows[g.line].baseline + g.offsetY;
		const penX: float32 = g.x + g.offsetX;
		const k: int32 = 4 * g.line;
		if (penX + left < wrap.ink[k]) { wrap.ink[k] = penX + left; }
		if (baseline + top < wrap.ink[k + 1]) { wrap.ink[k + 1] = baseline + top; }
		if (penX + right > wrap.ink[k + 2]) { wrap.ink[k + 2] = penX + right; }
		if (baseline + bottom > wrap.ink[k + 3]) { wrap.ink[k + 3] = baseline + bottom; }
	}
}

function sameCells(a: Readonly<Span<uint8>>, b: Readonly<Span<uint8>>): boolean {
	if (a.length != b.length) { return false; }
	for (let k: int32 = 0; k < (a.length as int32); k++) {
		if (a[k] != b[k]) { return false; }
	}
	return true;
}

export function wrapHolds(
	key: Readonly<WrapKey>,
	style: TextStyle,
	options: LineOptions,
	limit: RowLimit,
	cells: Readonly<Span<uint8>>,
	constraints: Readonly<Span<uint8>>,
	bidi: boolean,
): boolean {
	return key.valid && key.maxWidth == style.maxWidth && key.lineSpacing == style.lineSpacing &&
		key.lineHeight == style.lineHeight &&
		key.options == options && key.limit == limit && key.bidi == bidi &&
		sameCells(key.cells, cells) && sameCells(key.constraints, constraints);
}
