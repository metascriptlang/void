import "../host/gpuWindow";
import { void2dWhiteView } from "../void2d/batcher";
import { DrawContext2D, currentContext, resolveScopes } from "../void2d/displayList";
import { begin2d, drawUiInstance, finishRecording, frameEnd } from "../void2d/draw";
import { InstanceMode, uiInstance } from "../void2d/instance";
import { Scene2D } from "../void2d/node";
import { FrameSize, OpeningFill, openingFill } from "../void2d/openingFill";
import { refreshScopes } from "../void2d/render";
import { add, paint } from "../void2d/scene";
import { Color, ScaleMode, identity2d, rgba } from "../void2d/types";
import { BlendMode } from "../gpu/state";

@include("../host/bridge.h");
extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

const BLACK: Color = rgba(0.0, 0.0, 0.0, 1.0);
const INK: Color = rgba(18.0 / 255.0, 17.0 / 255.0, 22.0 / 255.0, 1.0);
const LEAF: Color = rgba(0.0, 1.0, 0.0, 1.0);

function foldNow(dpi: float32): OpeningFill {
	const l: DrawContext2D = currentContext();
	resolveScopes();
	const size: FrameSize = { width: 2670, height: 1200, dpi };
	const fill: OpeningFill = openingFill(
		l.commands, l.commandTotal, l.scopeValues, l.scopeTotal, l.uiInstances, size, BLACK,
	);
	frameEnd();
	return fill;
}

function foldOf(build: (s: Scene2D, w: float32, h: float32) => void, dpi: float32 = 1.0): OpeningFill {
	const s = Scene2D.create(BLACK);
	const w: float32 = 2670.0 / dpi;
	const h: float32 = 1200.0 / dpi;
	build(s, w, h);
	s.paint(w, h, dpi);
	s.refreshScopes();
	return foldNow(dpi);
}

function foldOfBox(w: float32): OpeningFill {
	begin2d(2670.0, 1200.0, 1.0);
	drawUiInstance(void2dWhiteView(), BlendMode.Alpha,
		uiInstance(InstanceMode.Box, identity2d(), 0.0, 0.0, w, 1200.0, INK));
	finishRecording();
	return foldNow(1.0);
}

function sameColor(a: Color, b: Color): boolean {
	return a.r == b.r && a.g == b.g && a.b == b.b && a.a == b.a;
}

test "opaque boxes over the whole frame become the clear colour, the last one's" {
	const one = foldOf((s, w, h): void => {
		s.add(s.rect(w, h, INK));
		s.add(s.rect(40.0, 40.0, LEAF));
	});
	assert one.instances == 1 && sameColor(one.color, INK);
	const two = foldOf((s, w, h): void => {
		s.add(s.rect(w, h, LEAF));
		s.add(s.rect(w + 20.0, h + 20.0, INK).at(-10.0, -10.0));
		s.add(s.rect(40.0, 40.0, LEAF));
	});
	assert two.instances == 2 && sameColor(two.color, INK);
}

test "a box as wide as the frame folds at a fractional DPI" {
	for (const dpi of [1.25, 1.5, 2.625, 3.0] as float32[]) {
		assert foldOf((s, w, h): void => { s.add(s.rect(w, h, INK)); }, dpi).instances == 1;
	}
}

test "a box that leaves a pixel, or part of one, in sight does not fold" {
	assert foldOf((s, w, h): void => { s.add(s.rect(w - 1.0, h, INK)); }).instances == 0;
	assert foldOf((s, w, h): void => { s.add(s.rect(w, h, INK).at(0.0, 1.0)); }).instances == 0;
	assert foldOf((s, w, h): void => { s.add(s.rect(w, h, INK).rotate(0.01)); }).instances == 0;
	assert foldOfBox(2670.0).instances == 1;
	assert foldOfBox(2669.75).instances == 0;
}

test "the camera's shift and a letterbox's bars count" {
	assert foldOf((s, w, h): void => {
		s.add(s.rect(w, h, INK));
		s.cam = { ...s.cam, x: 10.0 };
	}).instances == 0;
	assert foldOf((s, w, h): void => {
		s.add(s.rect(100.0, 100.0, INK));
		s.scaleMode = ScaleMode.LetterBox;
		s.designW = 100.0;
		s.designH = 100.0;
	}).instances == 0;
}

function foldInMask(cut: float32, dpi: float32): OpeningFill {
	return foldOf((s, w, h): void => {
		const screen = s.add(s.mask(w - cut, h));
		screen.addChild(s.rect(w, h, INK));
	}, dpi);
}

test "a mask as large as the frame keeps the fold, and one that cuts a pixel of it does not" {
	for (const dpi of [1.0, 1.25, 2.625, 3.0] as float32[]) {
		const fill = foldInMask(0.0, dpi);
		assert fill.instances == 1 && sameColor(fill.color, INK);
		assert foldInMask(1.0 / dpi, dpi).instances == 0;
	}
	assert foldOf((s, w, h): void => {
		s.add(s.mask(w, h)).addChild(s.rect(3.0 * w, h, INK).at(-w, 0.0));
		s.cam = { ...s.cam, x: 10.0 };
	}).instances == 0;
}

test "only a plain opaque box that opens the list folds" {
	const cases: ((s: Scene2D, w: float32, h: float32) => void)[] = [
		(s, w, h): void => { s.add(s.rect(w, h, rgba(0.0, 0.0, 0.0, 0.5))); },
		(s, w, h): void => { s.add(s.rect(w, h, INK).setAlpha(0.5)); },
		(s, w, h): void => { s.add(s.rect(w, h, INK).setBlend(BlendMode.Add)); },
		(s, w, h): void => { s.add(s.rect(w, h, INK).setColorAdd(LEAF)); },
		(s, w, h): void => { s.add(s.rect(8.0, 8.0, LEAF)); s.add(s.rect(w, h, INK)); },
	];
	for (const build of cases) {
		const fill = foldOf(build);
		assert fill.instances == 0 && sameColor(fill.color, BLACK);
	}
}

when (voidDummy) {
	import { DOOR_STAT_DRAWS, doorFrameStat } from "../gpu/doorGpu.ms";
	import { beginScreenPassWith, commit, endPass } from "../gpu/door";
	import { setup2d } from "../void2d/draw";
	import { beginScreen, drawScreen, prepare } from "../void2d/scene";
	import { gfxSetup } from "../host/gpu";

	function drawsOf(s: Scene2D, open: () => void): int64 {
		s.prepare(64.0, 64.0, 1.0);
		open();
		s.drawScreen();
		endPass();
		commit();
		return doorFrameStat(DOOR_STAT_DRAWS);
	}

	test "the fold drops its draw in the pass it opened and in no other" {
		let folded: int64 = -1;
		let plain: int64 = -1;
		let reopened: int64 = -1;
		let covered: int64 = -1;
		voidRun(64, 64, (): void => {
			gfxSetup();
			setup2d();
		}, (): void => {
			const s = Scene2D.create(BLACK);
			s.add(s.rect(64.0, 64.0, INK));
			const under = Scene2D.create(BLACK);
			under.add(under.rect(8.0, 8.0, LEAF));
			folded = drawsOf(s, (): void => { s.beginScreen(); });
			plain = drawsOf(s, (): void => { beginScreenPassWith(0.0, 0.0, 0.0, 1.0); });
			reopened = drawsOf(s, (): void => {
				s.beginScreen();
				endPass();
				beginScreenPassWith(0.0, 0.0, 0.0, 1.0);
			});
			under.prepare(64.0, 64.0, 1.0);
			covered = drawsOf(s, (): void => {
				s.beginScreen();
				under.drawScreen();
			});
		});
		assert folded == 0;
		assert plain == 1;
		assert reopened == 1;
		assert covered == 2;
	}
}
