import { TextStyle } from "../textStyle";
import { FontId, Presentation } from "../font";
import { OBJECT_REPLACEMENT, NO_RUN, NO_TEXT_BOX, TextRun, splitsShaping } from "./runs";
import { stop } from "../stop";

export const SPACE: int32 = 32;
export const NEWLINE: int32 = 10;
export const TAB: int32 = 9;
const DELETE: int32 = 127;
export const TEXT_PRESENTATION: int32 = 0xFE0E;
const EMOJI_PRESENTATION: int32 = 0xFE0F;
const ZERO_WIDTH_JOINER: int32 = 0x200D;
const ZERO_WIDTH_NON_JOINER: int32 = 0x200C;

export struct Codepoint {
	value: int32;
	shown: int32;
	joining: boolean;
	index: int32;
	byteStart: int32;
	byteEnd: int32;
	font: FontId;
	size: float32;
	run: int32;
	box: boolean;
	face: int32;
	scale: float32;
	clusterStart: boolean;
	shapingBreak: boolean;
}

@inline export function decodeUtf8(text: string, style: TextStyle): Vec<Codepoint> {
	let out: Vec<Codepoint> = new Array(0);
	let index: int32 = 0;
	const bytes: Readonly<Span<char>> = text;
	const total: int32 = bytes.length as int32;
	let i: int32 = 0;
	while (i < total) {
		const lead: int32 = (bytes[i] as uint8) as int32;
		let length: int32 = 1;
		let value: int32 = lead;
		if (lead >= 0xF0) {
			length = 4;
			value = lead & 0x07;
		} else if (lead >= 0xE0) {
			length = 3;
			value = lead & 0x0F;
		} else if (lead >= 0xC0) {
			length = 2;
			value = lead & 0x1F;
		}
		if (i + length > total) { length = total - i; }
		for (let k = 1; k < length; k++) {
			value = (value << 6) | (((bytes[i + k] as uint8) as int32) & 0x3F);
		}
		out.push({
			value: value, shown: value, joining: false, index: index, byteStart: i,
			byteEnd: i + length, font: style.font, size: style.size,
			run: NO_RUN, box: false, face: -1, scale: 1.0, clusterStart: false, shapingBreak: false,
		});
		index = index + unitsOfCodepoint(value);
		i = i + length;
	}
	return out;
}

export function isControl(codepoint: int32): boolean {
	return codepoint < SPACE || codepoint == DELETE;
}

export function isJoiner(codepoint: int32): boolean {
	return codepoint == ZERO_WIDTH_JOINER || codepoint == ZERO_WIDTH_NON_JOINER ||
		codepoint == TEXT_PRESENTATION || codepoint == EMOJI_PRESENTATION;
}

export function clusterPresentation(
	cps: Readonly<Span<Codepoint>>, first: int32, end: int32,
): Presentation {
	let mode: Presentation = Presentation.Default;
	for (let k = first + 1; k < end; k++) {
		if (cps[k].value == TEXT_PRESENTATION) { mode = Presentation.Text; }
		if (cps[k].value == EMOJI_PRESENTATION) { mode = Presentation.Emoji; }
	}
	return mode;
}

export function unitsOfCodepoint(codepoint: int32): int32 {
	return codepoint >= 0x10000 ? 2 : 1;
}

export function unitEnd(this cp: Codepoint): int32 {
	return cp.index + unitsOfCodepoint(cp.value);
}

@inline export function assignRuns(
	cps: Span<Codepoint>, runs: Readonly<Span<TextRun>>, units: int32,
): void {
	let total: int32 = 0;
	for (const run of runs) { total = total + run.len; }
	if (total != units) { stop(`text runs cover ${total} UTF-16 units of a text of ${units}`); }
	let run: int32 = 0;
	let runEnd: int32 = runs.length > 0 ? runs[0].len : 0;
	for (let i = 0; i < (cps.length as int32); i++) {
		while (cps[i].index >= runEnd) {
			run = run + 1;
			runEnd = runEnd + runs[run].len;
		}
		if (runEnd < cps[i].unitEnd()) {
			stop(`text run ${run + 1} starts inside the surrogate pair at ${cps[i].index}`);
		}
		cps[i].run = run;
		cps[i].font = runs[run].font;
		cps[i].shapingBreak = i > 0 && cps[i - 1].run != run &&
			splitsShaping(runs[cps[i - 1].run], runs[run]);
		if (runs[run].size > 0.0) { cps[i].size = runs[run].size; }
		cps[i].box = cps[i].value == OBJECT_REPLACEMENT && runs[run].len == 1;
		if (!cps[i].box && runs[run].box != NO_TEXT_BOX) {
			stop(`text run ${run} holds a box and covers ${runs[run].len} UTF-16 units ` +
				`from ${cps[i].index}, not one U+FFFC`);
		}
	}
}

export function refuseBreaksOutside(breaks: Readonly<Span<int32>>, units: int32): void {
	for (const at of breaks) {
		if (at < 0 || at >= units) {
			stop(`shaping break ${at} falls outside the text's ${units} UTF-16 units`);
		}
	}
}

@inline export function markShapingBreaks(cps: Span<Codepoint>, breaks: Readonly<Span<int32>>): void {
	const count: int32 = cps.length as int32;
	refuseBreaksOutside(breaks, count > 0 ? cps[count - 1].unitEnd() : 0);
	for (const at of breaks) {
		let lo: int32 = 0;
		let hi: int32 = count;
		while (lo < hi) {
			const mid: int32 = (lo + hi) >> 1;
			if (cps[mid].index < at) { lo = mid + 1; } else { hi = mid; }
		}
		if (lo < count && cps[lo].index == at) {
			cps[lo].shapingBreak = true;
		} else if (lo > 0 && cps[lo - 1].unitEnd() > at) {
			stop(`shaping break ${at} falls inside the surrogate pair at ${cps[lo - 1].index}`);
		}
	}
}

@inline export function hasTab(cps: Readonly<Span<Codepoint>>): boolean {
	for (let i = 0; i < (cps.length as int32); i++) {
		if (cps[i].value == TAB) { return true; }
	}
	return false;
}

export function isWhitespace(codepoint: int32): boolean {
	return (codepoint >= 0x09 && codepoint <= 0x0D) || codepoint == SPACE ||
		codepoint == 0x85 || codepoint == 0xA0 || codepoint == 0x1680 ||
		(codepoint >= 0x2000 && codepoint <= 0x200A) || codepoint == 0x2028 ||
		codepoint == 0x2029 || codepoint == 0x202F || codepoint == 0x205F || codepoint == 0x3000;
}
