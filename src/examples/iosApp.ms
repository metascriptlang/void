// Void — the iOS and Android app driver demo: a full-screen scene that logs every window event.

import { gfxSetup, dpiScale } from "../host/gpu";
import {
	onAppEvent, AppEvent, AppEventType, AppTouch, setTextInput, setImeRect, safeArea,
	keyboardHeight,
} from "../host/window";
import { Scene2D } from "../void2d/node";
import { create, presentAt } from "../void2d/scene";
import { setup2d } from "../void2d/draw";
import { rgba } from "../void2d/types";

when (ios) {
	@compile("./iosAppEntry.m");
}

when (android) {
	@compile("../host/androidAppEntry.c");
}

@include("../host/bridge.h");
extern function voidRun(w: int32, h: int32, init: () => void, frame: () => void): void;

const DOT_SIDE: float32 = 80.0;
const scene = Scene2D.create(rgba(0.08, 0.09, 0.12, 1.0));
const dot = scene.rect(DOT_SIDE, DOT_SIDE, rgba(0.2, 0.7, 1.0, 1.0));
let typing = false;

function touchText(touch: AppTouch): string {
	return ` [${touch.id} ${touch.x} ${touch.y}${touch.changed ? " changed" : ""}]`;
}

function detailOf(e: AppEvent): string {
	return match (e.type) {
		AppEventType.KeyDown | AppEventType.KeyUp =>
			` key ${e.keyCode} modifiers ${e.modifiers} repeat ${e.keyRepeat}`,
		AppEventType.Char => ` char U+${e.charCode.toString(16)}`,
		AppEventType.TextInput | AppEventType.Preedit => ` text '${e.text}' cursor ${e.cursor}`,
		AppEventType.Resized => {
			const area = safeArea();
			` ${e.framebufferWidth}x${e.framebufferHeight} safe ` +
				`${area.top} ${area.left} ${area.bottom} ${area.right} keyboard ${keyboardHeight()}`
		},
		_ => e.touches.map(touchText).join(""),
	};
}

// Centres the dot on the touch, and says where text typed there would go.
function moveTo(touch: AppTouch): void {
	const dpi = dpiScale();
	dot.at(touch.x / dpi - DOT_SIDE / 2.0, touch.y / dpi - DOT_SIDE / 2.0);
	setImeRect(touch.x as int32, touch.y as int32, 2, 40);
}

function handle(e: AppEvent): void {
	console.log(`event ${e.type as int32}${detailOf(e)}`);
	match (e.type) {
		AppEventType.TouchesBegan | AppEventType.TouchesMoved => {
			for (const touch of e.touches) {
				if (touch.changed) { moveTo(touch); }
			}
		},
		AppEventType.TouchesEnded when e.touches.length == 1 => {
			typing = !typing;
			setTextInput(typing);
		},
		_ => {},
	}
}

function init(): void {
	gfxSetup();
	setup2d();
	scene.add(dot);
	onAppEvent(handle);
}

function frame(): void {
	presentAt(scene, dpiScale());
}

voidRun(1024, 768, init, frame);
