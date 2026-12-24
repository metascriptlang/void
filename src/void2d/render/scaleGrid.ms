import { Scene2D, Content2D, GRID_REPEATS_BORDERS, GRID_REPEATS_CENTER } from "../node";
import { imageQuadUV } from "../draw";
import { Color, Tile, Transform2D, vec2 } from "../types";
import { BlendMode } from "../../gpu/state";
import { tileOffsetX, tileOffsetY } from "./extents";

export function renderScaleGrid(s: Scene2D, i: int32, world: Transform2D, col: Color): void {
	drawScaleGrid(s.contents[i], s.payloads[i], s.contents[i].tile, world, col, s.paints[i].blend);
}

struct GridSpan {
	to0: float32;
	to1: float32;
	from0: float32;
	from1: float32;
}

const GRID_SEAM: float32 = 0.001;

function gridPieces(cell: GridSpan, repeats: boolean): int32 {
	const step: float32 = cell.from1 - cell.from0;
	if (!repeats) { return 1; }
	if (step <= 0.0 || cell.to1 <= cell.to0) { return 0; }
	return Math.ceil(((cell.to1 - cell.to0) / step - GRID_SEAM) as float64) as int32;
}

function gridPiece(cell: GridSpan, repeats: boolean, k: int32, count: int32): GridSpan {
	if (!repeats) { return cell; }
	const step: float32 = cell.from1 - cell.from0;
	const start: float32 = cell.to0 + (k as float32) * step;
	const end: float32 = k + 1 == count ? cell.to1 : start + step;
	return { to0: start, to1: end, from0: cell.from0, from1: cell.from0 + end - start };
}

function drawScaleGrid(
	grid: Content2D, repeats: int32, t: Tile, world: Transform2D, col: Color, blend: BlendMode,
): void {
	const srcW: float32 = t.w;
	const srcH: float32 = t.h;
	if (srcW <= 0.0 || srcH <= 0.0) { return; }
	const ox: float32 = tileOffsetX(t, grid.w);
	const oy: float32 = tileOffsetY(t, grid.h);
	const sx: float32[4] = [0.0, grid.borderL, srcW - grid.borderR, srcW];
	const sy: float32[4] = [0.0, grid.borderT, srcH - grid.borderB, srcH];
	const dx: float32[4] = [ox, ox + grid.borderL, ox + grid.w - grid.borderR, ox + grid.w];
	const dy: float32[4] = [oy, oy + grid.borderT, oy + grid.h - grid.borderB, oy + grid.h];
	const du: float32 = t.u1 - t.u0;
	const dv: float32 = t.v1 - t.v0;
	for (let cj: int32 = 0; cj < 3; cj++) {
		for (let ci: int32 = 0; ci < 3; ci++) {
			const on: boolean =
				(repeats & (ci == 1 && cj == 1 ? GRID_REPEATS_CENTER : GRID_REPEATS_BORDERS)) != 0;
			const wide: GridSpan =
				{ to0: dx[ci], to1: dx[ci + 1], from0: sx[ci], from1: sx[ci + 1] };
			const tall: GridSpan =
				{ to0: dy[cj], to1: dy[cj + 1], from0: sy[cj], from1: sy[cj + 1] };
			const across: boolean = on && ci == 1;
			const down: boolean = on && cj == 1;
			const columns: int32 = gridPieces(wide, across);
			const rows: int32 = gridPieces(tall, down);
			for (let r: int32 = 0; r < rows; r++) {
				const y: GridSpan = gridPiece(tall, down, r, rows);
				for (let k: int32 = 0; k < columns; k++) {
					const x: GridSpan = gridPiece(wide, across, k, columns);
					imageQuadUV(
						t.source.view(), t.alphaPremultiplied,
						t.u0 + (x.from0 / srcW) * du, t.v0 + (y.from0 / srcH) * dv,
						t.u0 + (x.from1 / srcW) * du, t.v0 + (y.from1 / srcH) * dv,
						vec2(x.to0, y.to0) * world, vec2(x.to1, y.to0) * world,
						vec2(x.to1, y.to1) * world, vec2(x.to0, y.to1) * world, col, blend,
					);
				}
			}
		}
	}
}
