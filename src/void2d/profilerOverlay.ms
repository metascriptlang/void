import { Color, rgba, identity2d } from "./types";
import { BlendMode } from "../gpu/state";
import { InstanceMode, UiInstance, uiInstance } from "./instance";
import { DrawContext2D, useContext, currentContext } from "./displayList";
import { openBracket, startContext, finishRecording, drawUiInstance } from "./draw";
import { contextGeneration } from "../gpu/door";
import { doorBackendName, doorDeviceName, doorValid } from "../gpu/doorGpu";
import { FrameProfiler, OverlayMode } from "./profiler";
import { frameStats } from "./frameMarks";
import { AppEventType, NativeAppEvent, blankAppEvent } from "../platform/appEvent";
import { setEventFilter } from "../host/appWindow";
import { displayRate } from "../host/gpu";
import {
	OverlayInk, OverlayTarget, OverlayModel, nextMode, overlayModel,
} from "./profilerOverlay/model";
import { OverlayLayout, layoutOverlay } from "./profilerOverlay/layout";
import { stopIn } from "./stop";

export {
	DEVICE_CHARACTERS, OverlayInk, TextRun, OverlayRow, OverlayTarget, OverlayModel, nextMode,
	formatHundredths, deviceText, overlayModel,
} from "./profilerOverlay/model";
export {
	CHAR_ADVANCE, LINE_ADVANCE, PANEL_PADDING, CHART_WIDTH, CHART_PLOT_HEIGHT, CHART_HEIGHT,
	CHART_GRID, CHART_LEAST_NS, CellRect, OverlayLayout, chartTop, layoutOverlay,
} from "./profilerOverlay/layout";
import { NO_VIEW } from "../gpu/handles";

export const PANEL_MARGIN: int32 = 6;
export const PANEL_RADIUS: int32 = 8;
export const CHART_RADIUS: int32 = 3;
export const CELL_LOGICAL: float32 = 1.0;
export const REFRESH_FRAMES: int32 = 15;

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
		drawUiInstance(NO_VIEW, BlendMode.Alpha, rect);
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
// Flutter's kTouchSlop, in logical pixels: a press that moves less is a tap, for what lies under the panel.
const TAP_SLOP: float32 = 18.0;
let press: NativeAppEvent = blankAppEvent(AppEventType.Invalid);
let pressX: float32 = 0.0;
let pressY: float32 = 0.0;
let moved: boolean = false;

function onPanel(x: float32, y: float32): boolean {
	return overlayMode != OverlayMode.Hidden && panelWidth > 0
		&& x >= (panelLeft as float32) && x < ((panelLeft + panelWidth) as float32)
		&& y >= (panelTop as float32) && y < ((panelTop + panelHeight) as float32);
}

function grab(e: NativeAppEvent, x: float32, y: float32): void {
	dragging = true;
	press = e;
	pressX = x;
	pressY = y;
	moved = false;
	grabX = x - (panelLeft as float32);
	grabY = y - (panelTop as float32);
}

function dragTo(x: float32, y: float32): void {
	if (!moved && Math.hypot(x - pressX, y - pressY) <= TAP_SLOP * modelDpi) { return; }
	moved = true;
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

// The release goes on to the app after the press it was kept from, when they are a tap.
function release(tell: (kept: NativeAppEvent) => void): boolean {
	dragging = false;
	if (moved) { return true; }
	tell(press);
	return false;
}

export function profilerOverlayPointer(e: NativeAppEvent, tell: (kept: NativeAppEvent) => void): boolean {
	if (e.type == AppEventType.MouseDown && onPanel(e.mouseX, e.mouseY)) {
		grab(e, e.mouseX, e.mouseY);
		dragTouch = 0;
		return true;
	}
	if (e.type == AppEventType.TouchesBegan && !dragging) {
		for (let i: int32 = 0; i < e.touchCount; i++) {
			const t = e.touches[i];
			if (t.changed && onPanel(t.x, t.y)) {
				grab(e, t.x, t.y);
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
	if (e.type == AppEventType.MouseUp) { return release(tell); }
	if (e.type == AppEventType.TouchesMoved || e.type == AppEventType.TouchesEnded || e.type == AppEventType.TouchesCancelled) {
		for (let i: int32 = 0; i < e.touchCount; i++) {
			const t = e.touches[i];
			if (t.identifier != dragTouch || !t.changed) { continue; }
			if (e.type == AppEventType.TouchesEnded) { return release(tell); }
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
	if (prepared) { stopIn("profiler overlay", "profilerPrepare again before profilerDraw"); }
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
