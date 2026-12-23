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

const FLAG_ON_CURVE: int32 = 1;
const FLAG_X_SHORT: int32 = 2;
const FLAG_Y_SHORT: int32 = 4;
const FLAG_REPEAT: int32 = 8;
const FLAG_X_SAME: int32 = 16;
const FLAG_Y_SAME: int32 = 32;

const COMPONENT_WORDS: int32 = 1;
const COMPONENT_OFFSETS: int32 = 2;
const COMPONENT_SCALE: int32 = 8;
const COMPONENT_MORE: int32 = 32;
const COMPONENT_XY_SCALE: int32 = 64;
const COMPONENT_MATRIX: int32 = 128;

// stbtt__GetGlyfOffset: -1 for an out-of-range, unknown-format or empty glyph.
function glyfOffset(info: FontInfo, glyphIndex: int32): int32 {
	if (glyphIndex >= info.numGlyphs || info.indexToLocFormat >= 2) { return -1; }
	const data = info.data;
	const loca: int64 = info.loca as int64;
	const glyf: int64 = info.glyf as int64;
	const at: int64 = glyphIndex as int64;
	const words = info.indexToLocFormat == 0;
	const start = words ? (data.u16At(loca + at * 2) as int64) * 2 : data.u32At(loca + at * 4);
	const end = words
		? (data.u16At(loca + at * 2 + 2) as int64) * 2
		: data.u32At(loca + at * 4 + 4);
	const g = asInt32(glyf + start);
	return g == asInt32(glyf + end) ? -1 : g;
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

struct Contour {
	startOff: boolean;
	sx: int32;
	sy: int32;
	scx: int32;
	scy: int32;
	wasOff: boolean;
	cx: int32;
	cy: int32;
}

function curveBetween(ref vertices: Vec<Vertex>, cx: int32, cy: int32, x: int32, y: int32): void {
	vertices.push(vertexOf(VERTEX_CURVE, (cx + x) >> 1, (cy + y) >> 1, cx, cy));
}

function closeShape(ref vertices: Vec<Vertex>, c: Contour): void {
	if (c.startOff) {
		if (c.wasOff) { curveBetween(vertices, c.cx, c.cy, c.scx, c.scy); }
		vertices.push(vertexOf(VERTEX_CURVE, c.sx, c.sy, c.scx, c.scy));
	} else if (c.wasOff) {
		vertices.push(vertexOf(VERTEX_CURVE, c.sx, c.sy, c.cx, c.cy));
	} else {
		vertices.push(vertexOf(VERTEX_LINE, c.sx, c.sy, 0, 0));
	}
}

struct PointValues {
	values: int32[];
	after: int64;
}

function readFlags(data: Readonly<Span<uint8>>, start: int64, n: int32): PointValues {
	const values: int32[] = new Array<int32>(n + 1);
	let at = start;
	let flags: int32 = 0;
	let repeats: int32 = 0;
	for (let i: int32 = 0; i < n; i++) {
		if (repeats != 0) {
			repeats -= 1;
		} else {
			flags = data.u8At(at);
			at += 1;
			if ((flags & FLAG_REPEAT) != 0) {
				repeats = data.u8At(at);
				at += 1;
			}
		}
		values[i] = flags;
	}
	return { values, after: at };
}

function readCoordinates(
	data: Readonly<Span<uint8>>,
	start: int64,
	flags: int32[],
	n: int32,
	shortBit: int32,
	sameBit: int32,
): PointValues {
	const values: int32[] = new Array<int32>(n + 1);
	let at = start;
	let value: int32 = 0;
	for (let i: int32 = 0; i < n; i++) {
		const same = (flags[i] & sameBit) != 0;
		if ((flags[i] & shortBit) != 0) {
			const delta = data.u8At(at);
			at += 1;
			value += same ? delta : -delta;
		} else if (!same) {
			value += data.i16At(at);
			at += 2;
		}
		values[i] = wrapInt16(value) as int32;
	}
	return { values, after: at };
}

function simpleGlyphShape(info: FontInfo, g: int32, contours: int32): Vec<Vertex> {
	const data = info.data;
	const endPoints: int64 = (g as int64) + 10;
	const afterEndPoints: int64 = endPoints + (contours as int64) * 2;
	const instructions = data.u16At(afterEndPoints) as int64;
	const n: int32 = 1 + data.u16At(afterEndPoints - 2);
	const points = readFlags(data, afterEndPoints + 2 + instructions, n);
	const flags = points.values;
	const across = readCoordinates(data, points.after, flags, n, FLAG_X_SHORT, FLAG_X_SAME);
	const xs = across.values;
	const ys = readCoordinates(data, across.after, flags, n, FLAG_Y_SHORT, FLAG_Y_SAME).values;

	let vertices: Vec<Vertex> = [];
	let nextMove: int32 = 0;
	let contour: int32 = 0;
	let c: Contour = {
		startOff: false,
		sx: 0,
		sy: 0,
		scx: 0,
		scy: 0,
		wasOff: false,
		cx: 0,
		cy: 0,
	};
	for (let i: int32 = 0; i < n; i++) {
		const x = xs[i];
		const y = ys[i];
		const onCurve = (flags[i] & FLAG_ON_CURVE) != 0;
		if (nextMove == i) {
			if (i != 0) { closeShape(vertices, c); }
			c = {
				startOff: !onCurve,
				sx: x,
				sy: y,
				scx: x,
				scy: y,
				wasOff: false,
				cx: 0,
				cy: 0,
			};
			if (c.startOff) {
				const nextOnCurve = (flags[i + 1] & FLAG_ON_CURVE) != 0;
				c.sx = nextOnCurve ? xs[i + 1] : (x + xs[i + 1]) >> 1;
				c.sy = nextOnCurve ? ys[i + 1] : (y + ys[i + 1]) >> 1;
				if (nextOnCurve) { i += 1; }
			}
			vertices.push(vertexOf(VERTEX_MOVE, c.sx, c.sy, 0, 0));
			nextMove = 1 + data.u16At(endPoints + (contour as int64) * 2);
			contour += 1;
		} else if (!onCurve) {
			if (c.wasOff) { curveBetween(vertices, c.cx, c.cy, x, y); }
			c.cx = x;
			c.cy = y;
			c.wasOff = true;
		} else {
			vertices.push(
				c.wasOff
					? vertexOf(VERTEX_CURVE, x, y, c.cx, c.cy)
					: vertexOf(VERTEX_LINE, x, y, 0, 0),
			);
			c.wasOff = false;
		}
	}
	closeShape(vertices, c);
	return vertices;
}

struct Component {
	flags: int32;
	glyph: int32;
	xx: float32;
	xy: float32;
	yx: float32;
	yy: float32;
	dx: float32;
	dy: float32;
	after: int64;
}

function fixed2_14(data: Readonly<Span<uint8>>, at: int64): float32 {
	return (data.i16At(at) as float32) / 16384.0;
}

function readComponent(data: Readonly<Span<uint8>>, start: int64): Component {
	const flags = data.u16At(start);
	let part: Component = {
		flags,
		glyph: data.u16At(start + 2),
		xx: 1,
		xy: 0,
		yx: 0,
		yy: 1,
		dx: 0,
		dy: 0,
		after: start + 4,
	};
	if ((flags & COMPONENT_OFFSETS) != 0) {
		const at = part.after;
		const words = (flags & COMPONENT_WORDS) != 0;
		part.dx = (words ? data.i16At(at) : sbyteAt(data, at)) as float32;
		part.dy = (words ? data.i16At(at + 2) : sbyteAt(data, at + 1)) as float32;
		part.after += words ? 4 : 2;
	}
	const at = part.after;
	if ((flags & COMPONENT_SCALE) != 0) {
		part.xx = fixed2_14(data, at);
		part.yy = part.xx;
		part.after += 2;
	} else if ((flags & COMPONENT_XY_SCALE) != 0) {
		part.xx = fixed2_14(data, at);
		part.yy = fixed2_14(data, at + 2);
		part.after += 4;
	} else if ((flags & COMPONENT_MATRIX) != 0) {
		part.xx = fixed2_14(data, at);
		part.xy = fixed2_14(data, at + 2);
		part.yx = fixed2_14(data, at + 4);
		part.yy = fixed2_14(data, at + 6);
		part.after += 8;
	}
	return part;
}

function compositeGlyphShape(info: FontInfo, g: int32): Vec<Vertex> {
	let vertices: Vec<Vertex> = [];
	let at: int64 = (g as int64) + 10;
	let more = true;
	while (more) {
		const p = readComponent(info.data, at);
		const m = Math.sqrt((p.xx * p.xx + p.xy * p.xy) as float64) as float32;
		const n = Math.sqrt((p.yx * p.yx + p.yy * p.yy) as float64) as float32;
		const shape = getGlyphShape(info, p.glyph);
		for (let i = 0; i < shape.length; i++) {
			let v = shape[i];
			const x = v.x as float32;
			const y = v.y as float32;
			const cx = v.cx as float32;
			const cy = v.cy as float32;
			v.x = wrapInt16(truncInt((m * (p.xx * x + p.yx * y + p.dx)) as float64));
			v.y = wrapInt16(truncInt((n * (p.xy * x + p.yy * y + p.dy)) as float64));
			v.cx = wrapInt16(truncInt((m * (p.xx * cx + p.yx * cy + p.dx)) as float64));
			v.cy = wrapInt16(truncInt((n * (p.xy * cx + p.yy * cy + p.dy)) as float64));
			vertices.push(v);
		}
		at = p.after;
		more = (p.flags & COMPONENT_MORE) != 0;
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
