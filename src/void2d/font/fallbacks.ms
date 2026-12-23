import { faceHeights, platformFacesBuilt } from "../face";
import { FontId } from "../textStyle";
import { osOpens, styledAt } from "./faces";
import { coversAtPath, drawableAt, hasColour, presentationOfPath, summaryAtPath } from "./files";
import { LOAD_FAILED, NOT_LOADED, fontEntry, fontFace } from "./registry";
import { forgetResolutions } from "./resolutions";
import { Presentation, SizeAdjust } from "./types";

export const PRIMARY_SLOT: int32 = -1;

struct Fallback {
	font: FontId;
	path: string;
	collectionIndex: int32;
	bold: boolean;
	italic: boolean;
	face: int32;
	scale: float32;
}

let fallbacks: Vec<Fallback> = [];
let fallbackLoads: int32 = 0;

export function addFallback(
	font: FontId, path: string, collectionIndex: int32, bold: boolean, italic: boolean,
): int32 {
	fallbacks.push({
		font, path, collectionIndex, bold, italic, face: NOT_LOADED, scale: 1.0,
	});
	return (fallbacks.length as int32) - 1;
}

export function addFallbackFont(font: FontId, path: string): void {
	addFallback(font, path, 0, false, false);
	forgetResolutions();
}

export function fallbackFacesLoaded(): int32 {
	return fallbackLoads;
}

export function adjustedScale(primary: int32, fallback: int32, adjust: SizeAdjust): float32 {
	if (adjust == SizeAdjust.None) { return 1.0; }
	const p = faceHeights(primary);
	const f = faceHeights(fallback);
	if (adjust == SizeAdjust.IcWidth && f.icWidth > 0.0) { return p.icWidthEstimate / f.icWidth; }
	if ((adjust == SizeAdjust.IcWidth || adjust == SizeAdjust.ExHeight) && f.exHeight > 0.0) {
		return p.exHeightEstimate / f.exHeight;
	}
	if (adjust != SizeAdjust.LineHeight && f.capHeight > 0.0) {
		return p.capHeightEstimate / f.capHeight;
	}
	if (f.lineHeight <= 0.0 || p.lineHeight <= 0.0) {
		console.log(
			`void2d: face ${fallback} or ${primary} has no line height, so the fallback ` +
			`cannot be size-adjusted; it keeps the primary size`,
		);
		return 1.0;
	}
	return p.lineHeight / f.lineHeight;
}

function loadFallback(index: int32): void {
	const { font, path, collectionIndex, bold, italic } = fallbacks[index];
	const face = styledAt(path, collectionIndex, bold, italic);
	fallbackLoads = fallbackLoads + 1;
	if (!face.ok) {
		console.log(
			`void2d: fallback font ${path} did not load ` +
			`(${face.error.toString()}); it is skipped`,
		);
		fallbacks[index].face = LOAD_FAILED;
		return;
	}
	fallbacks[index].face = face.value;
	const primary: int32 = fontFace(font);
	const emoji: boolean = presentationOfPath(path, collectionIndex) == Presentation.Emoji;
	fallbacks[index].scale =
		emoji ? 1.0 : adjustedScale(primary, face.value, fontEntry(font).sizeAdjust);
}

export function fallbackFace(index: int32): int32 {
	if (fallbacks[index].face == NOT_LOADED) { loadFallback(index); }
	return fallbacks[index].face;
}

export function fallbackScale(index: int32): float32 {
	return fallbacks[index].scale;
}

export function fallbackPath(index: int32): string {
	return fallbacks[index].path;
}

function whyUndrawable(osOutlines: boolean, colour: boolean): string {
	if (osOutlines && platformFacesBuilt()) {
		return "has outlines only the OS draws, and the OS did not open it";
	}
	return colour
		? "holds colour glyphs but no outlines, and the colour emoji module " +
			"(-d:voidColourEmoji) is not built"
		: "has no outlines or colour glyphs Void can draw";
}

export function fallbackUsable(index: int32): boolean {
	if (fallbacks[index].face == LOAD_FAILED) { return false; }
	const path: string = fallbacks[index].path;
	const collectionIndex: int32 = fallbacks[index].collectionIndex;
	const summary = summaryAtPath(path, collectionIndex);
	if (!summary.ok || (drawableAt(path, collectionIndex) && osOpens(path, collectionIndex))) {
		return true;
	}
	const why = whyUndrawable(summary.value.osOutlines, hasColour(summary.value));
	console.log(`void2d: fallback font ${path} ${why}; it is skipped`);
	fallbacks[index].face = LOAD_FAILED;
	return false;
}

function fallbackAnswers(
	font: FontId, index: int32, codepoint: int32, exact: boolean, want: Presentation,
): boolean {
	if (fallbacks[index].font != font || !fallbackUsable(index)) { return false; }
	const path: string = fallbacks[index].path;
	const collectionIndex: int32 = fallbacks[index].collectionIndex;
	if (!coversAtPath(path, collectionIndex, codepoint)) { return false; }
	return !exact || presentationOfPath(path, collectionIndex) == want;
}

export function firstAnsweringFallback(
	font: FontId, codepoint: int32, exact: boolean, want: Presentation,
): int32 {
	for (let i = 0; i < (fallbacks.length as int32); i++) {
		if (fallbackAnswers(font, i, codepoint, exact, want)) { return i; }
	}
	return PRIMARY_SLOT;
}

export function fallbackOf(font: FontId, path: string, collectionIndex: int32): int32 {
	for (let i: int32 = 0; i < (fallbacks.length as int32); i++) {
		if (fallbacks[i].font == font && fallbacks[i].path.equals(path) &&
			fallbacks[i].collectionIndex == collectionIndex) {
			return i;
		}
	}
	return addFallback(font, path, collectionIndex, false, false);
}
