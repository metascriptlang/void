import {
	FontInfo,
	GlyphBox,
	Vertex,
	VERTEX_CURVE,
	VERTEX_LINE,
	VERTEX_MOVE,
	asInt32,
	i16At,
	truncInt,
	u16At,
	u32At,
	u8At,
	wrapInt16,
} from "./fontInfo";
when (voidCff) {
	import { getGlyphInfoT2, getGlyphShapeT2 } from "./cff";
}

// stbtt__GetGlyfOffset: -1 for an out-of-range, unknown-format or empty glyph.
function glyfOffset(info: FontInfo, glyphIndex: int32): int32 {
	if (glyphIndex >= info.numGlyphs) { return -1; }
	if (info.indexToLocFormat >= 2) { return -1; }
	const data = info.data;
	const loca: int64 = info.loca as int64;
	const glyf: int64 = info.glyf as int64;
	const at: int64 = glyphIndex as int64;
	let g1: int32 = 0;
	let g2: int32 = 0;
	if (info.indexToLocFormat == 0) {
		g1 = asInt32(glyf + (data.u16At(loca + at * 2) as int64) * 2);
		g2 = asInt32(glyf + (data.u16At(loca + at * 2 + 2) as int64) * 2);
	} else {
		g1 = asInt32(glyf + data.u32At(loca + at * 4));
		g2 = asInt32(glyf + data.u32At(loca + at * 4 + 4));
	}
	return g1 == g2 ? -1 : g1;
}

function sbyteAt(data: Readonly<Span<uint8>>, at: int64): int32 {
	const value = data.u8At(at);
	return value >= 0x80 ? value - 0x100 : value;
}

function vertexOf(kind: uint8, x: int32, y: int32, cx: int32, cy: int32): Vertex {
	return {
		x: wrapInt16(x),
		y: wrapInt16(y),
		cx: wrapInt16(cx),
		cy: wrapInt16(cy),
		cx1: 0,
		cy1: 0,
		kind: kind,
	};
}

function closeShape(
	ref vertices: Vec<Vertex>,
	wasOff: boolean,
	startOff: boolean,
	sx: int32,
	sy: int32,
	scx: int32,
	scy: int32,
	cx: int32,
	cy: int32,
): void {
	if (startOff) {
		if (wasOff) {
			vertices.push(vertexOf(VERTEX_CURVE, (cx + scx) >> 1, (cy + scy) >> 1, cx, cy));
		}
		vertices.push(vertexOf(VERTEX_CURVE, sx, sy, scx, scy));
	} else if (wasOff) {
		vertices.push(vertexOf(VERTEX_CURVE, sx, sy, cx, cy));
	} else {
		vertices.push(vertexOf(VERTEX_LINE, sx, sy, 0, 0));
	}
}

function simpleGlyphShape(info: FontInfo, g: int32, contours: int32): Vec<Vertex> {
	const data = info.data;
	let vertices: Vec<Vertex> = [];
	const endPoints: int64 = (g as int64) + 10;
	const instructions = data.u16At(endPoints + (contours as int64) * 2);
	let points: int64 = endPoints + (contours as int64) * 2 + 2 + (instructions as int64);
	const n: int32 = 1 + data.u16At(endPoints + (contours as int64) * 2 - 2);
	let flagsOf: int32[] = new Array<int32>(n + 1);
	let xs: int32[] = new Array<int32>(n + 1);
	let ys: int32[] = new Array<int32>(n + 1);
	let flags: int32 = 0;
	let flagCount: int32 = 0;
	for (let i: int32 = 0; i < n; i++) {
		if (flagCount == 0) {
			flags = data.u8At(points);
			points += 1;
			if ((flags & 8) != 0) {
				flagCount = data.u8At(points);
				points += 1;
			}
		} else {
			flagCount -= 1;
		}
		flagsOf[i] = flags;
	}
	let x: int32 = 0;
	for (let i: int32 = 0; i < n; i++) {
		flags = flagsOf[i];
		if ((flags & 2) != 0) {
			const dx = data.u8At(points);
			points += 1;
			x += (flags & 16) != 0 ? dx : -dx;
		} else if ((flags & 16) == 0) {
			x += data.i16At(points);
			points += 2;
		}
		xs[i] = wrapInt16(x) as int32;
	}
	let y: int32 = 0;
	for (let i: int32 = 0; i < n; i++) {
		flags = flagsOf[i];
		if ((flags & 4) != 0) {
			const dy = data.u8At(points);
			points += 1;
			y += (flags & 32) != 0 ? dy : -dy;
		} else if ((flags & 32) == 0) {
			y += data.i16At(points);
			points += 2;
		}
		ys[i] = wrapInt16(y) as int32;
	}
	let nextMove: int32 = 0;
	let contour: int32 = 0;
	let wasOff = false;
	let startOff = false;
	let sx: int32 = 0;
	let sy: int32 = 0;
	let cx: int32 = 0;
	let cy: int32 = 0;
	let scx: int32 = 0;
	let scy: int32 = 0;
	for (let i: int32 = 0; i < n; i++) {
		flags = flagsOf[i];
		x = xs[i];
		y = ys[i];
		if (nextMove == i) {
			if (i != 0) { closeShape(vertices, wasOff, startOff, sx, sy, scx, scy, cx, cy); }
			startOff = (flags & 1) == 0;
			if (startOff) {
				scx = x;
				scy = y;
				if ((flagsOf[i + 1] & 1) == 0) {
					sx = (x + xs[i + 1]) >> 1;
					sy = (y + ys[i + 1]) >> 1;
				} else {
					sx = xs[i + 1];
					sy = ys[i + 1];
					i += 1;
				}
			} else {
				sx = x;
				sy = y;
			}
			vertices.push(vertexOf(VERTEX_MOVE, sx, sy, 0, 0));
			wasOff = false;
			nextMove = 1 + data.u16At(endPoints + (contour as int64) * 2);
			contour += 1;
		} else if ((flags & 1) == 0) {
			if (wasOff) {
				vertices.push(vertexOf(VERTEX_CURVE, (cx + x) >> 1, (cy + y) >> 1, cx, cy));
			}
			cx = x;
			cy = y;
			wasOff = true;
		} else {
			if (wasOff) {
				vertices.push(vertexOf(VERTEX_CURVE, x, y, cx, cy));
			} else {
				vertices.push(vertexOf(VERTEX_LINE, x, y, 0, 0));
			}
			wasOff = false;
		}
	}
	closeShape(vertices, wasOff, startOff, sx, sy, scx, scy, cx, cy);
	return vertices;
}

function compositeGlyphShape(info: FontInfo, g: int32): Vec<Vertex> {
	const data = info.data;
	let vertices: Vec<Vertex> = [];
	let comp: int64 = (g as int64) + 10;
	let more = true;
	while (more) {
		const flags = data.u16At(comp);
		const glyph = data.u16At(comp + 2);
		comp += 4;
		let mtx: float32[] = [1, 0, 0, 1, 0, 0];
		if ((flags & 2) != 0) {
			if ((flags & 1) != 0) {
				mtx[4] = data.i16At(comp) as float32;
				mtx[5] = data.i16At(comp + 2) as float32;
				comp += 4;
			} else {
				mtx[4] = sbyteAt(data, comp) as float32;
				mtx[5] = sbyteAt(data, comp + 1) as float32;
				comp += 2;
			}
		}
		if ((flags & 8) != 0) {
			mtx[0] = (data.i16At(comp) as float32) / 16384.0;
			mtx[3] = mtx[0];
			mtx[1] = 0;
			mtx[2] = 0;
			comp += 2;
		} else if ((flags & 64) != 0) {
			mtx[0] = (data.i16At(comp) as float32) / 16384.0;
			mtx[1] = 0;
			mtx[2] = 0;
			mtx[3] = (data.i16At(comp + 2) as float32) / 16384.0;
			comp += 4;
		} else if ((flags & 128) != 0) {
			mtx[0] = (data.i16At(comp) as float32) / 16384.0;
			mtx[1] = (data.i16At(comp + 2) as float32) / 16384.0;
			mtx[2] = (data.i16At(comp + 4) as float32) / 16384.0;
			mtx[3] = (data.i16At(comp + 6) as float32) / 16384.0;
			comp += 8;
		}
		const m = Math.sqrt((mtx[0] * mtx[0] + mtx[1] * mtx[1]) as float64) as float32;
		const n = Math.sqrt((mtx[2] * mtx[2] + mtx[3] * mtx[3]) as float64) as float32;
		const part = getGlyphShape(info, glyph);
		for (let i: int32 = 0; i < (part.length as int32); i++) {
			let v = part[i];
			const x = v.x as float32;
			const y = v.y as float32;
			const cx = v.cx as float32;
			const cy = v.cy as float32;
			v.x = wrapInt16(truncInt((m * (mtx[0] * x + mtx[2] * y + mtx[4])) as float64));
			v.y = wrapInt16(truncInt((n * (mtx[1] * x + mtx[3] * y + mtx[5])) as float64));
			v.cx = wrapInt16(truncInt((m * (mtx[0] * cx + mtx[2] * cy + mtx[4])) as float64));
			v.cy = wrapInt16(truncInt((n * (mtx[1] * cx + mtx[3] * cy + mtx[5])) as float64));
			vertices.push(v);
		}
		more = (flags & 32) != 0;
	}
	return vertices;
}

// stbtt_GetGlyphShape: the outline in font units; empty where stb returns 0 vertices.
export function getGlyphShape(info: FontInfo, glyphIndex: int32): Vec<Vertex> {
	when (voidCff) {
		if (info.cff.size != 0) { return getGlyphShapeT2(info, glyphIndex); }
	}
	const g = glyfOffset(info, glyphIndex);
	if (g < 0) { return []; }
	const contours = info.data.i16At(g);
	if (contours > 0) { return simpleGlyphShape(info, g, contours); }
	if (contours < 0) { return compositeGlyphShape(info, g); }
	return [];
}

// stbtt_GetGlyphBox: null where stb returns 0 (an empty glyph, e.g. a space).
export function getGlyphBox(info: FontInfo, glyphIndex: int32): GlyphBox | null {
	when (voidCff) {
		if (info.cff.size != 0) { return getGlyphInfoT2(info, glyphIndex); }
	}
	const g = glyfOffset(info, glyphIndex);
	if (g < 0) { return null; }
	const data = info.data;
	return {
		x0: data.i16At((g as int64) + 2),
		y0: data.i16At((g as int64) + 4),
		x1: data.i16At((g as int64) + 6),
		y1: data.i16At((g as int64) + 8),
	};
}
