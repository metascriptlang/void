// The window scripts/webViews.mjs types into: text input is on until T is pressed, Ctrl+C copies inside
// its key event, the app takes S, and a press of the right button locks the mouse.

import { beginScreenPassWith, commit, endPass } from "../../src/gpu/door";
import { gfxSetup } from "../../src/host/gpu";
import "../../src/host/gpuWindow";
import { AppEventType, MouseButton } from "../../src/platform/appEvent";
// The first frame of the emcc build waits for this file.
import "../../src/void2d/font/defaultFile";

when (js) {
	import { appWindow, browserWindow } from "../../src/host/appWindowBrowser";

	function copy(text: string): void { appWindow.setClipboard(text); }

	function listen(): void {
		appWindow.setHandler((): void => {
			const e = appWindow.event;
			hear(e.type, e.keyCode);
			hearMouse(e.type, e.mouseButton, e.mouseX as int32, e.mouseY as int32);
		});
		browserWindow.setTextInput(true);
	}

	function endTextInput(): void { browserWindow.setTextInput(false); }
	function take(): void { appWindow.consumeEvent(); }
	function lock(): void { browserWindow.lockMouse(true); }
} else {
	import { AppEvent, consumeEvent, lockMouse, onAppEvent, setClipboard, setTextInput } from "../../src/host/window";

	@include("../../src/host/bridge.h");

	function copy(text: string): void { setClipboard(text); }

	function listen(): void {
		onAppEvent((e: AppEvent): void => {
			hear(e.type, e.keyCode);
			hearMouse(e.type, e.mouseButton, e.mouseX as int32, e.mouseY as int32);
		});
		setTextInput(true);
	}

	function endTextInput(): void { setTextInput(false); }
	function take(): void { consumeEvent(); }
	function lock(): void { lockMouse(true); }
}

extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

const KEY_C: int32 = 67;
const KEY_S: int32 = 83;
const KEY_T: int32 = 84;

function hear(event: AppEventType, key: int32): void {
	match (event) {
		AppEventType.Focused => { console.log("typing: focused"); },
		AppEventType.Unfocused => { console.log("typing: unfocused"); },
		AppEventType.KeyUp => { console.log(`typing: key ${key} up`); },
		AppEventType.KeyDown => {
			if (key == KEY_C) { copy("copied"); }
			if (key == KEY_S) { take(); }
			if (key == KEY_T) { endTextInput(); }
		},
		AppEventType.Char => { console.log("typing: char"); },
		AppEventType.ClipboardPasted => { console.log("typing: pasted"); },
		_ => {},
	}
}

function hearMouse(event: AppEventType, button: int32, x: int32, y: int32): void {
	match (event) {
		AppEventType.MouseDown => {
			console.log(`mouse: down ${x} ${y}`);
			if (button == (MouseButton.Right as int32)) { lock(); }
		},
		AppEventType.MouseUp => { console.log(`mouse: up ${x} ${y}`); },
		AppEventType.MouseMove => { console.log(`mouse: move ${x} ${y}`); },
		AppEventType.MouseEnter => { console.log("mouse: enter"); },
		AppEventType.MouseLeave => { console.log("mouse: leave"); },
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
