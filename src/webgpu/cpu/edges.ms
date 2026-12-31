// Which pixels a shape covers. A corner sits on a grid of 1/256 of a pixel, as D3D11.3's
// rasteriser holds it (functional specification, 3.4.1), so an edge test is exact and two triangles
// agree on the edge they share.
export const SUBPIXELS: int64 = 256;
export const snapped: int64[] = [0, 0, 0, 0, 0, 0, 0, 0];

// The pixels of a row, `from` inclusive and `to` not.
export struct Run {
	from: int32;
	to: int32;
}

export struct Edge {
	x: int64;
	y: int64;
	dx: int64;
	dy: int64;
	least: int64;
}

// Every pixel is inside it: the fourth edge of a triangle.
export const NO_EDGE: Edge = { x: 0, y: 0, dx: 0, dy: 0, least: 0 };

// Whether a pixel centre that lies on the edge belongs to it: a top or a left edge of a triangle
// wound clockwise on the screen, so two triangles that share an edge draw its pixels once.
function ownsEdge(dx: int64, dy: int64): boolean {
	return dy < 0 || (dy == 0 && dx > 0);
}

export function edgeFrom(from: int32, to: int32): Edge {
	const dx = snapped[to * 2] - snapped[from * 2];
	const dy = snapped[to * 2 + 1] - snapped[from * 2 + 1];
	return {
		x: snapped[from * 2],
		y: snapped[from * 2 + 1],
		dx,
		dy,
		least: ownsEdge(dx, dy) ? 0 : 1,
	};
}

function centre(pixel: int32): int64 {
	return (pixel as int64) * SUBPIXELS + SUBPIXELS / 2;
}

function holds(this edge: Edge, x: int32, y: int32): boolean {
	return edge.dx * (centre(y) - edge.y) - edge.dy * (centre(x) - edge.x) >= edge.least;
}

// Whether the edge leaves any pixel of the rectangle inside; x1 and y1 are past its last.
export function reaches(this edge: Edge, x0: int32, y0: int32, x1: int32, y1: int32): boolean {
	return edge.holds(edge.dy > 0 ? x0 : x1 - 1, edge.dx > 0 ? y1 - 1 : y0);
}

function floorDivided(a: int64, b: int64): int64 {
	const whole = a / b;
	return a % b != 0 && a < 0 ? whole - 1 : whole;
}

// The part of row y whose pixel centres are inside the edge.
export function cut(this edge: Edge, run: Run, y: int32): Run {
	const room = edge.dx * (centre(y) - edge.y) - edge.dy * (centre(0) - edge.x) - edge.least;
	if (edge.dy == 0) {
		return room >= 0 ? run : { from: run.from, to: run.from };
	}
	if (edge.dy > 0) {
		const last = floorDivided(room, edge.dy * SUBPIXELS);
		return { from: run.from, to: Math.min(run.to as int64, last + 1) as int32 };
	}
	const first = -floorDivided(room, -edge.dy * SUBPIXELS);
	return { from: Math.max(run.from as int64, first) as int32, to: run.to };
}
