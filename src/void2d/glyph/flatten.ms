import { Vertex, VERTEX_CUBIC, VERTEX_CURVE, VERTEX_LINE } from "../trueType/fontInfo";
import { Point, tesselateCubic } from "../trueType/rasterize";
import { shortOf } from "./outline";

const FLATTEN_REACH: float32 = 32000.0;
const FLATTEN_GRID_LIMIT: int32 = 16;

function outlineQuantise(value: float32, grid: int32): int16 {
	return shortOf(
		Math.floor((value * (grid as float32) + 0.5) as float64) as float32,
	);
}

export struct Flattened {
	vertices: Vec<Vertex>;
	grid: int32;
}

function farther(reach: float32, x: int16, y: int16): float32 {
	const across: float32 = Math.abs(x as float64) as float32;
	const down: float32 = Math.abs(y as float64) as float32;
	return Math.max(reach, Math.max(across, down));
}

function reachOf(vertices: Readonly<Span<Vertex>>): float32 {
	let reach: float32 = 1.0;
	for (const v of vertices) {
		reach = farther(reach, v.x, v.y);
		if (v.kind == VERTEX_CURVE || v.kind == VERTEX_CUBIC) {
			reach = farther(reach, v.cx, v.cy);
		}
		if (v.kind == VERTEX_CUBIC) {
			reach = farther(reach, v.cx1, v.cy1);
		}
	}
	return reach;
}

// The finest power-of-two grid whose coordinates still fit an int16.
function gridFor(reach: float32): int32 {
	let grid: int32 = 1;
	while (
		grid < FLATTEN_GRID_LIMIT &&
		reach * ((grid * 2) as float32) <= FLATTEN_REACH
	) {
		grid *= 2;
	}
	return grid;
}

export function flattenCubics(
	input: Vec<Vertex>,
	flatness: float32,
): Flattened {
	const grid = gridFor(reachOf(input));
	const flatnessSquared: float32 = flatness * flatness;
	let out: Vec<Vertex> = [];
	let px: float32 = 0.0;
	let py: float32 = 0.0;
	for (const v of input) {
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
			for (const point of points) {
				out.push({
					x: outlineQuantise(point.x, grid),
					y: outlineQuantise(point.y, grid),
					cx: 0,
					cy: 0,
					cx1: 0,
					cy1: 0,
					kind: VERTEX_LINE,
				});
			}
		} else {
			out.push({
				...v,
				x: outlineQuantise(v.x as float32, grid),
				y: outlineQuantise(v.y as float32, grid),
				cx: outlineQuantise(v.cx as float32, grid),
				cy: outlineQuantise(v.cy as float32, grid),
			});
		}
		px = v.x as float32;
		py = v.y as float32;
	}
	return { vertices: out, grid };
}
