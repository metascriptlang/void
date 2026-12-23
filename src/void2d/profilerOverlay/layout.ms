import { OverlayMode, NS_PER_MS, PACE_FRAMES } from "../profiler";
import { GLYPH_WIDTH, GLYPH_HEIGHT, glyphIndex, glyphRow } from "../profilerFont";
import { OverlayInk, OverlayRow, OverlayModel } from "./model";

export const CHAR_ADVANCE: int32 = GLYPH_WIDTH + 1;
export const LINE_ADVANCE: int32 = GLYPH_HEIGHT + 3;
export const PANEL_PADDING: int32 = 4;
export const CHART_WIDTH: int32 = PACE_FRAMES + 2;
export const CHART_PLOT_HEIGHT: int32 = 32;
export const CHART_HEIGHT: int32 = CHART_PLOT_HEIGHT + 2;
export const CHART_GRID: int32 = 20;
export const CHART_LEAST_NS: int64 = 34 * NS_PER_MS;

export struct CellRect {
	x: int32;
	y: int32;
	w: int32;
	h: int32;
	ink: OverlayInk;
}

export struct OverlayLayout {
	rects: Vec<CellRect>;
	widthCells: int32;
	heightCells: int32;
}

function runWidth(text: string): int32 { return (text.length as int32) * CHAR_ADVANCE; }

function textRects(
	ref rects: Vec<CellRect>,
	text: string,
	left: int32,
	top: int32,
	ink: OverlayInk,
): void {
	const length: int32 = text.length as int32;
	for (let c: int32 = 0; c < length; c++) {
		const glyph: int32 = glyphIndex(text.byteSlice(c, c + 1));
		const glyphLeft: int32 = left + c * CHAR_ADVANCE;
		for (let row: int32 = 0; row < GLYPH_HEIGHT; row++) {
			const bits: int32 = glyphRow(glyph, row);
			let column: int32 = 0;
			while (column < GLYPH_WIDTH) {
				if ((bits & (1 << (GLYPH_WIDTH - 1 - column))) == 0) {
					column = column + 1;
					continue;
				}
				const start: int32 = column;
				while (column < GLYPH_WIDTH && (bits & (1 << (GLYPH_WIDTH - 1 - column))) != 0) {
					column = column + 1;
				}
				rects.push({
					x: glyphLeft + start, y: top + row, w: column - start, h: 1, ink: ink,
				});
			}
		}
	}
}

// The duration at the top of the chart: CHART_LEAST_NS doubled until the slowest sample fits, so
// the scale holds still while the pace does.
export function chartTop(samples: Vec<int64>): int64 {
	let most: int64 = 0;
	for (const ns of samples) { if (ns > most) { most = ns; } }
	let top: int64 = CHART_LEAST_NS;
	while (top < most) { top = top * 2; }
	return top;
}

// One column a sample, the newest at the right; a column spans from the sample before it, so the
// run reads as a line.
function lineRects(
	ref rects: Vec<CellRect>,
	samples: Vec<int64>,
	scale: int64,
	left: int32,
	top: int32,
	ink: OverlayInk,
): void {
	const n: int32 = samples.length as int32;
	const last: int64 = (CHART_PLOT_HEIGHT - 1) as int64;
	let before: int32 = -1;
	for (let i: int32 = 0; i < n; i++) {
		const up: int32 = (samples[i] * last / scale) as int32;
		const y: int32 = CHART_PLOT_HEIGHT - 1 - up;
		const from: int32 = before < 0 || y < before ? y : before;
		const to: int32 = before > y ? before : y;
		rects.push({
			x: left + PACE_FRAMES - n + i, y: top + from, w: 1, h: to - from + 1, ink: ink,
		});
		before = y;
	}
}

function chartRects(ref rects: Vec<CellRect>, m: OverlayModel, left: int32, top: int32): void {
	const right: int32 = left + CHART_WIDTH - 1;
	for (let x: int32 = left + CHART_GRID; x < right; x += CHART_GRID) {
		rects.push({ x: x, y: top + 1, w: 1, h: CHART_PLOT_HEIGHT, ink: OverlayInk.Grid });
	}
	rects.push({ x: left, y: top, w: CHART_WIDTH, h: CHART_HEIGHT, ink: OverlayInk.Frame });
	const scale: int64 = Math.max(chartTop(m.paces), chartTop(m.draws));
	lineRects(rects, m.draws, scale, left + 1, top + 1, OverlayInk.Draw);
	lineRects(rects, m.paces, scale, left + 1, top + 1, OverlayInk.Pace);
}

export function layoutOverlay(m: OverlayModel): OverlayLayout {
	let rects: Vec<CellRect> = [];
	const rowCount: int32 = m.rows.length as int32;
	if (rowCount == 0) { return { rects: rects, widthCells: 0, heightCells: 0 }; }
	const full: boolean = m.mode == OverlayMode.Full;
	let widest: int32 = full ? CHART_WIDTH : 0;
	for (const row of m.rows) {
		let width: int32 = row.right == "" ? 0 : runWidth(" " + row.right);
		for (const run of row.left) { width = width + runWidth(run.text); }
		if (width > widest) { widest = width; }
	}
	const widthCells: int32 = widest + 2 * PANEL_PADDING;
	const heightCells: int32 = 2 * PANEL_PADDING + rowCount * LINE_ADVANCE +
		(full ? CHART_HEIGHT : 0);
	rects.push({ x: 0, y: 0, w: widthCells, h: heightCells, ink: OverlayInk.Panel });
	for (let i: int32 = 0; i < rowCount; i++) {
		const row: OverlayRow = m.rows[i];
		const top: int32 = PANEL_PADDING + i * LINE_ADVANCE;
		let left: int32 = PANEL_PADDING;
		for (const run of row.left) {
			textRects(rects, run.text, left, top, run.ink);
			left = left + runWidth(run.text);
		}
		textRects(rects, row.right, PANEL_PADDING + widest - runWidth(row.right), top,
			OverlayInk.Text);
	}
	if (full) { chartRects(rects, m, PANEL_PADDING, PANEL_PADDING + rowCount * LINE_ADVANCE); }
	return { rects: rects, widthCells: widthCells, heightCells: heightCells };
}
