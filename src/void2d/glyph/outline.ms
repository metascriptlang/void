import {
	GlyphBox,
	Vertex,
	VERTEX_CUBIC,
	VERTEX_CURVE,
	VERTEX_MOVE,
	truncInt,
	wrapInt16,
} from "../trueType/fontInfo";
import { sqrtf } from "../../math/mat4";

export function shortOf(value: float32): int16 {
	return wrapInt16(truncInt(value as float64));
}

function floorF(value: float32): float32 {
	return Math.floor(value as float64) as float32;
}

// `slot` is three times the vertex plus which of its points it is: 0 the end, 1 and 2 the controls.
struct OutlinePoints {
	x: float32[];
	y: float32[];
	slot: int32[];
	ends: int32[];
}

function add(this ref points: OutlinePoints, x: int16, y: int16, slot: int32): void {
	points.x.push(x as float32);
	points.y.push(y as float32);
	points.slot.push(slot);
}

function endContour(this ref points: OutlinePoints): void {
	const count = points.slot.length as int32;
	if (count > 0) {
		points.ends.push(count - 1);
	}
}

function outlinePoints(vertices: Readonly<Span<Vertex>>): OutlinePoints {
	let points: OutlinePoints = { x: [], y: [], slot: [], ends: [] };
	for (let i: int32 = 0; i < (vertices.length as int32); i++) {
		const v = vertices[i];
		if (v.kind == VERTEX_MOVE) {
			points.endContour();
		}
		if (v.kind == VERTEX_CURVE || v.kind == VERTEX_CUBIC) {
			points.add(v.cx, v.cy, 3 * i + 1);
		}
		if (v.kind == VERTEX_CUBIC) {
			points.add(v.cx1, v.cy1, 3 * i + 2);
		}
		points.add(v.x, v.y, 3 * i);
	}
	points.endContour();
	return points;
}

function normLen(ref x: float32, ref y: float32): float32 {
	const len: float32 = sqrtf(x * x + y * y);
	if (len > 0.0) {
		x = x / len;
		y = y / len;
	}
	return len;
}

function emboldenContour(
	ref px: float32[],
	ref py: float32[],
	first: int32,
	last: int32,
	strength: float32,
	trueType: boolean,
): void {
	const xs: float32 = strength * 0.5;
	const ys: float32 = strength * 0.5;
	let inX: float32 = 0.0;
	let inY: float32 = 0.0;
	let anchorX: float32 = 0.0;
	let anchorY: float32 = 0.0;
	let lIn: float32 = 0.0;
	let lAnchor: float32 = 0.0;
	let i: int32 = last;
	let j: int32 = first;
	let k: int32 = -1;
	for (let outer: int32 = 0; j != i && i != k; j = j < last ? j + 1 : first) {
		let outX: float32 = 0.0;
		let outY: float32 = 0.0;
		let lOut: float32 = 0.0;
		if (j != k) {
			outX = px[j] - px[i];
			outY = py[j] - py[i];
			lOut = normLen(outX, outY);
			if (lOut == 0.0) {
				continue;
			}
		} else {
			outX = anchorX;
			outY = anchorY;
			lOut = lAnchor;
		}
		if (lIn != 0.0) {
			if (k < 0) {
				k = i;
				anchorX = inX;
				anchorY = inY;
				lAnchor = lIn;
			}
			let d: float32 = inX * outX + inY * outY;
			let shiftX: float32 = 0.0;
			let shiftY: float32 = 0.0;
			if (d > -0.9375) {
				d = d + 1.0;
				shiftX = inY + outY;
				shiftY = inX + outX;
				if (trueType) {
					shiftX = -shiftX;
				} else {
					shiftY = -shiftY;
				}
				let q: float32 = outX * inY - outY * inX;
				if (trueType) {
					q = -q;
				}
				const l: float32 = lIn < lOut ? lIn : lOut;
				shiftX = xs * q <= l * d ? (shiftX * xs) / d : (shiftX * l) / q;
				shiftY = ys * q <= l * d ? (shiftY * ys) / d : (shiftY * l) / q;
			}
			for (let inner: int32 = 0; i != j; i = i < last ? i + 1 : first) {
				px[i] = px[i] + (xs + shiftX);
				py[i] = py[i] + (ys + shiftY);
			}
		} else {
			i = j;
		}
		inX = outX;
		inY = outY;
		lIn = lOut;
	}
}

function signedArea(this points: OutlinePoints): float32 {
	let area: float32 = 0.0;
	let first: int32 = 0;
	for (const last of points.ends) {
		let prev: int32 = last;
		for (let i: int32 = first; i <= last; i++) {
			area =
				area + (points.y[i] - points.y[prev]) * (points.x[i] + points.x[prev]);
			prev = i;
		}
		first = last + 1;
	}
	return area;
}

function writeBack(this points: OutlinePoints, ref vertices: Vec<Vertex>): void {
	for (let i: int32 = 0; i < (points.slot.length as int32); i++) {
		const v = points.slot[i] / 3;
		const x = shortOf(floorF(points.x[i] + 0.5));
		const y = shortOf(floorF(points.y[i] + 0.5));
		match (points.slot[i] % 3) {
			0 => {
				vertices[v].x = x;
				vertices[v].y = y;
			},
			1 => {
				vertices[v].cx = x;
				vertices[v].cy = y;
			},
			_ => {
				vertices[v].cx1 = x;
				vertices[v].cy1 = y;
			},
		};
	}
}

function embolden(ref vertices: Vec<Vertex>, strength: float32): void {
	let points = outlinePoints(vertices);
	const area = points.signedArea();
	if (area != 0.0) {
		let first: int32 = 0;
		for (const last of points.ends) {
			const closed =
				last > first &&
				points.x[last] == points.x[first] &&
				points.y[last] == points.y[first];
			emboldenContour(
				points.x,
				points.y,
				first,
				closed ? last - 1 : last,
				strength,
				area < 0.0,
			);
			if (closed) {
				points.x[last] = points.x[first];
				points.y[last] = points.y[first];
			}
			first = last + 1;
		}
	}
	points.writeBack(vertices);
}

function skewedX(x: int16, y: int16, skew: float32): int16 {
	return shortOf(floorF((x as float32) + (y as float32) * skew + 0.5));
}

export function applySynthetic(
	ref vertices: Vec<Vertex>,
	emboldenUnits: float32,
	skew: float32,
): void {
	if (vertices.length == 0) {
		return;
	}
	if (emboldenUnits > 0.0) {
		embolden(vertices, emboldenUnits);
	}
	if (skew != 0.0) {
		for (let i: int32 = 0; i < (vertices.length as int32); i++) {
			const v = vertices[i];
			vertices[i].x = skewedX(v.x, v.y, skew);
			if (v.kind == VERTEX_CURVE || v.kind == VERTEX_CUBIC) {
				vertices[i].cx = skewedX(v.cx, v.cy, skew);
			}
			if (v.kind == VERTEX_CUBIC) {
				vertices[i].cx1 = skewedX(v.cx1, v.cy1, skew);
			}
		}
	}
}

struct Extent {
	left: float32;
	bottom: float32;
	right: float32;
	top: float32;
}

function include(this ref extent: Extent, x: int16, y: int16): void {
	const unitsX: float32 = x as float32;
	const unitsY: float32 = y as float32;
	extent.left = Math.min(extent.left, unitsX);
	extent.bottom = Math.min(extent.bottom, unitsY);
	extent.right = Math.max(extent.right, unitsX);
	extent.top = Math.max(extent.top, unitsY);
}

export function shapeBox(
	vertices: Readonly<Span<Vertex>>,
	scale: float32,
	shiftX: float32,
): GlyphBox {
	if (vertices.length == 0) {
		return { x0: 0, y0: 0, x1: 0, y1: 0 };
	}
	const startX: float32 = vertices[0].x as float32;
	const startY: float32 = vertices[0].y as float32;
	let extent: Extent = {
		left: startX,
		bottom: startY,
		right: startX,
		top: startY,
	};
	for (const v of vertices) {
		extent.include(v.x, v.y);
		if (v.kind == VERTEX_CURVE || v.kind == VERTEX_CUBIC) {
			extent.include(v.cx, v.cy);
		}
		if (v.kind == VERTEX_CUBIC) {
			extent.include(v.cx1, v.cy1);
		}
	}
	const left: float32 = extent.left * scale + shiftX;
	const top: float32 = -extent.top * scale;
	const right: float32 = extent.right * scale + shiftX;
	const bottom: float32 = -extent.bottom * scale;
	return {
		x0: truncInt(Math.floor(left as float64)),
		y0: truncInt(Math.floor(top as float64)),
		x1: truncInt(Math.ceil(right as float64)),
		y1: truncInt(Math.ceil(bottom as float64)),
	};
}

export function hasCubic(vertices: Readonly<Span<Vertex>>): boolean {
	for (const v of vertices) {
		if (v.kind == VERTEX_CUBIC) {
			return true;
		}
	}
	return false;
}
