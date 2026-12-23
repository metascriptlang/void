import { Vertex, VERTEX_CUBIC, VERTEX_CURVE, VERTEX_LINE } from "../trueType/fontInfo";
import { Point, tesselateCubic } from "../trueType/rasterize";
import { shortOf } from "./outline";

const FLATTEN_REACH: float32 = 32000.0;
const FLATTEN_GRID_LIMIT: int32 = 16;

function absF(value: float32): float32 {
	return Math.abs(value as float64) as float32;
}

function outlineQuantise(value: float32, grid: int32): int16 {
	return shortOf(
		Math.floor((value * (grid as float32) + 0.5) as float64) as float32,
	);
}

export struct Flattened {
	vertices: Vec<Vertex>;
	grid: int32;
}

export function flattenCubics(
	input: Vec<Vertex>,
	flatness: float32,
): Flattened {
	let reach: float32 = 1.0;
	const count = input.length as int32;
	for (let i: int32 = 0; i < count; i++) {
		const v = input[i];
		const used: int32 = match (v.kind) {
			VERTEX_CUBIC => 6,VERTEX_CURVE => 4,_ => 2,
		};
		for (let k: int32 = 0; k < used; k++) {
			const coordinate: int16 = match (k) {
				0 => v.x,1 => v.y,2 => v.cx,3 => v.cy,4 => v.cx1,_ => v.cy1,
			};
			const value = coordinate as float32;
			if (absF(value) > reach) {
				reach = absF(value);
			}
		}
	}
	let grid: int32 = 1;
	while (
		grid < FLATTEN_GRID_LIMIT &&
		reach * ((grid * 2) as float32) <= FLATTEN_REACH
	) {
		grid *= 2;
	}
	const flatnessSquared: float32 = flatness * flatness;
	let out: Vec<Vertex> = [];
	let px: float32 = 0.0;
	let py: float32 = 0.0;
	for (let i: int32 = 0; i < count; i++) {
		const v = input[i];
		if (v.kind == VERTEX_CUBIC) {
			let points: Vec<Point> = [];
			tesselateCubic(
				points,
				px,
				py,
				v.cx as float32,
				v.cy as float32,
				v.cx1 as float32,
				v.cy1 as float32,
				v.x as float32,
				v.y as float32,
				flatnessSquared,
				0,
			);
			for (let k: int32 = 0; k < (points.length as int32); k++) {
				out.push({
					x: outlineQuantise(points[k].x, grid),
					y: outlineQuantise(points[k].y, grid),
					cx: 0,
					cy: 0,
					cx1: 0,
					cy1: 0,
					kind: VERTEX_LINE,
				});
			}
		} else {
			out.push({
				x: outlineQuantise(v.x as float32, grid),
				y: outlineQuantise(v.y as float32, grid),
				cx: outlineQuantise(v.cx as float32, grid),
				cy: outlineQuantise(v.cy as float32, grid),
				cx1: v.cx1,
				cy1: v.cy1,
				kind: v.kind,
			});
		}
		px = v.x as float32;
		py = v.y as float32;
	}
	return { vertices: out, grid: grid };
}
