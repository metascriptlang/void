import "../host/gpuWindow";
import { listTarget, MAX_BUFFER_BYTES } from "../void2d/coverage";
import {
	void2dGlyphPageBlitMask, void2dGlyphPageCreate, void2dGlyphPageRelease, void2dGlyphPageTexel,
} from "../void2d/glyph";
import { PAGE_COVERAGE, state } from "../void2d/glyph/state";

@include("../host/bridge.h");
extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

test "a list's buffer takes an eighth more than it holds, in steps of 16 KiB, up to the cap" {
	assert listTarget(1) == 16384;
	assert listTarget(16384) == 32768;
	assert listTarget(1537724) == 1736704;
	assert listTarget(MAX_BUFFER_BYTES - 4) == MAX_BUFFER_BYTES;
	assert listTarget(MAX_BUFFER_BYTES + 4) == 0;
}

test "a page keeps the rows its tiles were asked for, and reads as empty under them" {
	const page: int32 = void2dGlyphPageCreate(1024, PAGE_COVERAGE);
	assert state.pages[page].texels.length == 256 * 1024;
	assert void2dGlyphPageTexel(page, 1023, 1023) == 0;
	assert void2dGlyphPageBlitMask(page, 3, 255, 2, 1, [7 as uint8, 9 as uint8], 2) == 0;
	assert state.pages[page].texels.length == 512 * 1024;
	assert void2dGlyphPageBlitMask(page, 1022, 1023, 2, 1, [5 as uint8, 6 as uint8], 2) == 0;
	assert state.pages[page].texels.length == 1024 * 1024;
	assert void2dGlyphPageTexel(page, 3, 255) == 7 && void2dGlyphPageTexel(page, 4, 255) == 9;
	assert void2dGlyphPageTexel(page, 1022, 1023) == 5 && void2dGlyphPageTexel(page, 1023, 1023) == 6;
	assert void2dGlyphPageRelease(page) == 0;
}

when (voidDummy) {
	import { Scene2D, at, label, setText } from "../void2d/node";
	import { add, beginScreen, close, drawScreen, prepare } from "../void2d/scene";
	import { frameEnd, glyphUploadBytes, setup2d, vertexBufferBytes } from "../void2d/draw";
	import { rgba } from "../void2d/types";
	import { endPass, commit } from "../gpu/door";
	import { gfxSetup } from "../host/gpu";

	const PAGE_ROW: int32 = 1024;

	function show(s: Scene2D): int32 {
		s.prepare(200.0, 100.0, 1.0);
		s.beginScreen();
		s.drawScreen();
		endPass();
		const sent: int32 = glyphUploadBytes();
		commit();
		frameEnd();
		return sent;
	}

	test "a scene alone makes no frame buffer, and a page's image takes the rows its glyphs stand on" {
		let sent: int32[] = [];
		let frameBuffer: int32 = -1;
		voidRun(200, 100, (): void => {
			gfxSetup();
			setup2d();
		}, (): void => {
			if (sent.length > 0) { return; }
			const s = Scene2D.create(rgba(0.0, 0.0, 0.0, 1.0));
			const text = s.label("ab", 13.0, rgba(1.0, 1.0, 1.0, 1.0)).at(10.0, 10.0);
			s.add(text);
			sent.push(show(s));
			text.setText("abc");
			sent.push(show(s));
			sent.push(show(s));
			frameBuffer = vertexBufferBytes();
			s.close();
		});
		assert frameBuffer == 0;
		assert sent[0] > 0 && sent[0] % PAGE_ROW == 0 && sent[0] <= 32 * PAGE_ROW;
		assert sent[1] > 0 && sent[1] < sent[0];
		assert sent[2] == 0;
	}
}
