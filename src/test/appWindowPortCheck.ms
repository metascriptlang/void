import { appWindowScriptOps, appWindowScriptRun } from "./appWindowPortScript";
import { AppWindow, AppWindowPlatform } from "../host/appWindow";
import { linesDigest } from "./fnvDigest";
import {
	AppEventType,
	KeyCode,
	MODIFIER_ALT,
	MODIFIER_CTRL,
	MODIFIER_SHIFT,
	MODIFIER_SUPER,
	blankAppEvent,
} from "../platform/appEvent";

// FNV-1a digests of the transcripts of seeds 1 to 8, 400 ops each, recorded from the C
// appWindow.c before the port replaced it: its shell build (the iOS and Android stand-ins and
// voidMobile*) and its window-driver build. Mobile seed 8 prints the default title, re-pinned
// when appWindow.c's default became "Void" (73eddd80); one line differs from the C transcript.
const MOBILE_PINS: string[] = [
	"3598159361",
	"3144506974",
	"570629940",
	"1092669951",
	"2360007723",
	"1656989209",
	"1092655958",
	"2941399967",
];
const DESKTOP_PINS: string[] = [
	"883842619",
	"927674001",
	"1606448609",
	"3613943196",
	"3871716161",
	"2411256681",
	"2908228779",
	"1974093507",
];

function differing(pins: string[], mobile: boolean): int32 {
	let bad: int32 = 0;
	for (let i: int32 = 0; i < pins.length; i++) {
		const got = linesDigest(appWindowScriptRun(appWindowScriptOps(i + 1, 400, mobile), mobile));
		if (got != pins[i]) {
			bad++;
			console.log(`DIFFERS ${mobile ? "mobile" : "desktop"} seed ${i + 1}: ${got} vs ${pins[i]}`);
		}
	}
	return bad;
}

test "the shells' window half reproduces the transcripts recorded from the C" {
	assert differing(MOBILE_PINS, true) == 0;
}

test "a window driver's window half reproduces the transcripts recorded from the C" {
	assert differing(DESKTOP_PINS, false) == 0;
}

function count(lines: string[], part: string): int32 {
	let found: int32 = 0;
	for (const line of lines) {
		if (line.includes(part)) { found++; }
	}
	return found;
}

test "an event read outside the handler and an over-long title are refused by name" {
	const lines = appWindowScriptRun(appWindowScriptOps(1, 400, false), false);
	assert count(lines, "FAIL voidEventType: read outside the event handler voidSetEventHandler registered") > 0;
	assert count(lines, "FAIL voidSetWindowTitle: the title is 256 bytes; at most 255 fit") > 0;
	assert count(lines, "FAIL voidIsFullscreen: the window does not exist yet; call it from the event handler or after init") > 0;
}

test "a quit request is recorded and a touch past the end is refused by name" {
	const lines = appWindowScriptRun(appWindowScriptOps(2, 400, false), false);
	assert count(lines, "quit 1") > 0;
	assert count(lines, "H touch past the end FAIL voidEventTouchX(") > 0;
}

test "an event the handler consumes is marked until the next one, and only the handler consumes" {
	const window = new AppWindow(new AppWindowPlatform());
	let takes = true;
	window.setHandler((): void => { if (takes) { window.consumeEvent(); } });
	assert window.deliver(blankAppEvent(AppEventType.KeyDown)) && window.consumed;
	takes = false;
	assert window.deliver(blankAppEvent(AppEventType.KeyDown)) && !window.consumed;
	let refusal = "";
	try { window.consumeEvent(); } catch (error) { refusal = (error as Error).message; }
	assert refusal.includes("voidConsumeEvent: called outside the event handler"), refusal;
}

class PresentPlatform extends AppWindowPlatform {
	presenting: boolean = false;
	valid(): boolean { return this.presenting; }
}

function presentRefusal(window: AppWindow, mode: int32): string {
	try {
		window.setPresentMode(mode);
		return "";
	} catch (error) {
		return (error as Error).message;
	}
}

test "the present mode is AutoVsync or AutoNoVsync, set before the window presents" {
	const platform = new PresentPlatform();
	const window = new AppWindow(platform);
	assert window.presentMode == 0;
	assert presentRefusal(window, 1) == "";
	assert window.presentMode == 1;
	assert presentRefusal(window, 2) == "voidSetPresentMode: 2 is neither 0 (AutoVsync) nor 1 (AutoNoVsync)";
	platform.presenting = true;
	assert presentRefusal(window, 0) == "voidSetPresentMode: the window already presents; set the mode before voidRun";
	assert window.presentMode == 1;
}

class PressedPlatform extends AppWindowPlatform {
	now: uint32 = 0;
	modifiers(): uint32 { return this.now; }
}

test "a released modifier is gone at its own key-up, unless its other side is still held" {
	const platform = new PressedPlatform();
	const window = new AppWindow(platform);
	const down = (key: KeyCode, reported: uint32): uint32 => {
		platform.now = window.mobileModifiers(AppEventType.KeyDown, key as int32, reported);
		return platform.now;
	};
	const up = (key: KeyCode, reported: uint32): uint32 => {
		platform.now = window.mobileModifiers(AppEventType.KeyUp, key as int32, reported);
		return platform.now;
	};
	assert down(KeyCode.LeftSuper, 0) == MODIFIER_SUPER;
	assert down(KeyCode.F, MODIFIER_SUPER) == MODIFIER_SUPER;
	assert up(KeyCode.F, MODIFIER_SUPER) == MODIFIER_SUPER;
	assert up(KeyCode.LeftSuper, MODIFIER_SUPER) == 0;

	down(KeyCode.RightControl, 0);
	down(KeyCode.K, MODIFIER_CTRL);
	assert up(KeyCode.RightControl, MODIFIER_CTRL) == 0;
	assert up(KeyCode.K, MODIFIER_CTRL) == 0;

	down(KeyCode.LeftSuper, 0);
	assert down(KeyCode.RightSuper, MODIFIER_SUPER) == MODIFIER_SUPER;
	assert up(KeyCode.LeftSuper, MODIFIER_SUPER) == MODIFIER_SUPER;
	assert up(KeyCode.RightSuper, MODIFIER_SUPER) == 0;

	assert down(KeyCode.G, MODIFIER_ALT | MODIFIER_SHIFT) == (MODIFIER_ALT | MODIFIER_SHIFT);
	assert up(KeyCode.LeftShift, MODIFIER_ALT | MODIFIER_SHIFT) == MODIFIER_ALT;
	assert up(KeyCode.G, MODIFIER_ALT) == MODIFIER_ALT;
}
