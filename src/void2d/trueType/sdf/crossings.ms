import { Vertex, VERTEX_CURVE, VERTEX_LINE } from "../fontInfo";

@inline export function minF(a: float32, b: float32): float32 {
	return a < b ? a : b;
}

@inline export function maxF(a: float32, b: float32): float32 {
	return a < b ? b : a;
}

function minI(a: int32, b: int32): int32 {
	return a < b ? a : b;
}

function maxI(a: int32, b: int32): int32 {
	return a < b ? b : a;
}

// stbtt__ray_intersect_bezier: hits holds [h0.x, h0.y, h1.x, h1.y].
function rayIntersectBezier(
	origX: float32,
	origY: float32,
	rayX: float32,
	rayY: float32,
	q0x: float32,
	q0y: float32,
	q1x: float32,
	q1y: float32,
	q2x: float32,
	q2y: float32,
	hits: float32[],
): int32 {
	const q0perp: float32 = q0y * rayX - q0x * rayY;
	const q1perp: float32 = q1y * rayX - q1x * rayY;
	const q2perp: float32 = q2y * rayX - q2x * rayY;
	const roperp: float32 = origY * rayX - origX * rayY;

	const a: float32 = q0perp - 2 * q1perp + q2perp;
	const b: float32 = q1perp - q0perp;
	const c: float32 = q0perp - roperp;

	let s0: float32 = 0;
	let s1: float32 = 0;
	let numS: int32 = 0;

	if (a != 0.0) {
		const discr: float32 = b * b - a * c;
		if (discr > 0.0) {
			const rcpna: float32 = -1 / a;
			const d: float32 = Math.sqrt(discr as float64) as float32;
			s0 = (b + d) * rcpna;
			s1 = (b - d) * rcpna;
			if (s0 >= 0.0 && s0 <= 1.0) {
				numS = 1;
			}
			if (d > 0.0 && s1 >= 0.0 && s1 <= 1.0) {
				if (numS == 0) {
					s0 = s1;
				}
				numS += 1;
			}
		}
	} else {
		s0 = c / (-2 * b);
		if (s0 >= 0.0 && s0 <= 1.0) {
			numS = 1;
		}
	}

	if (numS == 0) {
		return 0;
	}
	const rcpLen2: float32 = 1 / (rayX * rayX + rayY * rayY);
	const raynX: float32 = rayX * rcpLen2;
	const raynY: float32 = rayY * rcpLen2;

	const q0d: float32 = q0x * raynX + q0y * raynY;
	const q1d: float32 = q1x * raynX + q1y * raynY;
	const q2d: float32 = q2x * raynX + q2y * raynY;
	const rod: float32 = origX * raynX + origY * raynY;

	const q10d: float32 = q1d - q0d;
	const q20d: float32 = q2d - q0d;
	const q0rd: float32 = q0d - rod;

	hits[0] = q0rd + s0 * (2.0 - 2.0 * s0) * q10d + s0 * s0 * q20d;
	hits[1] = a * s0 + b;

	if (numS > 1) {
		hits[2] = q0rd + s1 * (2.0 - 2.0 * s1) * q10d + s1 * s1 * q20d;
		hits[3] = a * s1 + b;
		return 2;
	}
	return 1;
}

function lineCrossing(x: float32, y: float32, a: Vertex, b: Vertex): int32 {
	const x0 = a.x as int32;
	const y0 = a.y as int32;
	const x1 = b.x as int32;
	const y1 = b.y as int32;
	if (
		y > (minI(y0, y1) as float32) &&
		y < (maxI(y0, y1) as float32) &&
		x > (minI(x0, x1) as float32)
	) {
		const xInter: float32 =
			((y - (y0 as float32)) / ((y1 - y0) as float32)) *
				((x1 - x0) as float32) +
			(x0 as float32);
		if (xInter < x) {
			return y0 < y1 ? 1 : -1;
		}
	}
	return 0;
}

function rowInsideUnit(y: float32): float32 {
	const yFrac: float32 = ((y as float64) % 1.0) as float32;
	return yFrac < 0.01 ? y + 0.01 : yFrac > 0.99 ? y - 0.01 : y;
}

// stbtt__compute_crossings_x: winding of the ray from (-inf, y) to (x, y); the shape is `verts`.
export function computeCrossingsX(
	x: float32,
	yIn: float32,
	verts: Vec<Vertex>,
	hits: float32[],
): int32 {
	const y: float32 = rowInsideUnit(yIn);
	let winding: int32 = 0;
	const n = verts.length as int32;
	for (let i: int32 = 0; i < n; i++) {
		const v = verts[i];
		match (v.kind) {
			VERTEX_LINE => {
				winding += lineCrossing(x, y, verts[i - 1], v);
			},
			VERTEX_CURVE => {
				const p = verts[i - 1];
				const x0 = p.x as int32;
				const y0 = p.y as int32;
				const x1 = v.cx as int32;
				const y1 = v.cy as int32;
				const x2 = v.x as int32;
				const y2 = v.y as int32;
				const ax = minI(x0, minI(x1, x2));
				const ay = minI(y0, minI(y1, y2));
				const by = maxI(y0, maxI(y1, y2));
				if (y > (ay as float32) && y < (by as float32) && x > (ax as float32)) {
					const q0x = x0 as float32;
					const q0y = y0 as float32;
					const q1x = x1 as float32;
					const q1y = y1 as float32;
					const q2x = x2 as float32;
					const q2y = y2 as float32;
					if ((q0x == q1x && q0y == q1y) || (q1x == q2x && q1y == q2y)) {
						winding += lineCrossing(x, y, p, v);
					} else {
						const numHits = rayIntersectBezier(
							x,
							y,
							1,
							0,
							q0x,
							q0y,
							q1x,
							q1y,
							q2x,
							q2y,
							hits,
						);
						if (numHits >= 1) {
							if (hits[0] < 0) {
								winding += hits[1] < 0 ? -1 : 1;
							}
						}
						if (numHits >= 2) {
							if (hits[2] < 0) {
								winding += hits[3] < 0 ? -1 : 1;
							}
						}
					}
				}
			},
			_ => {
			},
		};
	}
	return winding;
}

export struct Crossing {
	x: float32;
	winding: int32;
}

// Where the outline crosses the row `yIn` in glyph units, so the winding of computeCrossingsX is a
// sum over a few numbers for each pixel of the row instead of a walk over every segment.
export function crossingsOfRow(
	yIn: float32,
	verts: Vec<Vertex>,
	hits: float32[],
	ref into: Vec<Crossing>,
): void {
	into.length = 0;
	const y: float32 = rowInsideUnit(yIn);
	for (let i: int32 = 1; i < (verts.length as int32); i++) {
		const v = verts[i];
		const p = verts[i - 1];
		if (v.kind == VERTEX_LINE) {
			pushLineCrossing(y, p, v, into);
		} else if (v.kind == VERTEX_CURVE) {
			const lowest: int32 = minI(p.y as int32, minI(v.cy as int32, v.y as int32));
			const highest: int32 = maxI(p.y as int32, maxI(v.cy as int32, v.y as int32));
			if (y <= (lowest as float32) || y >= (highest as float32)) { continue; }
			if ((p.x == v.cx && p.y == v.cy) || (v.cx == v.x && v.cy == v.y)) {
				pushLineCrossing(y, p, v, into);
				continue;
			}
			const count: int32 = rayIntersectBezier(
				0.0, y, 1, 0, p.x as float32, p.y as float32, v.cx as float32, v.cy as float32,
				v.x as float32, v.y as float32, hits,
			);
			if (count >= 1) { into.push({ x: hits[0], winding: hits[1] < 0 ? -1 : 1 }); }
			if (count >= 2) { into.push({ x: hits[2], winding: hits[3] < 0 ? -1 : 1 }); }
		}
	}
}

function pushLineCrossing(y: float32, a: Vertex, b: Vertex, ref into: Vec<Crossing>): void {
	const y0: float32 = a.y as float32;
	const y1: float32 = b.y as float32;
	if (y <= minF(y0, y1) || y >= maxF(y0, y1)) { return; }
	const x: float32 =
		((y - y0) / (y1 - y0)) * ((b.x as float32) - (a.x as float32)) + (a.x as float32);
	into.push({ x, winding: y0 < y1 ? 1 : -1 });
}

export function windingAt(x: float32, crossings: Readonly<Span<Crossing>>): int32 {
	let winding: int32 = 0;
	for (const c of crossings) {
		if (c.x < x) { winding += c.winding; }
	}
	return winding;
}
