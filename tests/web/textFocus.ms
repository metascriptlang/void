// The window scripts/webViews.mjs types into: text input is on, and Ctrl+C copies inside its key event.

import { beginScreenPassWith, commit, endPass } from "../../src/gpu/door";
import { gfxSetup } from "../../src/host/gpu";
import "../../src/host/gpuWindow";
import { AppEventType } from "../../src/platform/appEvent";

when (js) {
	import { appWindow, browserWindow } from "../../src/host/appWindowBrowser";

	function copy(text: string): void { appWindow.setClipboard(text); }

	function listen(): void {
		appWindow.setHandler((): void => {
			hear(appWindow.event.type, appWindow.event.keyCode);
		});
		browserWindow.setTextInput(true);
	}
} else {
	import { AppEvent, onAppEvent, setClipboard, setTextInput } from "../../src/host/window";

	@include("../../src/host/bridge.h");

	function copy(text: string): void { setClipboard(text); }

	function listen(): void {
		onAppEvent((e: AppEvent): void => { hear(e.type, e.keyCode); });
		setTextInput(true);
	}
}

extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

const KEY_C: int32 = 67;

function hear(event: AppEventType, key: int32): void {
	match (event) {
		AppEventType.Focused => { console.log("typing: focused"); },
		AppEventType.Unfocused => { console.log("typing: unfocused"); },
		AppEventType.KeyUp => { console.log(`typing: key ${key} up`); },
		AppEventType.KeyDown => { if (key == KEY_C) { copy("copied"); } },
		_ => {},
	}
}

function init(): void {
	gfxSetup();
	listen();
	console.log("typing: ready");
}

function frame(): void {
	beginScreenPassWith(0.1, 0.4, 0.9, 1.0);
	endPass();
	commit();
}

voidRun(200, 200, init, frame);
