import { Vec2, Color, Transform2D, vec2 } from "../types";

export enum PaintKind {
	Solid,
	Linear,
	Radial,
}

export struct GradientStop {
	offset: float32;
	color: Color;
}

export interface Paint {
	kind: PaintKind;
	color: Color;
	matrix: Transform2D;
	geometry: float32[];
	stops: GradientStop[];
}

export const IDENTITY: Transform2D = { a: 1.0, b: 0.0, c: 0.0, d: 1.0, tx: 0.0, ty: 0.0 };
const TRANSPARENT: Color = { r: 0.0, g: 0.0, b: 0.0, a: 0.0 };

export function solid(this typeof Paint, color: Color): Paint {
	return { kind: PaintKind.Solid, color: color, matrix: IDENTITY, geometry: [], stops: [] };
}

export function linear(
	this typeof Paint, matrix: Transform2D, x1: float32, y1: float32, x2: float32, y2: float32,
	stops: GradientStop[],
): Paint {
	return {
		kind: PaintKind.Linear, color: TRANSPARENT, matrix: matrix, geometry: [x1, y1, x2, y2],
		stops: stops,
	};
}

export function radial(
	this typeof Paint, matrix: Transform2D, cx: float32, cy: float32, r: float32, fx: float32,
	fy: float32, stops: GradientStop[],
): Paint {
	return {
		kind: PaintKind.Radial, color: TRANSPARENT, matrix: matrix, geometry: [cx, cy, r, fx, fy],
		stops: stops,
	};
}

export function unitFocal(g: float32[]): Vec2 {
	return vec2((g[3] - g[0]) / g[2], (g[4] - g[1]) / g[2]);
}
