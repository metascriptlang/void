import { Color, rgba, identity2d } from "./types";
import { BlendMode } from "../gpu/state";
import { InstanceMode, UiInstance, uiInstance } from "./instance";
import { DrawContext2D, useContext, currentContext } from "./displayList";
import { openBracket, startContext, finishRecording, drawUiInstance } from "./draw";
import { contextGeneration } from "../gpu/door";
import { doorBackendName, doorDeviceName, doorValid } from "../gpu/doorGpu";
import {
	DurationRing, FrameProfiler, OverlayMode, NS_PER_MS, PACE_FRAMES, ringAt, ringCount,
} from "./profiler";
import { frameStats } from "./frameMarks";
import { AppEventType, NativeAppEvent } from "../platform/appEvent";
import { setEventFilter } from "../host/appWindow";
import { displayRate } from "../host/gpu";
import { FONT_CHARACTERS, GLYPH_WIDTH, GLYPH_HEIGHT, glyphIndex, glyphRow } from "./profilerFont";

export const CHAR_ADVANCE: int32 = GLYPH_WIDTH + 1;
export const LINE_ADVANCE: int32 = GLYPH_HEIGHT + 3;
export const PANEL_PADDING: int32 = 4;
export const PANEL_MARGIN: int32 = 6;
export const PANEL_RADIUS: int32 = 8;
export const CHART_RADIUS: int32 = 3;
export const CELL_LOGICAL: float32 = 1.0;
export const CHART_WIDTH: int32 = PACE_FRAMES + 2;
export const CHART_PLOT_HEIGHT: int32 = 32;
export const CHART_HEIGHT: int32 = CHART_PLOT_HEIGHT + 2;
export const CHART_GRID: int32 = 20;
export const CHART_LEAST_NS: int64 = 34 * NS_PER_MS;
export const REFRESH_FRAMES: int32 = 15;
export const DEVICE_CHARACTERS: int32 = 20;

export enum OverlayInk {
	Panel,
	Text,
	Worst,
	Pace,
	Draw,
	Frame,
	Grid,
}

export struct CellRect {
	x: int32;
	y: int32;
	w: int32;
	h: int32;
	ink: OverlayInk;
}

export struct TextRun {
	text: string;
	ink: OverlayInk;
}

export struct OverlayRow {
	left: Vec<TextRun>;
	right: string;
}

// What the panel draws into, the backend that draws it ("" when no device is open), the GPU's
// name ("" when unknown) and the display's refresh rate in Hz (0 when the host reports none).
export struct OverlayTarget {
	width: float32;
	height: float32;
	dpi: float32;
	backend: string;
	device: string;
	displayRate: float32;
}

export struct OverlayModel {
	mode: OverlayMode;
	rows: Vec<OverlayRow>;
	paces: Vec<int64>;
	draws: Vec<int64>;
}

export struct OverlayLayout {
	rects: Vec<CellRect>;
	widthCells: int32;
	heightCells: int32;
}

export function nextMode(mode: OverlayMode): OverlayMode {
	return match (mode) {
		OverlayMode.Hidden => OverlayMode.Minimal,
		OverlayMode.Minimal => OverlayMode.Full,
		OverlayMode.Full => OverlayMode.Hidden,
	};
}

// `value` / 100 with two decimals, right-aligned in six characters.
export function formatHundredths(value: int64): string {
	const fraction: int64 = value % 100;
	let out: string = `${value / 100}.${fraction < 10 ? "0" : ""}${fraction}`;
	while ((out.length as int32) < 6) { out = " " + out; }
	return out;
}

function hundredthsOfMs(ns: int64): int64 { return (ns + NS_PER_MS / 200) / (NS_PER_MS / 100); }

function hundredthsOfFps(ns: int64): int64 { return (100000 * NS_PER_MS + ns / 2) / ns; }

struct RingSpan {
	mean: int64;
	least: int64;
	most: int64;
}

function spanOf(r: DurationRing): RingSpan {
	const n: int32 = r.ringCount();
	let total: int64 = 0;
	let least: int64 = r.ringAt(0);
	let most: int64 = least;
	for (let i: int32 = 0; i < n; i++) {
		const ns: int64 = r.ringAt(i);
		total = total + ns;
		if (ns < least) { least = ns; }
		if (ns > most) { most = ns; }
	}
	return { mean: total / (n as int64), least: least, most: most };
}

function plainRow(left: string, right: string): OverlayRow {
	return { left: [{ text: left, ink: OverlayInk.Text }], right: right };
}

const NO_FIGURES: string = "    -- [    --     --]";

// The rate frames reach the screen at, present to present: its mean, then the slowest and fastest.
function fpsRow(p: FrameProfiler): OverlayRow {
	if (p.paces.ringCount() == 0) { return plainRow("FPS: " + NO_FIGURES, ""); }
	const span: RingSpan = spanOf(p.paces);
	if (span.least == 0) { return plainRow("FPS: " + NO_FIGURES, ""); }
	return { right: "", left: [
		{ text: `FPS: ${formatHundredths(hundredthsOfFps(span.mean))} [`, ink: OverlayInk.Text },
		{ text: formatHundredths(hundredthsOfFps(span.most)), ink: OverlayInk.Worst },
		{ text: ` ${formatHundredths(hundredthsOfFps(span.least))}]`, ink: OverlayInk.Text },
	] };
}

function msRow(label: string, ink: OverlayInk, r: DurationRing): OverlayRow {
	let runs: Vec<TextRun> = [{ text: label, ink: ink }];
	if (r.ringCount() == 0) {
		runs.push({ text: NO_FIGURES, ink: OverlayInk.Text });
		return { left: runs, right: "" };
	}
	const span: RingSpan = spanOf(r);
	const mean: string = formatHundredths(hundredthsOfMs(span.mean));
	const least: string = formatHundredths(hundredthsOfMs(span.least));
	runs.push({ text: `${mean} [${least} `, ink: OverlayInk.Text });
	runs.push({ text: formatHundredths(hundredthsOfMs(span.most)), ink: OverlayInk.Worst });
	runs.push({ text: "]", ink: OverlayInk.Text });
	return { left: runs, right: "" };
}

function wholeText(value: float32): string { return `${(value + 0.5) as int32}`; }

// The name in the panel's font: upper case, a character the font lacks as a space, runs of spaces
// as one, at most DEVICE_CHARACTERS long.
export function deviceText(name: string): string {
	const upper: string = name.toUpperCase();
	let out: string = "";
	for (let i: int32 = 0; i < (upper.length as int32); i++) {
		const c: string = upper.byteSlice(i, i + 1);
		const shown: string = FONT_CHARACTERS.indexOf(c) < 0 ? " " : c;
		if (shown == " " && (out.length == 0 || out.endsWith(" "))) { continue; }
		out = out + shown;
	}
	if ((out.length as int32) > DEVICE_CHARACTERS) { out = out.byteSlice(0, DEVICE_CHARACTERS); }
	return out.trim();
}

function samplesOf(r: DurationRing): Vec<int64> {
	let out: Vec<int64> = [];
	for (let i: int32 = 0; i < r.ringCount(); i++) { out.push(r.ringAt(i)); }
	return out;
}

export function overlayModel(
	p: FrameProfiler,
	target: OverlayTarget,
	mode: OverlayMode,
): OverlayModel {
	let rows: Vec<OverlayRow> = [];
	if (mode == OverlayMode.Hidden) { return { mode: mode, rows: rows, paces: [], draws: [] }; }
	const full: boolean = mode == OverlayMode.Full;
	if (full) {
		const scale: string = formatHundredths(((target.dpi as float64) * 100.0 + 0.5) as int64);
		const device: string = deviceText(target.device);
		const backend: string = target.backend.toUpperCase();
		const rate: string = target.displayRate > 0.0 ? ` ${wholeText(target.displayRate)}HZ` : "";
		rows.push(plainRow(device == "" ? backend : device,
			`[${wholeText(target.width * target.dpi)}X${wholeText(target.height * target.dpi)}]`));
		rows.push(plainRow((device == "" ? "" : backend + " ") + scale.trim() + "X" + rate, ""));
	}
	rows.push(fpsRow(p));
	rows.push(msRow("PRE: ", OverlayInk.Pace, p.paces));
	if (!full) { return { mode: mode, rows: rows, paces: [], draws: [] }; }
	rows.push(msRow("CPU: ", OverlayInk.Draw, p.paceDraws));
	return { mode: mode, rows: rows, paces: samplesOf(p.paces), draws: samplesOf(p.paceDraws) };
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
				rects.push({ x: glyphLeft + start, y: top + row, w: column - start, h: 1, ink: ink });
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

function inkColor(ink: OverlayInk): Color {
	return match (ink) {
		OverlayInk.Panel => rgba(0.0, 0.0, 0.0, 0.7),
		OverlayInk.Text => rgba(1.0, 1.0, 1.0, 1.0),
		OverlayInk.Worst => rgba(1.0, 0.35, 0.3, 1.0),
		OverlayInk.Pace => rgba(0.35, 0.65, 1.0, 1.0),
		OverlayInk.Draw => rgba(0.3, 0.9, 0.4, 1.0),
		OverlayInk.Frame => rgba(0.6, 0.6, 0.6, 1.0),
		OverlayInk.Grid => rgba(0.3, 0.3, 0.3, 1.0),
	};
}

export function cellPixels(dpi: float32): int32 {
	const cell: int32 = (CELL_LOGICAL * dpi + 0.5) as int32;
	return cell < 1 ? 1 : cell;
}

let overlayMode: OverlayMode = OverlayMode.Hidden;
let source: FrameProfiler = frameStats;
let fedBackend: string | null = null;
let model: OverlayModel = { mode: OverlayMode.Hidden, rows: [], paces: [], draws: [] };
let modelWidth: float32 = 0.0;
let modelHeight: float32 = 0.0;
let modelDpi: float32 = 0.0;
let modelDirty: boolean = true;
let modelVersion: int32 = 0;
let modelFrames: int32 = 0;

export function profilerOverlayMode(): OverlayMode { return overlayMode; }

export function profilerOverlaySetMode(mode: OverlayMode): void {
	overlayMode = mode;
	modelDirty = true;
}

export function profilerOverlayCycle(): void {
	profilerOverlaySetMode(nextMode(overlayMode));
}

// Draws `p` as `backend`'s in place of the live frames, for a picture that is the same every run.
export function profilerOverlayFeed(p: FrameProfiler, backend: string): void {
	source = p;
	fedBackend = backend;
	modelDirty = true;
}

export function profilerOverlayFeedLive(): void {
	source = frameStats;
	fedBackend = null;
	modelDirty = true;
}

export function profilerOverlayVersion(): int32 { return modelVersion; }

export function profilerOverlayDue(): boolean {
	if (overlayMode == OverlayMode.Hidden) { return false; }
	if (modelDirty) { return true; }
	const frames: int32 = source.frames;
	return frames < modelFrames || frames - modelFrames >= REFRESH_FRAMES;
}

export function profilerOverlayRefresh(w: float32, h: float32, dpi: float32): void {
	if (w != modelWidth || h != modelHeight || dpi != modelDpi) { modelDirty = true; }
	if (!profilerOverlayDue()) { return; }
	const fed: string | null = fedBackend;
	const live: boolean = fed === null && doorValid() != 0;
	const shown: OverlayTarget = {
		width: w, height: h, dpi: dpi, backend: fed ?? (live ? doorBackendName() : ""),
		device: live ? doorDeviceName() : "", displayRate: fed === null ? displayRate() : 0.0,
	};
	model = overlayModel(source, shown, overlayMode);
	modelWidth = w;
	modelHeight = h;
	modelDpi = dpi;
	modelFrames = source.frames;
	modelDirty = false;
	modelVersion = modelVersion + 1;
}

function recordLayout(layout: OverlayLayout, w: float32, h: float32, dpi: float32): void {
	const cell: int32 = cellPixels(dpi);
	const framebufferWidth: int32 = (w * dpi + 0.5) as int32;
	const framebufferHeight: int32 = (h * dpi + 0.5) as int32;
	panelWidth = layout.widthCells * cell;
	panelHeight = layout.heightCells * cell;
	const wantLeft: int32 = placed ? placedLeft : framebufferWidth - panelWidth - PANEL_MARGIN * cell;
	const wantTop: int32 = placed ? placedTop : PANEL_MARGIN * cell;
	const left: int32 = Math.max(0, Math.min(wantLeft, framebufferWidth - panelWidth));
	const top: int32 = Math.max(0, Math.min(wantTop, framebufferHeight - panelHeight));
	panelLeft = left;
	panelTop = top;
	const radius: float32 = ((PANEL_RADIUS * cell) as float32) / dpi;
	const chartRadius: float32 = ((CHART_RADIUS * cell) as float32) / dpi;
	const line: float32 = (cell as float32) / dpi;
	for (const r of layout.rects) {
		let rect: UiInstance = uiInstance(
			InstanceMode.Box,
			identity2d(),
			((left + r.x * cell) as float32) / dpi,
			((top + r.y * cell) as float32) / dpi,
			((r.w * cell) as float32) / dpi,
			((r.h * cell) as float32) / dpi,
			inkColor(r.ink),
		);
		if (r.ink == OverlayInk.Panel) { rect.uvRadii = [radius, radius, radius, radius]; }
		if (r.ink == OverlayInk.Frame) {
			rect.uvRadii = [chartRadius, chartRadius, chartRadius, chartRadius];
			rect.borders = [line, line, line, line];
			rect.border = rect.fill;
			rect.fill = rgba(0.0, 0.0, 0.0, 0.0);
		}
		drawUiInstance(0 as uint32, BlendMode.Alpha, rect);
	}
}

let placed: boolean = false;
let placedLeft: int32 = 0;
let placedTop: int32 = 0;
let panelLeft: int32 = 0;
let panelTop: int32 = 0;
let panelWidth: int32 = 0;
let panelHeight: int32 = 0;
let dragging: boolean = false;
let dragTouch: uint64 = 0;
let grabX: float32 = 0.0;
let grabY: float32 = 0.0;
let listening: boolean = false;

function onPanel(x: float32, y: float32): boolean {
	return overlayMode != OverlayMode.Hidden && panelWidth > 0
		&& x >= (panelLeft as float32) && x < ((panelLeft + panelWidth) as float32)
		&& y >= (panelTop as float32) && y < ((panelTop + panelHeight) as float32);
}

function grab(x: float32, y: float32): void {
	dragging = true;
	grabX = x - (panelLeft as float32);
	grabY = y - (panelTop as float32);
}

function dragTo(x: float32, y: float32): void {
	placed = true;
	placedLeft = (x - grabX) as int32;
	placedTop = (y - grabY) as int32;
	modelVersion = modelVersion + 1;
}

export function profilerOverlayResetPlacement(): void {
	placed = false;
	dragging = false;
	modelVersion = modelVersion + 1;
}

export function profilerOverlayPointer(e: NativeAppEvent): boolean {
	if (e.type == AppEventType.MouseDown && onPanel(e.mouseX, e.mouseY)) {
		grab(e.mouseX, e.mouseY);
		dragTouch = 0;
		return true;
	}
	if (e.type == AppEventType.TouchesBegan && !dragging) {
		for (let i: int32 = 0; i < e.touchCount; i++) {
			const t = e.touches[i];
			if (t.changed && onPanel(t.x, t.y)) {
				grab(t.x, t.y);
				dragTouch = t.identifier;
				return true;
			}
		}
		return false;
	}
	if (!dragging) { return false; }
	if (e.type == AppEventType.MouseMove) {
		dragTo(e.mouseX, e.mouseY);
		return true;
	}
	if (e.type == AppEventType.MouseUp) {
		dragging = false;
		return true;
	}
	if (e.type == AppEventType.TouchesMoved || e.type == AppEventType.TouchesEnded || e.type == AppEventType.TouchesCancelled) {
		for (let i: int32 = 0; i < e.touchCount; i++) {
			const t = e.touches[i];
			if (t.identifier != dragTouch || !t.changed) { continue; }
			if (e.type == AppEventType.TouchesMoved) { dragTo(t.x, t.y); } else { dragging = false; }
			return true;
		}
	}
	return false;
}

export function profilerOverlayRecord(w: float32, h: float32, dpi: float32): void {
	if (overlayMode == OverlayMode.Hidden) { return; }
	profilerOverlayRefresh(w, h, dpi);
	recordLayout(layoutOverlay(model), w, h, dpi);
}

const overlayContext: DrawContext2D = DrawContext2D.create();
let prepared: boolean = false;
let recorded: boolean = false;
let recordedW: float32 = 0.0;
let recordedH: float32 = 0.0;
let recordedDpi: float32 = 0.0;
let recordedGeneration: int32 = 0;
let recordedVersion: int32 = -1;

export function recordingHolds(
	held: boolean,
	heldW: float32, heldH: float32, heldDpi: float32,
	heldGeneration: int32, heldVersion: int32,
	w: float32, h: float32, dpi: float32,
	generation: int32, version: int32,
): boolean {
	return held && heldW == w && heldH == h && heldDpi == dpi &&
		heldGeneration == generation && heldVersion == version;
}

export function profilerPrepare(w: float32, h: float32, dpi: float32): void {
	if (prepared) {
		console.log("void2d profiler overlay: profilerPrepare again before profilerDraw");
		unreachable;
	}
	if (overlayMode == OverlayMode.Hidden) { return; }
	if (!listening) {
		setEventFilter(profilerOverlayPointer);
		listening = true;
	}
	const host: DrawContext2D = currentContext();
	profilerOverlayRefresh(w, h, dpi);
	useContext(overlayContext);
	openBracket(w, h, dpi);
	if (!recordingHolds(
		recorded, recordedW, recordedH, recordedDpi, recordedGeneration, recordedVersion,
		w, h, dpi, contextGeneration(), modelVersion,
	)) {
		startContext();
		recordLayout(layoutOverlay(model), w, h, dpi);
		finishRecording();
		recorded = true;
		recordedW = w;
		recordedH = h;
		recordedDpi = dpi;
		recordedGeneration = contextGeneration();
		recordedVersion = modelVersion;
	}
	overlayContext.prepare();
	useContext(host);
	prepared = true;
}

export function profilerDraw(): void {
	if (!prepared) { return; }
	prepared = false;
	const host: DrawContext2D = currentContext();
	overlayContext.drawScreen();
	useContext(host);
}
