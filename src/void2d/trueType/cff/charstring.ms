import {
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

// stbtt__run_charstring; false is every STBTT__CSERR (a charstring stb refuses).
function runCharstring(
	info: FontInfo,
	glyphIndex: int32,
	ref c: CsCtx,
): boolean {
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
		let i: int32 = 0;
		let clearStack = true;
		const b0 = b.get8();
		match (b0) {
			0x13 | 0x14 => {
				if (inHeader) {
					maskbits += sp / 2;
				}
				inHeader = false;
				b.skip((maskbits + 7) / 8);
			},
			0x01 | 0x03 | 0x12 | 0x17 => {
				maskbits += sp / 2;
			},
			0x15 => {
				inHeader = false;
				if (sp < 2) {
					return false;
				}
				c.rMoveTo(s[sp - 2], s[sp - 1]);
			},
			0x04 => {
				inHeader = false;
				if (sp < 1) {
					return false;
				}
				c.rMoveTo(0, s[sp - 1]);
			},
			0x16 => {
				inHeader = false;
				if (sp < 1) {
					return false;
				}
				c.rMoveTo(s[sp - 1], 0);
			},
			0x05 => {
				if (sp < 2) {
					return false;
				}
				while (i + 1 < sp) {
					c.rLineTo(s[i], s[i + 1]);
					i += 2;
				}
			},
			0x06 | 0x07 => {
				if (sp < 1) {
					return false;
				}
				let vertical = b0 == 0x07;
				while (true) {
					if (!vertical) {
						if (i >= sp) {
							break;
						}
						c.rLineTo(s[i], 0);
						i++;
					}
					vertical = false;
					if (i >= sp) {
						break;
					}
					c.rLineTo(0, s[i]);
					i++;
				}
			},
			0x1E | 0x1F => {
				if (sp < 4) {
					return false;
				}
				let horizontal = b0 == 0x1F;
				while (true) {
					if (!horizontal) {
						if (i + 3 >= sp) {
							break;
						}
						c.rCurveTo(
							0,
							s[i],
							s[i + 1],
							s[i + 2],
							s[i + 3],
							(sp - i == 5) ? s[i + 4] : 0.0,
						);
						i += 4;
					}
					horizontal = false;
					if (i + 3 >= sp) {
						break;
					}
					c.rCurveTo(
						s[i],
						0,
						s[i + 1],
						s[i + 2],
						(sp - i == 5) ? s[i + 4] : 0.0,
						s[i + 3],
					);
					i += 4;
				}
			},
			0x08 => {
				if (sp < 6) {
					return false;
				}
				while (i + 5 < sp) {
					c.rCurveTo(s[i], s[i + 1], s[i + 2], s[i + 3], s[i + 4], s[i + 5]);
					i += 6;
				}
			},
			0x18 => {
				if (sp < 8) {
					return false;
				}
				while (i + 5 < sp - 2) {
					c.rCurveTo(s[i], s[i + 1], s[i + 2], s[i + 3], s[i + 4], s[i + 5]);
					i += 6;
				}
				if (i + 1 >= sp) {
					return false;
				}
				c.rLineTo(s[i], s[i + 1]);
			},
			0x19 => {
				if (sp < 8) {
					return false;
				}
				while (i + 1 < sp - 6) {
					c.rLineTo(s[i], s[i + 1]);
					i += 2;
				}
				if (i + 5 >= sp) {
					return false;
				}
				c.rCurveTo(s[i], s[i + 1], s[i + 2], s[i + 3], s[i + 4], s[i + 5]);
			},
			0x1A | 0x1B => {
				if (sp < 4) {
					return false;
				}
				let f: float32 = 0;
				if ((sp & 1) != 0) {
					f = s[i];
					i++;
				}
				while (i + 3 < sp) {
					if (b0 == 0x1B) {
						c.rCurveTo(s[i], f, s[i + 1], s[i + 2], s[i + 3], 0);
					} else {
						c.rCurveTo(f, s[i], s[i + 1], s[i + 2], 0, s[i + 3]);
					}
					f = 0;
					i += 4;
				}
			},
			0x0A | 0x1D => {
				if (b0 == 0x0A && !hasSubrs) {
					if (info.fdselect.size != 0) {
						subrs = cidGetGlyphSubrs(info, glyphIndex);
					}
					hasSubrs = true;
				}
				if (sp < 1) {
					return false;
				}
				sp -= 1;
				const v = truncInt(s[sp] as float64);
				if (subrStackHeight >= MAX_SUBR_DEPTH) {
					return false;
				}
				subrStack[subrStackHeight] = rangeOf(b);
				subrStackHeight += 1;
				b = getSubr(b0 == 0x0A ? subrs : info.gsubrs, v);
				if (b.size == 0) {
					return false;
				}
				b.cursor = 0;
				clearStack = false;
			},
			0x0B => {
				if (subrStackHeight <= 0) {
					return false;
				}
				subrStackHeight -= 1;
				b = bufOver(info.data, subrStack[subrStackHeight]);
				clearStack = false;
			},
			0x0E => {
				c.closeShape();
				return true;
			},
			0x0C => {
				const b1 = b.get8();
				match (b1) {
					0x22 => {
						if (sp < 7) {
							return false;
						}
						c.rCurveTo(s[0], 0, s[1], s[2], s[3], 0);
						c.rCurveTo(s[4], 0, s[5], -s[2], s[6], 0);
					},
					0x23 => {
						if (sp < 13) {
							return false;
						}
						c.rCurveTo(s[0], s[1], s[2], s[3], s[4], s[5]);
						c.rCurveTo(s[6], s[7], s[8], s[9], s[10], s[11]);
					},
					0x24 => {
						if (sp < 9) {
							return false;
						}
						c.rCurveTo(s[0], s[1], s[2], s[3], s[4], 0);
						c.rCurveTo(s[5], 0, s[6], s[7], s[8], -(s[1] + s[3] + s[7]));
					},
					0x25 => {
						if (sp < 11) {
							return false;
						}
						let dx6: float32 = s[10];
						let dy6: float32 = s[10];
						const dx: float32 = s[0] + s[2] + s[4] + s[6] + s[8];
						const dy: float32 = s[1] + s[3] + s[5] + s[7] + s[9];
						if (Math.abs(dx as float64) > Math.abs(dy as float64)) {
							dy6 = -dy;
						} else {
							dx6 = -dx;
						}
						c.rCurveTo(s[0], s[1], s[2], s[3], s[4], s[5]);
						c.rCurveTo(s[6], s[7], s[8], s[9], dx6, dy6);
					},
					_ => {
						return false;
					},
				};
			},
			_ => {
				if (b0 != 255 && b0 != 28 && b0 < 32) {
					return false;
				}
				let f: float32 = 0;
				if (b0 == 255) {
					f = (asInt32(b.getBytes(4)) as float32) / 65536;
				} else {
					b.skip(-1);
					f = wrapInt16(b.readInt()) as float32;
				}
				if (sp >= MAX_STACK) {
					return false;
				}
				s[sp] = f;
				sp += 1;
				clearStack = false;
			},
		};
		if (clearStack) {
			sp = 0;
		}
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
