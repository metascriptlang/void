import { glyphIndex } from "../face";
import { graphemeProperty } from "../grapheme";
import { FontId } from "../textStyle";
import { discoveredSlot } from "./discovery";
import {
	PRIMARY_SLOT,
	fallbackFace,
	fallbackPath,
	fallbackScale,
	firstAnsweringFallback,
} from "./fallbacks";
import { presentationOfPath } from "./files";
import { fontEntry, fontFace } from "./registry";
import { forgetResolved, rememberSlot, resolutionKey, resolvedSlot } from "./resolutions";
import { CodepointFace, Presentation } from "./types";

when (voidSprites) {
	import { SPRITE_FIRST_CODEPOINT, spriteIndex } from "../spriteGlyph";
	import { fontSpriteFace } from "./spriteFaces";
}

when (emcc || js) {
	import { BROWSER_SLOT, browserAnswers, browserFaceOf } from "./browserFallback";
}

let coverageProbes: int32 = 0;

export function fallbackProbes(): int32 {
	return coverageProbes;
}

function wantedPresentation(mode: Presentation, codepoint: int32): Presentation {
	if (mode != Presentation.Default) { return mode; }
	return graphemeProperty(codepoint).emojiPresentation ? Presentation.Emoji : Presentation.Text;
}

function primaryAnswers(
	font: FontId, codepoint: int32, mode: Presentation, want: Presentation,
): boolean {
	if (glyphIndex(fontFace(font), codepoint) == 0) { return false; }
	if (mode == Presentation.Default) { return true; }
	return presentationOfPath(fontEntry(font).path) == want;
}

function chooseSlot(font: FontId, codepoint: int32, mode: Presentation): int32 {
	const want: Presentation = wantedPresentation(mode, codepoint);
	if (mode != Presentation.Any) {
		if (primaryAnswers(font, codepoint, mode, want)) { return PRIMARY_SLOT; }
		const exact: int32 = firstAnsweringFallback(font, codepoint, true, want);
		if (exact != PRIMARY_SLOT) { return exact; }
		const discovered: int32 = discoveredSlot(font, codepoint, want);
		if (discovered != PRIMARY_SLOT) { return discovered; }
		when (emcc || js) {
			if (want == Presentation.Text && browserAnswers(font, codepoint)) {
				return BROWSER_SLOT;
			}
		}
	}
	if (glyphIndex(fontFace(font), codepoint) != 0) { return PRIMARY_SLOT; }
	const loose: int32 = firstAnsweringFallback(font, codepoint, false, want);
	when (emcc || js) {
		if (loose == PRIMARY_SLOT && browserAnswers(font, codepoint)) { return BROWSER_SLOT; }
	}
	return loose;
}

export function faceSlotFor(font: FontId, codepoint: int32, mode: Presentation): int32 {
	const key: uint64 = resolutionKey(font, codepoint, mode);
	const hit = resolvedSlot(key);
	if (hit !== null) { return hit; }
	coverageProbes = coverageProbes + 1;
	const slot: int32 = chooseSlot(font, codepoint, mode);
	rememberSlot(key, slot);
	return slot;
}

export function codepointFaceFor(
	font: FontId, codepoint: int32, mode: Presentation,
): CodepointFace {
	when (voidSprites) {
		if (codepoint >= SPRITE_FIRST_CODEPOINT && spriteIndex(codepoint) != 0) {
			const sprite: int32 = fontSpriteFace(font);
			if (sprite >= 0) { return { face: sprite, scale: 1.0 }; }
		}
	}
	while (true) {
		const slot: int32 = faceSlotFor(font, codepoint, mode);
		if (slot == PRIMARY_SLOT) { return { face: fontFace(font), scale: 1.0 }; }
		when (emcc || js) {
			if (slot == BROWSER_SLOT) { return browserFaceOf(font); }
		}
		const face: int32 = fallbackFace(slot);
		if (face < 0) {
			forgetResolved(font);
			continue;
		}
		if (glyphIndex(face, codepoint) == 0) {
			console.log(
				`void2d: the summary of ${fallbackPath(slot)} covers ` +
				`U+${codepoint.toString(16)} but its loaded face ${face} has no glyph, ` +
				`though both choose the cmap subtable as stb_truetype does`,
			);
			unreachable;
		}
		return { face, scale: fallbackScale(slot) };
	}
}

export function codepointFace(font: FontId, codepoint: int32): CodepointFace {
	return codepointFaceFor(font, codepoint, Presentation.Default);
}

export function faceForCodepoint(font: FontId, codepoint: int32): int32 {
	return codepointFace(font, codepoint).face;
}
