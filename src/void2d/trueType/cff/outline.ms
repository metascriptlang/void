import { Vertex, VERTEX_CUBIC, VERTEX_LINE, VERTEX_MOVE, truncInt, wrapInt16 } from "../fontInfo";

export struct CsCtx {
	bounds: boolean;
	started: boolean;
	firstX: float32;
	firstY: float32;
	x: float32;
	y: float32;
	minX: int32;
	maxX: int32;
	minY: int32;
	maxY: int32;
	vertices: Vec<Vertex>;
	numVertices: int32;
}

export function newCtx(bounds: boolean): CsCtx {
	return {
		bounds: bounds,
		started: false,
		firstX: 0,
		firstY: 0,
		x: 0,
		y: 0,
		minX: 0,
		maxX: 0,
		minY: 0,
		maxY: 0,
		vertices: [],
		numVertices: 0,
	};
}

function trackVertex(this ref c: CsCtx, x: int32, y: int32): void {
	if (x > c.maxX || !c.started) {
		c.maxX = x;
	}
	if (y > c.maxY || !c.started) {
		c.maxY = y;
	}
	if (x < c.minX || !c.started) {
		c.minX = x;
	}
	if (y < c.minY || !c.started) {
		c.minY = y;
	}
	c.started = true;
}

function addVertex(
	this ref c: CsCtx,
	kind: uint8,
	x: int32,
	y: int32,
	cx: int32,
	cy: int32,
	cx1: int32,
	cy1: int32,
): void {
	if (c.bounds) {
		c.trackVertex(x, y);
		if (kind == VERTEX_CUBIC) {
			c.trackVertex(cx, cy);
			c.trackVertex(cx1, cy1);
		}
	} else {
		c.vertices.push({
			x: wrapInt16(x),
			y: wrapInt16(y),
			cx: wrapInt16(cx),
			cy: wrapInt16(cy),
			cx1: wrapInt16(cx1),
			cy1: wrapInt16(cy1),
			kind: kind,
		});
	}
	c.numVertices += 1;
}

export function closeShape(this ref c: CsCtx): void {
	if (c.firstX != c.x || c.firstY != c.y) {
		c.addVertex(
			VERTEX_LINE,
			truncInt(c.firstX as float64),
			truncInt(c.firstY as float64),
			0,
			0,
			0,
			0,
		);
	}
}

export function rMoveTo(this ref c: CsCtx, dx: float32, dy: float32): void {
	c.closeShape();
	c.x = c.x + dx;
	c.y = c.y + dy;
	c.firstX = c.x;
	c.firstY = c.y;
	c.addVertex(
		VERTEX_MOVE,
		truncInt(c.x as float64),
		truncInt(c.y as float64),
		0,
		0,
		0,
		0,
	);
}

export function rLineTo(this ref c: CsCtx, dx: float32, dy: float32): void {
	c.x += dx;
	c.y += dy;
	c.addVertex(
		VERTEX_LINE,
		truncInt(c.x as float64),
		truncInt(c.y as float64),
		0,
		0,
		0,
		0,
	);
}

export function rCurveTo(
	this ref c: CsCtx,
	dx1: float32,
	dy1: float32,
	dx2: float32,
	dy2: float32,
	dx3: float32,
	dy3: float32,
): void {
	const cx1: float32 = c.x + dx1;
	const cy1: float32 = c.y + dy1;
	const cx2: float32 = cx1 + dx2;
	const cy2: float32 = cy1 + dy2;
	c.x = cx2 + dx3;
	c.y = cy2 + dy3;
	c.addVertex(
		VERTEX_CUBIC,
		truncInt(c.x as float64),
		truncInt(c.y as float64),
		truncInt(cx1 as float64),
		truncInt(cy1 as float64),
		truncInt(cx2 as float64),
		truncInt(cy2 as float64),
	);
}
