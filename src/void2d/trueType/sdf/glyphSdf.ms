import { FontInfo, VERTEX_CURVE, VERTEX_LINE, truncInt } from "../fontInfo";
import { getGlyphShape } from "../../trueType";
import { getGlyphBitmapBoxSubpixel } from "../rasterize";
import { minF, maxF, computeCrossingsX } from "./crossings";
import { solveCubic, squaredDistance } from "./cubic";

export struct Sdf {
	data: uint8[];
	width: int32;
	height: int32;
	xoff: int32;
	yoff: int32;
}

// stbtt_GetGlyphSDF: null for scale 0 or an empty glyph.
export function getGlyphSDF(
	info: FontInfo,
	scale: float32,
	glyph: int32,
	padding: int32,
	onedgeValue: uint8,
	pixelDistScale: float32,
): Sdf | null {
	const scaleX: float32 = scale;
	let scaleY: float32 = scale;
	if (scale == 0) {
		return null;
	}

	const box = getGlyphBitmapBoxSubpixel(info, glyph, scale, scale, 0.0, 0.0);
	if (box.x0 == box.x1 || box.y0 == box.y1) {
		return null;
	}
	const ix0 = box.x0 - padding;
	const iy0 = box.y0 - padding;
	const ix1 = box.x1 + padding;
	const iy1 = box.y1 + padding;
	const w = ix1 - ix0;
	const h = iy1 - iy0;

	scaleY = -scaleY;

	const eps2: float32 = (1.0 / 1024) * (1.0 / 1024);
	const verts = getGlyphShape(info, glyph);
	const numVerts = verts.length as int32;
	const data: uint8[] = new Array<uint8>(w * h);
	const precompute: float32[] = new Array<float32>(numVerts);
	const hits: float32[] = new Array<float32>(4);
	const res: float32[] = new Array<float32>(3);

	let j: int32 = numVerts - 1;
	for (let i: int32 = 0; i < numVerts; i++) {
		const v = verts[i];
		match (v.kind) {
			VERTEX_LINE => {
				const x0: float32 = (v.x as float32) * scaleX;
				const y0: float32 = (v.y as float32) * scaleY;
				const x1: float32 = (verts[j].x as float32) * scaleX;
				const y1: float32 = (verts[j].y as float32) * scaleY;
				const dist: float32 = Math.sqrt(
					((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0)) as float64,
				) as float32;
				precompute[i] = (dist < 1.0 / 1024) ? 0.0 : 1.0 / dist;
			},
			VERTEX_CURVE => {
				const x2: float32 = (verts[j].x as float32) * scaleX;
				const y2: float32 = (verts[j].y as float32) * scaleY;
				const x1: float32 = (v.cx as float32) * scaleX;
				const y1: float32 = (v.cy as float32) * scaleY;
				const x0: float32 = (v.x as float32) * scaleX;
				const y0: float32 = (v.y as float32) * scaleY;
				const bx: float32 = x0 - 2 * x1 + x2;
				const by: float32 = y0 - 2 * y1 + y2;
				const len2: float32 = bx * bx + by * by;
				precompute[i] = len2 >= eps2 ? 1.0 / len2 : 0.0;
			},
			_ => {
				precompute[i] = 0.0;
			},
		};
		j = i;
	}

	for (let y: int32 = iy0; y < iy1; y++) {
		for (let x: int32 = ix0; x < ix1; x++) {
			let minDist: float32 = 999999.0;
			const sx: float32 = (x as float32) + 0.5;
			const sy: float32 = (y as float32) + 0.5;
			const xGspace: float32 = sx / scaleX;
			const yGspace: float32 = sy / scaleY;

			const winding = computeCrossingsX(xGspace, yGspace, verts, hits);

			for (let i: int32 = 0; i < numVerts; i++) {
				const v = verts[i];
				const x0: float32 = (v.x as float32) * scaleX;
				const y0: float32 = (v.y as float32) * scaleY;

				if (v.kind == VERTEX_LINE && precompute[i] != 0.0) {
					const x1: float32 = (verts[i - 1].x as float32) * scaleX;
					const y1: float32 = (verts[i - 1].y as float32) * scaleY;

					const dist2 = squaredDistance(x0, y0, sx, sy);
					if (dist2 < minDist * minDist) {
						minDist = Math.sqrt(dist2 as float64) as float32;
					}

					const dist: float32 =
						(Math.abs(
							((x1 - x0) * (y0 - sy) - (y1 - y0) * (x0 - sx)) as float64,
						) as float32) * precompute[i];
					if (dist < minDist) {
						const dx: float32 = x1 - x0;
						const dy: float32 = y1 - y0;
						const px: float32 = x0 - sx;
						const py: float32 = y0 - sy;
						const t: float32 = -(px * dx + py * dy) / (dx * dx + dy * dy);
						if (t >= 0.0 && t <= 1.0) {
							minDist = dist;
						}
					}
				} else if (v.kind == VERTEX_CURVE) {
					const x2: float32 = (verts[i - 1].x as float32) * scaleX;
					const y2: float32 = (verts[i - 1].y as float32) * scaleY;
					const x1: float32 = (v.cx as float32) * scaleX;
					const y1: float32 = (v.cy as float32) * scaleY;
					const boxX0 = minF(minF(x0, x1), x2);
					const boxY0 = minF(minF(y0, y1), y2);
					const boxX1 = maxF(maxF(x0, x1), x2);
					const boxY1 = maxF(maxF(y0, y1), y2);
					if (
						sx > boxX0 - minDist &&
						sx < boxX1 + minDist &&
						sy > boxY0 - minDist &&
						sy < boxY1 + minDist
					) {
						let num: int32 = 0;
						const ax: float32 = x1 - x0;
						const ay: float32 = y1 - y0;
						const bx: float32 = x0 - 2 * x1 + x2;
						const by: float32 = y0 - 2 * y1 + y2;
						const mx: float32 = x0 - sx;
						const my: float32 = y0 - sy;
						res[0] = 0;
						res[1] = 0;
						res[2] = 0;
						const aInv: float32 = precompute[i];
						if (aInv == 0.0) {
							const a: float32 = 3 * (ax * bx + ay * by);
							const b: float32 = 2 * (ax * ax + ay * ay) + (mx * bx + my * by);
							const c: float32 = mx * ax + my * ay;
							if (Math.abs(a as float64) < (eps2 as float64)) {
								if (Math.abs(b as float64) >= (eps2 as float64)) {
									res[num] = -c / b;
									num += 1;
								}
							} else {
								const discriminant: float32 = b * b - 4 * a * c;
								if (discriminant < 0) {
									num = 0;
								} else {
									const root: float32 = Math.sqrt(
										discriminant as float64,
									) as float32;
									res[0] = (-b - root) / (2 * a);
									res[1] = (-b + root) / (2 * a);
									num = 2;
								}
							}
						} else {
							const b: float32 = 3 * (ax * bx + ay * by) * aInv;
							const c: float32 =
								(2 * (ax * ax + ay * ay) + (mx * bx + my * by)) * aInv;
							const d: float32 = (mx * ax + my * ay) * aInv;
							num = solveCubic(b, c, d, res);
						}
						let dist2 = squaredDistance(x0, y0, sx, sy);
						if (dist2 < minDist * minDist) {
							minDist = Math.sqrt(dist2 as float64) as float32;
						}

						let k: int32 = 0;
						while (k < 3) {
							if (num >= k + 1 && res[k] >= 0.0 && res[k] <= 1.0) {
								const t: float32 = res[k];
								const it: float32 = 1.0 - t;
								const px: float32 = it * it * x0 + 2 * t * it * x1 + t * t * x2;
								const py: float32 = it * it * y0 + 2 * t * it * y1 + t * t * y2;
								dist2 = squaredDistance(px, py, sx, sy);
								if (dist2 < minDist * minDist) {
									minDist = Math.sqrt(dist2 as float64) as float32;
								}
							}
							k += 1;
						}
					}
				}
			}
			if (winding == 0) {
				minDist = -minDist;
			}
			let val: float32 = (onedgeValue as float32) + pixelDistScale * minDist;
			if (val < 0) {
				val = 0;
			} else if (val > 255) {
				val = 255;
			}
			data[(y - iy0) * w + (x - ix0)] = (truncInt(val as float64) &
				0xFF) as uint8;
		}
	}
	return { data: data, width: w, height: h, xoff: ix0, yoff: iy0 };
}
