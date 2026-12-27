import { Scene2D } from "../void2d/node";
import { rgba } from "../void2d/types";
import { paint, isDirty } from "../void2d/scene";
import { begin2d, frameEnd, finishRecording } from "../void2d/draw";
import { uiInstanceCount, uiInstanceField } from "../void2d/displayList";
import { WORD_UI_ORIGIN_SIZE } from "../void2d/instanceLayout";
import {
	NS_PER_MS, OverlayMode, FrameProfiler, frameProfiler, drawBegin, commit, present,
} from "../void2d/profiler";
import { profilerCollect } from "../void2d/frameMarks";
import {
	FONT_CHARACTERS, FONT_ROWS, GLYPH_WIDTH, GLYPH_HEIGHT, glyphIndex, glyphRow,
} from "../void2d/profilerFont";
import {
	CellRect, OverlayInk, OverlayModel, OverlayLayout, OverlayRow, OverlayTarget, TextRun,
	CHART_PLOT_HEIGHT, CHART_WIDTH, PANEL_PADDING, PANEL_MARGIN, REFRESH_FRAMES, chartTop,
	deviceText, nextMode, overlayModel, layoutOverlay, cellPixels, profilerOverlayMode,
	profilerOverlaySetMode, profilerOverlayCycle, profilerOverlayFeed, profilerOverlayDue,
	profilerOverlayRefresh, profilerOverlayVersion, profilerOverlayRecord, recordingHolds,
	profilerOverlayPointer, profilerOverlayResetPlacement,
} from "../void2d/profilerOverlay";
import { AppEventType, NativeAppEvent, blankAppEvent } from "../platform/appEvent";
import { fixtureProfiler, FIXTURE_BACKEND } from "../../tests/harness/profilerFixture";

function count(layout: OverlayLayout, ink: OverlayInk): int32 {
	let n: int32 = 0;
	for (const r of layout.rects) {
		if (r.ink == ink) { n = n + 1; }
	}
	return n;
}

function textModel(text: string): OverlayModel {
	return {
		mode: OverlayMode.Minimal,
		rows: [{ left: [{ text: text, ink: OverlayInk.Text }], right: "" }],
		paces: [],
		draws: [],
	};
}

function rowText(row: OverlayRow): string {
	let out: string = "";
	for (const run of row.left) { out = out + run.text; }
	return row.right == "" ? out : out + " " + row.right;
}

function target(): OverlayTarget {
	return { width: 890.0, height: 400.0, dpi: 3.0, backend: "gles3", device: "", displayRate: 0.0 };
}

function paced(gaps: Vec<int32>): FrameProfiler {
	const p: FrameProfiler = frameProfiler();
	let at: int64 = 1000 * NS_PER_MS;
	for (let i: int32 = -1; i < (gaps.length as int32); i++) {
		if (i >= 0) { at += (gaps[i] as int64) * NS_PER_MS; }
		p.drawBegin(at - 4 * NS_PER_MS);
		p.commit(at - 2 * NS_PER_MS);
		p.present(at - NS_PER_MS, at);
	}
	return p;
}

test "the font has one seven-row glyph per character and every row fits five bits" {
	const glyphs: int32 = FONT_CHARACTERS.length as int32;
	assert (FONT_ROWS.length as int32) == glyphs * GLYPH_HEIGHT;
	for (let i: int32 = 0; i < (FONT_ROWS.length as int32); i++) {
		assert FONT_ROWS[i] >= 0;
		assert FONT_ROWS[i] < (1 << GLYPH_WIDTH);
	}
	for (let i: int32 = 0; i < glyphs; i++) {
		assert glyphIndex(FONT_CHARACTERS.byteSlice(i, i + 1)) == i;
	}
}

test "no two glyphs share a bitmap, space apart" {
	const glyphs: int32 = FONT_CHARACTERS.length as int32;
	for (let a: int32 = 1; a < glyphs; a++) {
		let lit: int32 = 0;
		for (let r: int32 = 0; r < GLYPH_HEIGHT; r++) { lit = lit + glyphRow(a, r); }
		assert lit > 0;
		for (let b: int32 = a + 1; b < glyphs; b++) {
			let same: boolean = true;
			for (let r: int32 = 0; r < GLYPH_HEIGHT; r++) {
				if (glyphRow(a, r) != glyphRow(b, r)) { same = false; }
			}
			assert !same;
		}
	}
}

test "a digit one is seven runs and a zero thirteen, each lit run one rect" {
	assert count(layoutOverlay(textModel("1")), OverlayInk.Text) == 7;
	assert count(layoutOverlay(textModel("0")), OverlayInk.Text) == 13;
}

test "a full stop is two runs of two cells at the glyph's bottom two rows" {
	const layout = layoutOverlay(textModel("."));
	assert count(layout, OverlayInk.Text) == 2;
	const first: CellRect = layout.rects[1];
	const second: CellRect = layout.rects[2];
	assert first.w == 2 && second.w == 2;
	assert first.x == PANEL_PADDING + 1 && second.x == PANEL_PADDING + 1;
	assert first.y == PANEL_PADDING + 5 && second.y == PANEL_PADDING + 6;
}

test "the panel is the first rect and holds every other rect" {
	const layout = layoutOverlay(overlayModel(fixtureProfiler(), target(), OverlayMode.Full));
	const panel: CellRect = layout.rects[0];
	assert panel.ink == OverlayInk.Panel;
	assert panel.x == 0 && panel.y == 0;
	assert panel.w == layout.widthCells && panel.h == layout.heightCells;
	for (const r of layout.rects) {
		assert r.x >= 0 && r.y >= 0 && r.w > 0 && r.h > 0;
		assert r.x + r.w <= panel.w;
		assert r.y + r.h <= panel.h;
	}
}

test "the rows are the target, the scale, then mean and worst-marked bounds of rate, pace and draw" {
	const full = overlayModel(paced([20, 25, 30]), target(), OverlayMode.Full);
	assert full.rows.length == 5;
	assert rowText(full.rows[0]) == "GLES3 [2670X1200]";
	assert rowText(full.rows[1]) == "3.00X";
	assert rowText(full.rows[2]) == "FPS:  40.00 [ 33.33  50.00]";
	assert rowText(full.rows[3]) == "PRE:  25.00 [ 20.00  30.00]";
	assert rowText(full.rows[4]) == "CPU:   2.00 [  2.00   2.00]";
	assert full.rows[2].left[1].text == " 33.33" && full.rows[2].left[1].ink == OverlayInk.Worst;
	assert full.rows[3].left[2].text == " 30.00" && full.rows[3].left[2].ink == OverlayInk.Worst;
	const minimal = overlayModel(paced([20, 25, 30]), target(), OverlayMode.Minimal);
	assert minimal.rows.length == 2 && rowText(minimal.rows[0]) == rowText(full.rows[2]);
	assert minimal.paces.length == 0;
	const hidden = overlayModel(fixtureProfiler(), target(), OverlayMode.Hidden);
	assert hidden.rows.length == 0 && layoutOverlay(hidden).rects.length == 0;
}

test "a named GPU heads the panel, its backend, scale and display rate share the second row" {
	const named = overlayModel(paced([20, 25, 30]),
		{ ...target(), device: "Mali-G615 MC6", displayRate: 119.88 }, OverlayMode.Full);
	assert named.rows.length == 5;
	assert rowText(named.rows[0]) == "MALI-G615 MC6 [2670X1200]";
	assert rowText(named.rows[1]) == "GLES3 3.00X 120HZ";
	const unrated = overlayModel(paced([20]), { ...target(), device: "Apple M1 Pro" }, OverlayMode.Full);
	assert rowText(unrated.rows[1]) == "GLES3 3.00X";
}

test "a GPU name keeps only the font's characters, one space per gap, at most twenty" {
	assert deviceText("ANGLE (Apple, ANGLE Metal Renderer: Apple M1 Pro)") == "ANGLE APPLE ANGLE ME";
	assert deviceText("Intel(R) UHD Graphics 620") == "INTEL R UHD GRAPHICS";
	assert deviceText("NVIDIA GeForce RTX® 4090") == "NVIDIA GEFORCE RTX 4";
	assert deviceText("  ") == "" && deviceText("") == "";
}

test "an empty profiler shows dashes as wide as the figures" {
	const none = overlayModel(frameProfiler(), target(), OverlayMode.Full);
	const some = overlayModel(fixtureProfiler(), target(), OverlayMode.Full);
	for (let i: int32 = 2; i < 5; i++) {
		assert rowText(none.rows[i]).includes("--");
		assert rowText(none.rows[i]).length == rowText(some.rows[i]).length;
	}
	assert layoutOverlay(none).widthCells == layoutOverlay(some).widthCells;
}

test "the chart is one column a frame, the newest at the right, and a hitch is the tall one" {
	const m = overlayModel(paced([10, 10, 60, 10]), target(), OverlayMode.Full);
	assert chartTop(m.paces) == 68 * NS_PER_MS;
	assert chartTop([10 * NS_PER_MS]) == 34 * NS_PER_MS;
	const layout = layoutOverlay(m);
	let columns: Vec<CellRect> = [];
	for (const r of layout.rects) {
		if (r.ink == OverlayInk.Pace && r.w == 1 && r.h != 1) { columns.push(r); }
	}
	const right: int32 = PANEL_PADDING + CHART_WIDTH - 2;
	const hitch: CellRect = columns[columns.length - 2];
	assert columns[columns.length - 1].x == right && hitch.x == right - 1;
	assert hitch.h > CHART_PLOT_HEIGHT / 2;
	assert count(layout, OverlayInk.Frame) == 1;
}

test "the mode cycles hidden, minimal, full and back" {
	assert nextMode(OverlayMode.Hidden) == OverlayMode.Minimal;
	assert nextMode(OverlayMode.Minimal) == OverlayMode.Full;
	assert nextMode(OverlayMode.Full) == OverlayMode.Hidden;
	profilerOverlaySetMode(OverlayMode.Hidden);
	profilerOverlayCycle();
	assert profilerOverlayMode() == OverlayMode.Minimal;
	profilerOverlayCycle();
	profilerOverlayCycle();
	assert profilerOverlayMode() == OverlayMode.Hidden;
}

test "a cell is one logical pixel rounded to whole device pixels and never below one" {
	assert cellPixels(1.0) == 1;
	assert cellPixels(1.5) == 2;
	assert cellPixels(2.0) == 2;
	assert cellPixels(1.25) == 1;
	assert cellPixels(3.0) == 3;
	assert cellPixels(0.25) == 1;
}

test "the readout is rebuilt every fifteen recorded frames and on a mode change, not between" {
	const p: FrameProfiler = fixtureProfiler();
	profilerOverlayFeed(p, FIXTURE_BACKEND);
	profilerOverlaySetMode(OverlayMode.Full);
	profilerOverlayRefresh(384.0, 280.0, 1.0);
	const built: int32 = profilerOverlayVersion();
	assert !profilerOverlayDue();
	profilerOverlayRefresh(384.0, 280.0, 1.0);
	assert profilerOverlayVersion() == built;
	p.frames = p.frames + REFRESH_FRAMES - 1;
	assert !profilerOverlayDue();
	profilerOverlayRefresh(384.0, 280.0, 1.0);
	assert profilerOverlayVersion() == built;
	p.frames = p.frames + 1;
	assert profilerOverlayDue();
	profilerOverlayRefresh(384.0, 280.0, 1.0);
	assert profilerOverlayVersion() == built + 1;
	profilerOverlaySetMode(OverlayMode.Minimal);
	assert profilerOverlayDue();
	profilerOverlayRefresh(384.0, 280.0, 1.0);
	assert profilerOverlayVersion() == built + 2;
}

test "a hidden overlay is never due and rebuilds nothing" {
	profilerOverlayFeed(fixtureProfiler(), FIXTURE_BACKEND);
	profilerOverlaySetMode(OverlayMode.Hidden);
	const before: int32 = profilerOverlayVersion();
	assert !profilerOverlayDue();
	profilerOverlayRefresh(384.0, 280.0, 1.0);
	assert profilerOverlayVersion() == before;
}

test "a profiler whose frame count fell below the last build is rebuilt at once" {
	const p: FrameProfiler = fixtureProfiler();
	profilerOverlayFeed(p, FIXTURE_BACKEND);
	profilerOverlaySetMode(OverlayMode.Full);
	profilerOverlayRefresh(384.0, 280.0, 1.0);
	assert !profilerOverlayDue();
	p.frames = 3;
	assert profilerOverlayDue();
}

function drawFrame(s: Scene2D): void {
	s.paint(200.0, 100.0, 1.0);
	frameEnd();
	s.clearChanges();
	s.retryRefused();
}

test "switching the overlay on, cycling it and refreshing it leave a host scene clean" {
	const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
	s.add(s.rect(10.0, 10.0, rgba(1.0, 1.0, 1.0, 1.0)));
	drawFrame(s);
	profilerCollect();
	assert !s.isDirty();
	const retained: int32 = s.view.context.uiInstanceTotal;
	profilerOverlayFeed(fixtureProfiler(), FIXTURE_BACKEND);
	profilerOverlaySetMode(OverlayMode.Full);
	profilerOverlayRefresh(384.0, 280.0, 1.0);
	profilerOverlayCycle();
	profilerOverlayCycle();
	profilerOverlayRefresh(384.0, 280.0, 1.0);
	assert !s.isDirty();
	assert s.dirty.length == 0;
	assert !s.structureChanged;
	assert s.view.context.uiInstanceTotal == retained;
}

test "recording the overlay puts its panel against the right and top margins in device pixels" {
	profilerOverlayFeed(fixtureProfiler(), FIXTURE_BACKEND);
	profilerOverlaySetMode(OverlayMode.Full);
	begin2d(384.0, 280.0, 1.0);
	profilerOverlayRecord(384.0, 280.0, 1.0);
	finishRecording();
	assert uiInstanceCount() > 100;
	const x: float32 = uiInstanceField(0, WORD_UI_ORIGIN_SIZE);
	const y: float32 = uiInstanceField(0, WORD_UI_ORIGIN_SIZE + 1);
	const w: float32 = uiInstanceField(0, WORD_UI_ORIGIN_SIZE + 2);
	assert x + w == (384 - PANEL_MARGIN) as float32;
	assert y == (PANEL_MARGIN) as float32;
	frameEnd();
}

test "at a fractional DPI every recorded edge is a whole device pixel" {
	profilerOverlayFeed(fixtureProfiler(), FIXTURE_BACKEND);
	profilerOverlaySetMode(OverlayMode.Full);
	begin2d(384.0, 160.0, 1.5);
	profilerOverlayRecord(384.0, 160.0, 1.5);
	finishRecording();
	for (let i: int32 = 0; i < uiInstanceCount(); i++) {
		for (let lane: int32 = 0; lane < 4; lane++) {
			const device: float32 = uiInstanceField(i, WORD_UI_ORIGIN_SIZE + lane) * 1.5;
			const nearest: float32 = ((device + 0.5) as int32) as float32;
			assert device - nearest < 0.001 && nearest - device < 0.001;
		}
	}
	frameEnd();
}

test "a narrower framebuffer than the panel pins the panel to the left edge" {
	profilerOverlayFeed(fixtureProfiler(), FIXTURE_BACKEND);
	profilerOverlaySetMode(OverlayMode.Full);
	begin2d(20.0, 280.0, 1.0);
	profilerOverlayRecord(20.0, 280.0, 1.0);
	finishRecording();
	assert uiInstanceCount() > 100;
	assert uiInstanceField(0, WORD_UI_ORIGIN_SIZE) == 0.0;
	frameEnd();
}

test "a recording is reused only while size, dpi, context generation and readout all match" {
	assert recordingHolds(true, 120.0, 60.0, 1.0, 3, 7, 120.0, 60.0, 1.0, 3, 7);
	assert !recordingHolds(false, 120.0, 60.0, 1.0, 3, 7, 120.0, 60.0, 1.0, 3, 7);
	assert !recordingHolds(true, 120.0, 60.0, 1.0, 3, 7, 121.0, 60.0, 1.0, 3, 7);
	assert !recordingHolds(true, 120.0, 60.0, 1.0, 3, 7, 120.0, 61.0, 1.0, 3, 7);
	assert !recordingHolds(true, 120.0, 60.0, 1.0, 3, 7, 120.0, 60.0, 1.5, 3, 7);
	assert !recordingHolds(true, 120.0, 60.0, 1.0, 3, 7, 120.0, 60.0, 1.0, 4, 7);
	assert !recordingHolds(true, 120.0, 60.0, 1.0, 3, 7, 120.0, 60.0, 1.0, 3, 8);
}

function pointer(type: AppEventType, x: float32, y: float32): NativeAppEvent {
	let e = blankAppEvent(type);
	e.mouseX = x;
	e.mouseY = y;
	return e;
}

function touch(type: AppEventType, x: float32, y: float32): NativeAppEvent {
	let e = blankAppEvent(type);
	e.touchCount = 1;
	e.touches[0] = { identifier: 9, x: x, y: y, changed: true };
	return e;
}

function recordedPanel(): [float32, float32, float32, float32] {
	begin2d(384.0, 280.0, 1.0);
	profilerOverlayRecord(384.0, 280.0, 1.0);
	finishRecording();
	const panel: [float32, float32, float32, float32] = [
		uiInstanceField(0, WORD_UI_ORIGIN_SIZE), uiInstanceField(0, WORD_UI_ORIGIN_SIZE + 1),
		uiInstanceField(0, WORD_UI_ORIGIN_SIZE + 2), uiInstanceField(0, WORD_UI_ORIGIN_SIZE + 3),
	];
	frameEnd();
	return panel;
}

let told: AppEventType[] = [];

function sent(e: NativeAppEvent): boolean {
	return profilerOverlayPointer(e, (kept: NativeAppEvent): void => { told.push(kept.type); });
}

test "a drag that starts on the panel moves it, is kept from the app, and stays inside the window" {
	profilerOverlayFeed(fixtureProfiler(), FIXTURE_BACKEND);
	profilerOverlaySetMode(OverlayMode.Full);
	const [x, y, w, h] = recordedPanel();
	assert !sent(pointer(AppEventType.MouseDown, 2.0, 270.0));
	assert !sent(pointer(AppEventType.MouseMove, 2.0, 270.0));
	assert sent(pointer(AppEventType.MouseDown, x + 2.0, y + 2.0));
	assert sent(pointer(AppEventType.MouseMove, x - 98.0, y + 52.0));
	assert sent(pointer(AppEventType.MouseUp, x - 98.0, y + 52.0));
	assert !sent(pointer(AppEventType.MouseMove, x, y));
	const [movedX, movedY, _mw, _mh] = recordedPanel();
	assert movedX == x - 100.0 && movedY == y + 50.0;
	assert sent(touch(AppEventType.TouchesBegan, movedX + 1.0, movedY + 1.0));
	assert sent(touch(AppEventType.TouchesMoved, 2000.0, 2000.0));
	assert sent(touch(AppEventType.TouchesEnded, 2000.0, 2000.0));
	const [edgeX, edgeY, _ew, _eh] = recordedPanel();
	assert edgeX + w == 384.0 && edgeY + h == 280.0;
	profilerOverlayResetPlacement();
	const [homeX, homeY, _hw, _hh] = recordedPanel();
	assert homeX == x && homeY == y;
}

test "a tap on the panel reaches what lies under it, press before release" {
	profilerOverlayFeed(fixtureProfiler(), FIXTURE_BACKEND);
	profilerOverlaySetMode(OverlayMode.Full);
	const [x, y, _w, _h] = recordedPanel();
	told = [];
	assert sent(touch(AppEventType.TouchesBegan, x + 9.0, y + 9.0));
	assert sent(touch(AppEventType.TouchesMoved, x + 20.0, y + 9.0));
	assert told.length == 0;
	assert !sent(touch(AppEventType.TouchesEnded, x + 20.0, y + 9.0));
	assert told.length == 1 && told[0] == AppEventType.TouchesBegan;
	assert sent(pointer(AppEventType.MouseDown, x + 9.0, y + 9.0));
	assert !sent(pointer(AppEventType.MouseUp, x + 9.0, y + 9.0));
	assert told.length == 2 && told[1] == AppEventType.MouseDown;
	assert sent(touch(AppEventType.TouchesBegan, x + 9.0, y + 9.0));
	assert sent(touch(AppEventType.TouchesCancelled, x + 9.0, y + 9.0));
	assert told.length == 2;
	const [stillX, stillY, _sw, _sh] = recordedPanel();
	assert stillX == x && stillY == y;
}
