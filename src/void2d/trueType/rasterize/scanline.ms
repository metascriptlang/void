import { truncInt } from "../fontInfo";
import { Edge } from "./edges";

struct ActiveEdge {
	next: int32;
	fx: float32;
	fdx: float32;
	fdy: float32;
	direction: float32;
	sy: float32;
	ey: float32;
}

function newActive(e: Edge, offX: int32, startPoint: float32): ActiveEdge {
	const dxdy: float32 = (e.x1 - e.x0) / (e.y1 - e.y0);
	return {
		next: -1,
		fx: e.x0 + dxdy * (startPoint - e.y0) - (offX as float32),
		fdx: dxdy,
		fdy: dxdy != 0 ? (1.0 / dxdy) : 0.0,
		direction: e.invert ? 1.0 : -1.0,
		sy: e.y0,
		ey: e.y1,
	};
}

function handleClippedEdge(
	buf: float32[],
	base: int32,
	x: int32,
	e: ActiveEdge,
	startX: float32,
	startY: float32,
	endX: float32,
	endY: float32,
): void {
	if (startY == endY) {
		return;
	}
	if (startY > e.ey) {
		return;
	}
	if (endY < e.sy) {
		return;
	}
	let x0 = startX;
	let y0 = startY;
	let x1 = endX;
	let y1 = endY;
	if (y0 < e.sy) {
		x0 += ((x1 - x0) * (e.sy - y0)) / (y1 - y0);
		y0 = e.sy;
	}
	if (y1 > e.ey) {
		x1 += ((x1 - x0) * (e.ey - y1)) / (y1 - y0);
		y1 = e.ey;
	}
	const left = x as float32;
	const right = (x + 1) as float32;
	const slot = base + x;
	if (x0 <= left && x1 <= left) {
		buf[slot] += e.direction * (y1 - y0);
	} else if (x0 >= right && x1 >= right) {
		return;
	} else {
		buf[slot] += e.direction * (y1 - y0) * (1 - (x0 - left + (x1 - left)) / 2);
	}
}

function trapezoidArea(
	height: float32,
	topWidth: float32,
	bottomWidth: float32,
): float32 {
	return ((topWidth + bottomWidth) / 2.0) * height;
}

function positionTrapezoidArea(
	height: float32,
	tx0: float32,
	tx1: float32,
	bx0: float32,
	bx1: float32,
): float32 {
	return trapezoidArea(height, tx1 - tx0, bx1 - bx0);
}

function triangleArea(height: float32, width: float32): float32 {
	return (height * width) / 2;
}

// stbtt__fill_active_edges_new: scanline is buf[0..], the fill row starts at buf[fillBase].
function fillActiveEdges(
	buf: float32[],
	fillBase: int32,
	len: int32,
	arena: ActiveEdge[],
	first: int32,
	yTop: float32,
): void {
	const yBottom: float32 = yTop + 1;
	let at = first;
	while (at >= 0) {
		const e = arena[at];
		if (e.fdx == 0) {
			const x0 = e.fx;
			if (x0 < (len as float32)) {
				if (x0 >= 0) {
					handleClippedEdge(
						buf,
						0,
						truncInt(x0 as float64),
						e,
						x0,
						yTop,
						x0,
						yBottom,
					);
					handleClippedEdge(
						buf,
						fillBase - 1,
						truncInt(x0 as float64) + 1,
						e,
						x0,
						yTop,
						x0,
						yBottom,
					);
				} else {
					handleClippedEdge(buf, fillBase - 1, 0, e, x0, yTop, x0, yBottom);
				}
			}
		} else {
			let x0 = e.fx;
			let dx = e.fdx;
			let xb: float32 = x0 + dx;
			let xTop: float32 = 0;
			let xBottom: float32 = 0;
			let sy0: float32 = 0;
			let sy1: float32 = 0;
			let dy = e.fdy;
			if (e.sy > yTop) {
				xTop = x0 + dx * (e.sy - yTop);
				sy0 = e.sy;
			} else {
				xTop = x0;
				sy0 = yTop;
			}
			if (e.ey < yBottom) {
				xBottom = x0 + dx * (e.ey - yTop);
				sy1 = e.ey;
			} else {
				xBottom = xb;
				sy1 = yBottom;
			}
			if (
				xTop >= 0 &&
				xBottom >= 0 &&
				xTop < (len as float32) &&
				xBottom < (len as float32)
			) {
				if (truncInt(xTop as float64) == truncInt(xBottom as float64)) {
					const x = truncInt(xTop as float64);
					const height: float32 = (sy1 - sy0) * e.direction;
					const right = (x as float32) + 1.0;
					buf[x] += positionTrapezoidArea(height, xTop, right, xBottom, right);
					const filled = fillBase + x;
					buf[filled] += height;
				} else {
					if (xTop > xBottom) {
						sy0 = yBottom - (sy0 - yTop);
						sy1 = yBottom - (sy1 - yTop);
						let t = sy0;
						sy0 = sy1;
						sy1 = t;
						t = xBottom;
						xBottom = xTop;
						xTop = t;
						dx = -dx;
						dy = -dy;
						t = x0;
						x0 = xb;
						xb = t;
					}
					const x1 = truncInt(xTop as float64);
					const x2 = truncInt(xBottom as float64);
					let yCrossing: float32 = yTop + dy * (((x1 + 1) as float32) - x0);
					let yFinal: float32 = yTop + dy * ((x2 as float32) - x0);
					if (yCrossing > yBottom) {
						yCrossing = yBottom;
					}
					const sign = e.direction;
					let area: float32 = sign * (yCrossing - sy0);
					buf[x1] += triangleArea(area, ((x1 + 1) as float32) - xTop);
					if (yFinal > yBottom) {
						yFinal = yBottom;
						dy = (yFinal - yCrossing) / ((x2 - (x1 + 1)) as float32);
					}
					const step: float32 = sign * dy;
					for (let x: int32 = x1 + 1; x < x2; x++) {
						buf[x] += area + step / 2;
						area += step;
					}
					const rightEdge = (x2 as float32) + 1.0;
					buf[x2] +=
						area +
						sign *
							positionTrapezoidArea(
								sy1 - yFinal,
								x2 as float32,
								rightEdge,
								xBottom,
								rightEdge,
							);
					const filledEnd = fillBase + x2;
					buf[filledEnd] += sign * (sy1 - sy0);
				}
			} else {
				for (let x: int32 = 0; x < len; x++) {
					const y0 = yTop;
					const left = x as float32;
					const right = (x + 1) as float32;
					const x3 = xb;
					const y3 = yBottom;
					const y1: float32 = (left - x0) / dx + yTop;
					const y2: float32 = (right - x0) / dx + yTop;
					if (x0 < left && x3 > right) {
						handleClippedEdge(buf, 0, x, e, x0, y0, left, y1);
						handleClippedEdge(buf, 0, x, e, left, y1, right, y2);
						handleClippedEdge(buf, 0, x, e, right, y2, x3, y3);
					} else if (x3 < left && x0 > right) {
						handleClippedEdge(buf, 0, x, e, x0, y0, right, y2);
						handleClippedEdge(buf, 0, x, e, right, y2, left, y1);
						handleClippedEdge(buf, 0, x, e, left, y1, x3, y3);
					} else if (x0 < left && x3 > left) {
						handleClippedEdge(buf, 0, x, e, x0, y0, left, y1);
						handleClippedEdge(buf, 0, x, e, left, y1, x3, y3);
					} else if (x3 < left && x0 > left) {
						handleClippedEdge(buf, 0, x, e, x0, y0, left, y1);
						handleClippedEdge(buf, 0, x, e, left, y1, x3, y3);
					} else if (x0 < right && x3 > right) {
						handleClippedEdge(buf, 0, x, e, x0, y0, right, y2);
						handleClippedEdge(buf, 0, x, e, right, y2, x3, y3);
					} else if (x3 < right && x0 > right) {
						handleClippedEdge(buf, 0, x, e, x0, y0, right, y2);
						handleClippedEdge(buf, 0, x, e, right, y2, x3, y3);
					} else {
						handleClippedEdge(buf, 0, x, e, x0, y0, x3, y3);
					}
				}
			}
		}
		at = e.next;
	}
}

// stbtt__rasterize_sorted_edges (rasterizer version 2): `edges[n]` is the sentinel.
export function rasterizeSortedEdges(
	pixels: Span<uint8>,
	width: int32,
	height: int32,
	stride: int32,
	edges: Edge[],
	n: int32,
	offX: int32,
	offY: int32,
): void {
	const arena: ActiveEdge[] = [];
	let active: int32 = -1;
	const buf: float32[] = new Array<float32>(width * 2 + 1);
	let y: int32 = offY;
	let ei: int32 = 0;
	let sentinel = edges[n];
	sentinel.y0 = ((offY + height) as float32) + 1;
	edges[n] = sentinel;
	for (let j: int32 = 0; j < height; j++) {
		const scanYTop: float32 = (y as float32) + 0.0;
		const scanYBottom: float32 = (y as float32) + 1.0;
		for (let i: int32 = 0; i < width * 2 + 1; i++) {
			buf[i] = 0;
		}
		let previous: int32 = -1;
		let at = active;
		while (at >= 0) {
			const z = arena[at];
			if (z.ey <= scanYTop) {
				if (previous < 0) {
					active = z.next;
				} else {
					arena[previous].next = z.next;
				}
			} else {
				previous = at;
			}
			at = z.next;
		}
		while (edges[ei].y0 <= scanYBottom) {
			if (edges[ei].y0 != edges[ei].y1) {
				let z = newActive(edges[ei], offX, scanYTop);
				if (j == 0 && offY != 0) {
					if (z.ey < scanYTop) {
						z.ey = scanYTop;
					}
				}
				z.next = active;
				arena.push(z);
				active = (arena.length as int32) - 1;
			}
			ei += 1;
		}
		if (active >= 0) {
			fillActiveEdges(buf, width + 1, width, arena, active, scanYTop);
		}
		let sum: float32 = 0;
		for (let i: int32 = 0; i < width; i++) {
			sum += buf[width + i];
			let k: float32 = buf[i] + sum;
			k = (Math.abs(k as float64) as float32) * 255 + 0.5;
			let m = truncInt(k as float64);
			if (m > 255) {
				m = 255;
			}
			pixels[j * stride + i] = (m & 0xFF) as uint8;
		}
		at = active;
		while (at >= 0) {
			arena[at].fx += arena[at].fdx;
			at = arena[at].next;
		}
		y += 1;
	}
}
