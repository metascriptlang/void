import {
	Buf,
	BufRange,
	FontInfo,
	GlyphBox,
	Vertex,
	asInt32,
	bufOver,
	rangeOf,
	truncInt,
	wrapInt16,
} from "../fontInfo";
import { get8, skip, getBytes } from "./buffer";
import { readInt, indexGet, getSubr, cidGetGlyphSubrs } from "./tables";
import { CsCtx, newCtx, closeShape, rMoveTo, rLineTo, rCurveTo } from "./outline";

const MAX_SUBR_DEPTH: int32 = 10;
const MAX_STACK: int32 = 48;

const OP_HSTEM: int32 = 0x01;
const OP_VSTEM: int32 = 0x03;
const OP_VMOVETO: int32 = 0x04;
const OP_RLINETO: int32 = 0x05;
const OP_HLINETO: int32 = 0x06;
const OP_VLINETO: int32 = 0x07;
const OP_RRCURVETO: int32 = 0x08;
const OP_CALLSUBR: int32 = 0x0A;
const OP_RETURN: int32 = 0x0B;
const OP_ESCAPE: int32 = 0x0C;
const OP_ENDCHAR: int32 = 0x0E;
const OP_HSTEMHM: int32 = 0x12;
const OP_HINTMASK: int32 = 0x13;
const OP_CNTRMASK: int32 = 0x14;
const OP_RMOVETO: int32 = 0x15;
const OP_HMOVETO: int32 = 0x16;
const OP_VSTEMHM: int32 = 0x17;
const OP_RCURVELINE: int32 = 0x18;
const OP_RLINECURVE: int32 = 0x19;
const OP_VVCURVETO: int32 = 0x1A;
const OP_HHCURVETO: int32 = 0x1B;
const OP_SHORTINT: int32 = 28;
const OP_CALLGSUBR: int32 = 0x1D;
const OP_VHCURVETO: int32 = 0x1E;
const OP_HVCURVETO: int32 = 0x1F;
const FIRST_SMALL_NUMBER: int32 = 32;
const FIXED_NUMBER: int32 = 255;
const ESCAPE_HFLEX: int32 = 0x22;
const ESCAPE_FLEX: int32 = 0x23;
const ESCAPE_HFLEX1: int32 = 0x24;
const ESCAPE_FLEX1: int32 = 0x25;

function moves(this ref c: CsCtx, op: int32, s: float32[], sp: int32): boolean {
	if (sp < (op == OP_RMOVETO ? 2 : 1)) {
		return false;
	}
	const last = s[sp - 1];
	match (op) {
		OP_RMOVETO => {
			c.rMoveTo(s[sp - 2], last);
		},
		OP_VMOVETO => {
			c.rMoveTo(0, last);
		},
		_ => {
			c.rMoveTo(last, 0);
		},
	};
	return true;
}

function linesUntil(this ref c: CsCtx, s: float32[], end: int32): int32 {
	let i: int32 = 0;
	while (i + 1 < end) {
		c.rLineTo(s[i], s[i + 1]);
		i += 2;
	}
	return i;
}

function curvesUntil(this ref c: CsCtx, s: float32[], end: int32): int32 {
	let i: int32 = 0;
	while (i + 5 < end) {
		c.rCurveTo(s[i], s[i + 1], s[i + 2], s[i + 3], s[i + 4], s[i + 5]);
		i += 6;
	}
	return i;
}

function alternatingLines(
	this ref c: CsCtx,
	startVertical: boolean,
	s: float32[],
	sp: int32,
): void {
	let vertical = startVertical;
	for (let i: int32 = 0; i < sp; i++) {
		if (vertical) {
			c.rLineTo(0, s[i]);
		} else {
			c.rLineTo(s[i], 0);
		}
		vertical = !vertical;
	}
}

function alternatingCurves(
	this ref c: CsCtx,
	startHorizontal: boolean,
	s: float32[],
	sp: int32,
): void {
	let horizontal = startHorizontal;
	for (let i: int32 = 0; i + 3 < sp; i += 4) {
		const last: float32 = sp - i == 5 ? s[i + 4] : 0;
		if (horizontal) {
			c.rCurveTo(s[i], 0, s[i + 1], s[i + 2], last, s[i + 3]);
		} else {
			c.rCurveTo(0, s[i], s[i + 1], s[i + 2], s[i + 3], last);
		}
		horizontal = !horizontal;
	}
}

function parallelCurves(
	this ref c: CsCtx,
	horizontal: boolean,
	s: float32[],
	sp: int32,
): void {
	const odd = sp & 1;
	let across: float32 = odd != 0 ? s[0] : 0;
	for (let i = odd; i + 3 < sp; i += 4) {
		if (horizontal) {
			c.rCurveTo(s[i], across, s[i + 1], s[i + 2], s[i + 3], 0);
		} else {
			c.rCurveTo(across, s[i], s[i + 1], s[i + 2], 0, s[i + 3]);
		}
		across = 0;
	}
}

function draws(this ref c: CsCtx, op: int32, s: float32[], sp: int32): boolean {
	const needed = match (op) {
		OP_HLINETO | OP_VLINETO => 1,
		OP_RLINETO => 2,
		OP_VHCURVETO | OP_HVCURVETO | OP_VVCURVETO | OP_HHCURVETO => 4,
		OP_RRCURVETO => 6,
		_ => 8,
	};
	if (sp < needed) {
		return false;
	}
	match (op) {
		OP_RLINETO => {
			c.linesUntil(s, sp);
		},
		OP_HLINETO | OP_VLINETO => {
			c.alternatingLines(op == OP_VLINETO, s, sp);
		},
		OP_VHCURVETO | OP_HVCURVETO => {
			c.alternatingCurves(op == OP_HVCURVETO, s, sp);
		},
		OP_VVCURVETO | OP_HHCURVETO => {
			c.parallelCurves(op == OP_HHCURVETO, s, sp);
		},
		OP_RRCURVETO => {
			c.curvesUntil(s, sp);
		},
		OP_RCURVELINE => {
			const i = c.curvesUntil(s, sp - 2);
			if (i + 1 >= sp) {
				return false;
			}
			c.rLineTo(s[i], s[i + 1]);
		},
		_ => {
			const i = c.linesUntil(s, sp - 6);
			if (i + 5 >= sp) {
				return false;
			}
			c.rCurveTo(s[i], s[i + 1], s[i + 2], s[i + 3], s[i + 4], s[i + 5]);
		},
	};
	return true;
}

function flexes(this ref c: CsCtx, escape: int32, s: float32[], sp: int32): boolean {
	match (escape) {
		ESCAPE_HFLEX => {
			if (sp < 7) {
				return false;
			}
			c.rCurveTo(s[0], 0, s[1], s[2], s[3], 0);
			c.rCurveTo(s[4], 0, s[5], -s[2], s[6], 0);
		},
		ESCAPE_FLEX => {
			if (sp < 13) {
				return false;
			}
			c.rCurveTo(s[0], s[1], s[2], s[3], s[4], s[5]);
			c.rCurveTo(s[6], s[7], s[8], s[9], s[10], s[11]);
		},
		ESCAPE_HFLEX1 => {
			if (sp < 9) {
				return false;
			}
			c.rCurveTo(s[0], s[1], s[2], s[3], s[4], 0);
			c.rCurveTo(s[5], 0, s[6], s[7], s[8], -(s[1] + s[3] + s[7]));
		},
		ESCAPE_FLEX1 => {
			if (sp < 11) {
				return false;
			}
			const dx: float32 = s[0] + s[2] + s[4] + s[6] + s[8];
			const dy: float32 = s[1] + s[3] + s[5] + s[7] + s[9];
			const horizontal = Math.abs(dx as float64) > Math.abs(dy as float64);
			const dx6: float32 = horizontal ? s[10] : -dx;
			const dy6: float32 = horizontal ? -dy : s[10];
			c.rCurveTo(s[0], s[1], s[2], s[3], s[4], s[5]);
			c.rCurveTo(s[6], s[7], s[8], s[9], dx6, dy6);
		},
		_ => {
			return false;
		},
	};
	return true;
}

function readNumber(this ref b: Buf, b0: int32): float32 {
	if (b0 == FIXED_NUMBER) {
		return (asInt32(b.getBytes(4)) as float32) / 65536;
	}
	b.skip(-1);
	return wrapInt16(b.readInt()) as float32;
}

// stbtt__run_charstring; false is every STBTT__CSERR (a charstring stb refuses).
function runCharstring(info: FontInfo, glyphIndex: int32, ref c: CsCtx): boolean {
	let inHeader = true;
	let maskbits: int32 = 0;
	let subrStackHeight: int32 = 0;
	let sp: int32 = 0;
	let hasSubrs = false;
	const s: float32[] = new Array<float32>(MAX_STACK);
	const subrStack: BufRange[] = new Array<BufRange>(MAX_SUBR_DEPTH);
	let subrs = info.subrs;
	let b = indexGet(info.charstrings, glyphIndex);
	while (b.cursor < b.size) {
		const b0 = b.get8();
		match (b0) {
			OP_HINTMASK | OP_CNTRMASK => {
				if (inHeader) {
					maskbits += sp / 2;
				}
				inHeader = false;
				b.skip((maskbits + 7) / 8);
				sp = 0;
			},
			OP_HSTEM | OP_VSTEM | OP_HSTEMHM | OP_VSTEMHM => {
				maskbits += sp / 2;
				sp = 0;
			},
			OP_RMOVETO | OP_VMOVETO | OP_HMOVETO => {
				inHeader = false;
				if (!c.moves(b0, s, sp)) {
					return false;
				}
				sp = 0;
			},
			OP_RLINETO |
				OP_HLINETO |
				OP_VLINETO |
				OP_VHCURVETO |
				OP_HVCURVETO |
				OP_RRCURVETO |
				OP_RCURVELINE |
				OP_RLINECURVE |
				OP_VVCURVETO |
				OP_HHCURVETO => {
				if (!c.draws(b0, s, sp)) {
					return false;
				}
				sp = 0;
			},
			OP_ESCAPE => {
				if (!c.flexes(b.get8(), s, sp)) {
					return false;
				}
				sp = 0;
			},
			OP_CALLSUBR | OP_CALLGSUBR => {
				if (b0 == OP_CALLSUBR && !hasSubrs) {
					if (info.fdselect.size != 0) {
						subrs = cidGetGlyphSubrs(info, glyphIndex);
					}
					hasSubrs = true;
				}
				if (sp < 1 || subrStackHeight >= MAX_SUBR_DEPTH) {
					return false;
				}
				sp -= 1;
				const number = truncInt(s[sp] as float64);
				subrStack[subrStackHeight] = rangeOf(b);
				subrStackHeight += 1;
				b = getSubr(b0 == OP_CALLSUBR ? subrs : info.gsubrs, number);
				if (b.size == 0) {
					return false;
				}
				b.cursor = 0;
			},
			OP_RETURN => {
				if (subrStackHeight <= 0) {
					return false;
				}
				subrStackHeight -= 1;
				b = bufOver(info.data, subrStack[subrStackHeight]);
			},
			OP_ENDCHAR => {
				c.closeShape();
				return true;
			},
			_ => {
				if ((b0 != OP_SHORTINT && b0 < FIRST_SMALL_NUMBER) || sp >= MAX_STACK) {
					return false;
				}
				s[sp] = b.readNumber(b0);
				sp += 1;
			},
		};
	}
	return false;
}

// stbtt__GetGlyphShapeT2: the outline of a CFF glyph, empty when stb returns 0.
export function getGlyphShapeT2(
	info: FontInfo,
	glyphIndex: int32,
): Vec<Vertex> {
	let c = newCtx(false);
	if (runCharstring(info, glyphIndex, c)) {
		return move c.vertices;
	}
	return [];
}

// stbtt__GetGlyphInfoT2: the control-point box of a CFF glyph, zeros when stb returns 0.
export function getGlyphInfoT2(info: FontInfo, glyphIndex: int32): GlyphBox {
	let c = newCtx(true);
	if (!runCharstring(info, glyphIndex, c)) {
		return { x0: 0, y0: 0, x1: 0, y1: 0 };
	}
	return { x0: c.minX, y0: c.minY, x1: c.maxX, y1: c.maxY };
}
