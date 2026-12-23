import {
	DurationRing, FrameProfiler, OverlayMode, NS_PER_MS, ringAt, ringCount,
} from "../profiler";
import { displayRate } from "../../host/gpu";
import { FONT_CHARACTERS } from "../profilerFont";

export const DEVICE_CHARACTERS: int32 = 20;

export enum OverlayInk {
	Panel,
	Text,
	Worst,
	Pace,
	Draw,
	Frame,
	Grid,
}

export struct TextRun {
	text: string;
	ink: OverlayInk;
}

export struct OverlayRow {
	left: Vec<TextRun>;
	right: string;
}

// What the panel draws into, the backend that draws it ("" when no device is open), the GPU's
// name ("" when unknown) and the display's refresh rate in Hz (0 when the host reports none).
export struct OverlayTarget {
	width: float32;
	height: float32;
	dpi: float32;
	backend: string;
	device: string;
	displayRate: float32;
}

export struct OverlayModel {
	mode: OverlayMode;
	rows: Vec<OverlayRow>;
	paces: Vec<int64>;
	draws: Vec<int64>;
}

export function nextMode(mode: OverlayMode): OverlayMode {
	return match (mode) {
		OverlayMode.Hidden => OverlayMode.Minimal,
		OverlayMode.Minimal => OverlayMode.Full,
		OverlayMode.Full => OverlayMode.Hidden,
	};
}

// `value` / 100 with two decimals, right-aligned in six characters.
export function formatHundredths(value: int64): string {
	const fraction: int64 = value % 100;
	let out: string = `${value / 100}.${fraction < 10 ? "0" : ""}${fraction}`;
	while ((out.length as int32) < 6) { out = " " + out; }
	return out;
}

function hundredthsOfMs(ns: int64): int64 { return (ns + NS_PER_MS / 200) / (NS_PER_MS / 100); }

function hundredthsOfFps(ns: int64): int64 { return (100000 * NS_PER_MS + ns / 2) / ns; }

struct RingSpan {
	mean: int64;
	least: int64;
	most: int64;
}

function spanOf(r: DurationRing): RingSpan {
	const n: int32 = r.ringCount();
	let total: int64 = 0;
	let least: int64 = r.ringAt(0);
	let most: int64 = least;
	for (let i: int32 = 0; i < n; i++) {
		const ns: int64 = r.ringAt(i);
		total = total + ns;
		if (ns < least) { least = ns; }
		if (ns > most) { most = ns; }
	}
	return { mean: total / (n as int64), least: least, most: most };
}

function plainRow(left: string, right: string): OverlayRow {
	return { left: [{ text: left, ink: OverlayInk.Text }], right: right };
}

const NO_FIGURES: string = "    -- [    --     --]";

// The rate frames reach the screen at, present to present: its mean, then the slowest and fastest.
function fpsRow(p: FrameProfiler): OverlayRow {
	if (p.paces.ringCount() == 0) { return plainRow("FPS: " + NO_FIGURES, ""); }
	const span: RingSpan = spanOf(p.paces);
	if (span.least == 0) { return plainRow("FPS: " + NO_FIGURES, ""); }
	return { right: "", left: [
		{ text: `FPS: ${formatHundredths(hundredthsOfFps(span.mean))} [`, ink: OverlayInk.Text },
		{ text: formatHundredths(hundredthsOfFps(span.most)), ink: OverlayInk.Worst },
		{ text: ` ${formatHundredths(hundredthsOfFps(span.least))}]`, ink: OverlayInk.Text },
	] };
}

function msRow(label: string, ink: OverlayInk, r: DurationRing): OverlayRow {
	let runs: Vec<TextRun> = [{ text: label, ink: ink }];
	if (r.ringCount() == 0) {
		runs.push({ text: NO_FIGURES, ink: OverlayInk.Text });
		return { left: runs, right: "" };
	}
	const span: RingSpan = spanOf(r);
	const mean: string = formatHundredths(hundredthsOfMs(span.mean));
	const least: string = formatHundredths(hundredthsOfMs(span.least));
	runs.push({ text: `${mean} [${least} `, ink: OverlayInk.Text });
	runs.push({ text: formatHundredths(hundredthsOfMs(span.most)), ink: OverlayInk.Worst });
	runs.push({ text: "]", ink: OverlayInk.Text });
	return { left: runs, right: "" };
}

function wholeText(value: float32): string { return `${(value + 0.5) as int32}`; }

// The name in the panel's font: upper case, a character the font lacks as a space, runs of spaces
// as one, at most DEVICE_CHARACTERS long.
export function deviceText(name: string): string {
	const upper: string = name.toUpperCase();
	let out: string = "";
	for (let i: int32 = 0; i < (upper.length as int32); i++) {
		const c: string = upper.byteSlice(i, i + 1);
		const shown: string = FONT_CHARACTERS.indexOf(c) < 0 ? " " : c;
		if (shown == " " && (out.length == 0 || out.endsWith(" "))) { continue; }
		out = out + shown;
	}
	if ((out.length as int32) > DEVICE_CHARACTERS) { out = out.byteSlice(0, DEVICE_CHARACTERS); }
	return out.trim();
}

function samplesOf(r: DurationRing): Vec<int64> {
	let out: Vec<int64> = [];
	for (let i: int32 = 0; i < r.ringCount(); i++) { out.push(r.ringAt(i)); }
	return out;
}

export function overlayModel(
	p: FrameProfiler,
	target: OverlayTarget,
	mode: OverlayMode,
): OverlayModel {
	let rows: Vec<OverlayRow> = [];
	if (mode == OverlayMode.Hidden) { return { mode: mode, rows: rows, paces: [], draws: [] }; }
	const full: boolean = mode == OverlayMode.Full;
	if (full) {
		const scale: string = formatHundredths(((target.dpi as float64) * 100.0 + 0.5) as int64);
		const device: string = deviceText(target.device);
		const backend: string = target.backend.toUpperCase();
		const rate: string = target.displayRate > 0.0 ? ` ${wholeText(target.displayRate)}HZ` : "";
		rows.push(plainRow(device == "" ? backend : device,
			`[${wholeText(target.width * target.dpi)}X${wholeText(target.height * target.dpi)}]`));
		rows.push(plainRow((device == "" ? "" : backend + " ") + scale.trim() + "X" + rate, ""));
	}
	rows.push(fpsRow(p));
	rows.push(msRow("PRE: ", OverlayInk.Pace, p.paces));
	if (!full) { return { mode: mode, rows: rows, paces: [], draws: [] }; }
	rows.push(msRow("CPU: ", OverlayInk.Draw, p.paceDraws));
	return { mode: mode, rows: rows, paces: samplesOf(p.paces), draws: samplesOf(p.paceDraws) };
}
