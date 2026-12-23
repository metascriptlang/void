// Void — the window API probe: every sokol_app window feature beyond input events, driven by
// keys and logged to the console. C copies a UTF-8 line, F toggles fullscreen, L toggles the
// mouse lock (a mouse button locks in a browser), M hides and shows the pointer, X cycles the
// cursor, Q asks to quit and the first ask is cancelled. Drop files or touch to see their events.

import "../host/gpu";
import "../host/gpuWindow";
import { beginScreenPassWith, endPass, commit } from "../gpu/door";
import {
	AppEvent, AppEventType, MouseCursor, onAppEvent, requestQuit, cancelQuit, frameDuration,
	setClipboard, clipboard, setMouseCursor, mouseCursor, showMouse, mouseShown, lockMouse,
	mouseLocked, toggleFullscreen, isFullscreen, droppedFiles,
} from "../host/window";
import { CURSOR_COUNT, KeyCode } from "../platform/appEvent";

@include("../host/bridge.h");
extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

let quitAsked = false;
let frames: int32 = 0;

function onKey(key: KeyCode): void {
	match (key) {
		KeyCode.C => {
			setClipboard("Void clipboard ü 漢");
			console.log("clipboard set");
		},
		KeyCode.F => {
			toggleFullscreen();
			console.log(`fullscreen requested, flag ${isFullscreen()}`);
		},
		KeyCode.L => {
			lockMouse(!mouseLocked());
			console.log(`lock requested, locked ${mouseLocked()}`);
		},
		KeyCode.M => {
			showMouse(!mouseShown());
			console.log(`mouse shown ${mouseShown()}`);
		},
		KeyCode.X => {
			const next = ((mouseCursor() as int32) + 1) % CURSOR_COUNT;
			setMouseCursor(next as MouseCursor);
			console.log(`cursor ${next}`);
		},
		KeyCode.Q => {
			requestQuit();
			console.log("quit requested");
		},
		_ => {},
	}
}

function onQuitRequested(): void {
	if (quitAsked) { return; }
	quitAsked = true;
	cancelQuit();
	console.log("quit cancelled; ask again to quit");
}

function onEvent(e: AppEvent): void {
	match (e.type) {
		AppEventType.KeyDown => onKey(e.keyCode as KeyCode),
		AppEventType.QuitRequested => onQuitRequested(),
		AppEventType.ClipboardPasted => console.log(`pasted: ${clipboard()}`),
		AppEventType.FilesDropped => {
			const files = droppedFiles();
			console.log(`dropped ${files.length} file(s): ${files.join(", ")}`);
		},
		AppEventType.TouchesBegan | AppEventType.TouchesMoved |
		AppEventType.TouchesEnded | AppEventType.TouchesCancelled => {
			console.log(`touches ${e.touches.length}`);
		},
		AppEventType.MouseMove => {
			if (mouseLocked()) { console.log(`locked move ${e.mouseDx} ${e.mouseDy}`); }
		},
		_ => {},
	}
}

function init(): void {
	onAppEvent(onEvent);
}

function frame(): void {
	frames++;
	if (frames % 120 == 0) { console.log(`frame duration ${frameDuration()}`); }
	beginScreenPassWith(0.1, 0.1, 0.15, 1.0);
	endPass();
	commit();
}

function main(): void {
	voidRun(800, 600, init, frame);
}

main();
