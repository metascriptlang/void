import { FontInfo, GlyphBox, Vertex, truncInt } from "./fontInfo";
import { getGlyphBox, getGlyphShape } from "../trueType";
import { Vec2 } from "../types";
import { Flattened, flattenCurves } from "./rasterize/flatten";
import { Edge, insertionSortEdges, quicksortEdges } from "./rasterize/edges";
import { rasterizeSortedEdges } from "./rasterize/scanline";
export { Point, tesselateCubic } from "./rasterize/flatten";

const FLATNESS_IN_PIXELS: float32 = 0.35;

// stbtt_GetGlyphBitmapBoxSubpixel: the pixel box a glyph touches; zeros for an empty glyph.
export function getGlyphBitmapBoxSubpixel(
	info: FontInfo,
	glyph: int32,
	scaleX: float32,
	scaleY: float32,
	shiftX: float32,
	shiftY: float32,
): GlyphBox {
	const box = getGlyphBox(info, glyph);
	if (box == null) {
		return { x0: 0, y0: 0, x1: 0, y1: 0 };
	}
	const left = (box.x0 as float32) * scaleX + shiftX;
	const top = ((0 - box.y1) as float32) * scaleY + shiftY;
	const right = (box.x1 as float32) * scaleX + shiftX;
	const bottom = ((0 - box.y0) as float32) * scaleY + shiftY;
	return {
		x0: truncInt(Math.floor(left as float64)),
		y0: truncInt(Math.floor(top as float64)),
		x1: truncInt(Math.ceil(right as float64)),
		y1: truncInt(Math.ceil(bottom as float64)),
	};
}

function contourEdges(
	flat: Flattened,
	scaleX: float32,
	scaleY: float32,
	shiftX: float32,
	shiftY: float32,
	invert: boolean,
): Edge[] {
	const yScaleInv: float32 = invert ? -scaleY : scaleY;
	const edges: Edge[] = [];
	let m: int32 = 0;
	for (const count of flat.lengths) {
		let j = count - 1;
		for (let k: int32 = 0; k < count; k++) {
			const pj = flat.points[m + j];
			const pk = flat.points[m + k];
			j = k;
			if (pj.y == pk.y) {
				continue;
			}
			const flip = invert ? pj.y > pk.y : pj.y < pk.y;
			const a = flip ? pj : pk;
			const b = flip ? pk : pj;
			edges.push({
				x0: a.x * scaleX + shiftX,
				y0: a.y * yScaleInv + shiftY,
				x1: b.x * scaleX + shiftX,
				y1: b.y * yScaleInv + shiftY,
				invert: flip,
			});
		}
		m += count;
	}
	return edges;
}

function rasterizeEdges(
	pixels: Span<uint8>,
	width: int32,
	height: int32,
	stride: int32,
	edges: Edge[],
	offX: int32,
	offY: int32,
): void {
	const n = edges.length as int32;
	edges.push({ x0: 0, y0: 0, x1: 0, y1: 0, invert: false });
	quicksortEdges(edges, 0, n);
	insertionSortEdges(edges, n);
	rasterizeSortedEdges(pixels, width, height, stride, edges, n, offX, offY);
}

// The exact area of each pixel the triangles cover, for triangles that do not overlap: every one is
// walked the same way round, so the edges two of them share cancel.
export function rasterizeTriangles(
	pixels: Span<uint8>,
	width: int32,
	height: int32,
	positions: Readonly<Span<Vec2>>,
	triangles: Readonly<Span<int32>>,
	scale: float32,
	shiftX: float32,
	shiftY: float32,
): void {
	let flat: Flattened = { points: [], lengths: [] };
	for (let t: int32 = 0; t + 3 <= (triangles.length as int32); t += 3) {
		const a: Vec2 = positions[triangles[t]];
		const b: Vec2 = positions[triangles[t + 1]];
		const c: Vec2 = positions[triangles[t + 2]];
		const turnsLeft: boolean = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x) > 0.0;
		flat.points.push({ x: a.x, y: a.y });
		flat.points.push(turnsLeft ? { x: b.x, y: b.y } : { x: c.x, y: c.y });
		flat.points.push(turnsLeft ? { x: c.x, y: c.y } : { x: b.x, y: b.y });
		flat.lengths.push(3);
	}
	if (flat.lengths.length == 0) { return; }
	const edges = contourEdges(flat, scale, scale, shiftX, shiftY, false);
	rasterizeEdges(pixels, width, height, width, edges, 0, 0);
}

// stbtt_Rasterize: coverage of `vertices` into a width x height window of `pixels`.
export function rasterize(
	pixels: Span<uint8>,
	width: int32,
	height: int32,
	stride: int32,
	flatnessInPixels: float32,
	vertices: Readonly<Span<Vertex>>,
	scaleX: float32,
	scaleY: float32,
	shiftX: float32,
	shiftY: float32,
	offX: int32,
	offY: int32,
	invert: boolean,
): void {
	const scale: float32 = scaleX > scaleY ? scaleY : scaleX;
	const flat = flattenCurves(vertices, flatnessInPixels / scale);
	if (flat.lengths.length == 0) {
		return;
	}
	const edges = contourEdges(flat, scaleX, scaleY, shiftX, shiftY, invert);
	rasterizeEdges(pixels, width, height, stride, edges, offX, offY);
}

// stbtt_MakeGlyphBitmapSubpixel: the rasterizer glyph.c runs on a glyph's own outline.
export function makeGlyphBitmapSubpixel(
	info: FontInfo,
	pixels: Span<uint8>,
	outWidth: int32,
	outHeight: int32,
	outStride: int32,
	scaleX: float32,
	scaleY: float32,
	shiftX: float32,
	shiftY: float32,
	glyph: int32,
): void {
	const vertices = getGlyphShape(info, glyph);
	const box = getGlyphBitmapBoxSubpixel(info, glyph, scaleX, scaleY, shiftX, shiftY);
	if (outWidth != 0 && outHeight != 0) {
		rasterize(
			pixels,
			outWidth,
			outHeight,
			outStride,
			FLATNESS_IN_PIXELS,
			vertices,
			scaleX,
			scaleY,
			shiftX,
			shiftY,
			box.x0,
			box.y0,
			true,
		);
	}
}
