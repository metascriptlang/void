import { WrapAffinity } from "../textLayout";
import { Color } from "../types";
import { LabelText, NO_CURSOR } from "./records";
import { labelTexts } from "./table";

export function setLabelCursor(
	index: int32, at: int32, color: Color, affinity: WrapAffinity,
): void {
	labelTexts[index].cursorIndex = at;
	labelTexts[index].cursorAffinity = affinity;
	labelTexts[index].cursorColor = color;
	labelTexts[index].blinkClock = 0.0;
	labelTexts[index].selectionStale = true;
}

export function setLabelBlinkTime(index: int32, seconds: float32): void {
	labelTexts[index].cursorBlinkTime = seconds;
	labelTexts[index].blinkClock = 0.0;
}

export function advanceBlink(index: int32, dt: float32): void {
	labelTexts[index].blinkClock = labelTexts[index].blinkClock + dt;
}

// h2d's TextInput blink (h2d/TextInput.hx `cursorBlinkTime`): on for one period, off for the next.
export function cursorShown(entry: LabelText): boolean {
	if (entry.cursorIndex == NO_CURSOR) { return false; }
	if (entry.cursorBlinkTime <= 0.0) { return true; }
	return blinkPeriods(entry.blinkClock, entry.cursorBlinkTime) % 2 == 0;
}

function blinkPeriods(clock: float32, period: float32): int32 {
	return Math.floor(clock / period) as int32;
}

// Seconds of advanceBlink after which cursorShown flips; Infinity for a caret that does not blink.
export function blinkDueSeconds(entry: LabelText): float32 {
	if (entry.cursorIndex == NO_CURSOR || entry.cursorBlinkTime <= 0.0) { return Infinity as float32; }
	const clock: float32 = entry.blinkClock;
	const period: float32 = entry.cursorBlinkTime;
	const now: int32 = blinkPeriods(clock, period);
	let due: float32 = (((now + 1) as float64) * (period as float64) - (clock as float64)) as float32;
	let nudge: float32 = (clock + due) * 0.0000001;
	for (let k: int32 = 0; blinkPeriods(clock + due, period) == now; k++) {
		if (k == 64) {
			console.log(`void2d: a caret at ${clock} s of a ${period} s blink never flips`);
			unreachable;
		}
		due = due + nudge;
		nudge = nudge * 2.0;
	}
	return due;
}
