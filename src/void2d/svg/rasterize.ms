import {
	FILLRULE_NONZERO,
	PAINT_NONE,
	PAINT_ORDER_FILL,
	PAINT_ORDER_STROKE,
	Paint,
	SvgImage,
} from "./image";
import { absf } from "./xform";
import { Rasterizer } from "./rasterize/state";
import { flattenShape } from "./rasterize/flatten";
import { MITER_SCALE_LIMIT, flattenShapeStroke } from "./rasterize/stroke";
import { sortEdges } from "./rasterize/edgeSort";
import { Cache, initPaint } from "./rasterize/paint";
import {
	SUBSAMPLES,
	FIX,
	INT32_LIMIT,
	rasterizeSortedEdges,
} from "./rasterize/scanline";

const MITER_REACH: float32 = (Math.sqrt(MITER_SCALE_LIMIT as float64) *
	0.5) as float32;

const EDGE_REACH: float32 = INT32_LIMIT / (FIX as float32) / 2.0;
const MIN_STROKE_WIDTH: float32 = 0.01;

export function fixedPointRefusal(
	image: SvgImage,
	scale: float32,
	offset: float32,
): string {
	for (const shape of image.shapes) {
		if (!shape.visible) {
			continue;
		}
		const stroked =
			shape.stroke.kind != PAINT_NONE &&
			shape.strokeWidth * scale > MIN_STROKE_WIDTH;
		if (!stroked && shape.fill.kind == PAINT_NONE) {
			continue;
		}
		const reach: float32 = stroked
			? shape.strokeWidth * scale * MITER_REACH
			: 0.0;
		if (!(offset + reach < EDGE_REACH)) {
			return "a stroke width past the rasterizer's fixed-point reach at the largest mask";
		}
		for (const path of shape.paths) {
			for (let i: int32 = 0; i < path.npts * 2; i++) {
				const v = path.pts[i];
				if (v != v) {
					return "a non-finite coordinate";
				}
				if (!(absf(v) * scale + offset + reach < EDGE_REACH)) {
					return "a coordinate past the rasterizer's fixed-point reach at the largest mask";
				}
			}
		}
	}
	return "";
}

function placeEdges(r: Rasterizer, tx: float32, ty: float32): void {
	for (let i: int32 = 0; i < r.nedges; i++) {
		r.ex0[i] = tx + r.ex0[i];
		const y0: float32 = (ty + r.ey0[i]) * (SUBSAMPLES as float32);
		r.ey0[i] = y0;
		r.ex1[i] = tx + r.ex1[i];
		const y1: float32 = (ty + r.ey1[i]) * (SUBSAMPLES as float32);
		r.ey1[i] = y1;
	}
}

function startPass(r: Rasterizer): void {
	r.freelist = -1;
	r.na = 0;
	r.nedges = 0;
}

function fillEdges(
	r: Rasterizer,
	dst: Span<uint8>,
	tx: float32,
	ty: float32,
	scale: float32,
	cache: Cache,
	paint: Paint,
	opacity: float32,
	fillRule: int32,
): void {
	placeEdges(r, tx, ty);
	if (r.nedges != 0) {
		sortEdges(r);
	}
	initPaint(cache, paint, opacity);
	rasterizeSortedEdges(r, dst, tx, ty, scale, cache, fillRule);
}

// nsvgRasterize with tessellation tolerance 0.05, as the alpha channel of a w x h image.
export function rasterize(
	image: SvgImage,
	tx: float32,
	ty: float32,
	scale: float32,
	w: int32,
	h: int32,
): Vec<uint8> {
	const r = new Rasterizer();
	r.width = w;
	r.height = h;
	let dst: Vec<uint8> = new Array(w * h);
	for (let i: int32 = 0; i < w * h; i++) {
		dst[i] = 0;
	}
	for (let i: int32 = 0; i < w; i++) {
		r.scanline.push(0);
	}
	const cache = new Cache();

	for (let k: int32 = 0; k < (image.shapes.length as int32); k++) {
		const shape = image.shapes[k];
		if (!shape.visible) {
			continue;
		}
		for (let j: int32 = 0; j < 3; j++) {
			const order = (shape.paintOrder >> (2 * j)) & 3;
			if (order == PAINT_ORDER_FILL && shape.fill.kind != PAINT_NONE) {
				startPass(r);
				flattenShape(r, shape, scale);
				fillEdges(
					r,
					dst,
					tx,
					ty,
					scale,
					cache,
					shape.fill,
					shape.opacity,
					shape.fillRule,
				);
			}
			const width: float32 = shape.strokeWidth * scale;
			if (
				order == PAINT_ORDER_STROKE &&
				shape.stroke.kind != PAINT_NONE &&
				width > MIN_STROKE_WIDTH
			) {
				startPass(r);
				flattenShapeStroke(r, shape, scale);
				fillEdges(
					r,
					dst,
					tx,
					ty,
					scale,
					cache,
					shape.stroke,
					shape.opacity,
					FILLRULE_NONZERO,
				);
			}
		}
	}
	return dst;
}
