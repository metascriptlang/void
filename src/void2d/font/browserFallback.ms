when (emcc || js) {
	import { browserFace, glyphIndex } from "../face";
	import { FontId } from "../textStyle";
	import { adjustedScale } from "./fallbacks";
	import { LOAD_FAILED, askedStyle, askedWeight, fontEntry, fontFace } from "./registry";
	import { CodepointFace, FontStyle } from "./types";

	export const BROWSER_SLOT: int32 = -2;
	const BROWSER_FAMILY: string = "sans-serif";

	struct BrowserFallback {
		font: FontId;
		face: int32;
		scale: float32;
	}

	let browserFallbacks: Vec<BrowserFallback> = [];

	function browserFallback(font: FontId): int32 {
		for (let i: int32 = 0; i < (browserFallbacks.length as int32); i++) {
			if (browserFallbacks[i].font == font) { return i; }
		}
		const entry = fontEntry(font);
		const italic: string = entry.askedStyle() == FontStyle.Italic ? "italic " : "";
		const face = browserFace(`${italic}${entry.askedWeight()}`, BROWSER_FAMILY);
		if (!face.ok) {
			console.log(
				`void2d: the browser's ${BROWSER_FAMILY} face did not open ` +
				`(${face.error.toString()}); codepoints no loaded face covers stay undrawn`,
			);
			browserFallbacks.push({ font, face: LOAD_FAILED, scale: 1.0 });
		} else {
			browserFallbacks.push({
				font,
				face: face.value,
				scale: adjustedScale(fontFace(font), face.value, entry.sizeAdjust),
			});
		}
		return (browserFallbacks.length as int32) - 1;
	}

	export function browserAnswers(font: FontId, codepoint: int32): boolean {
		const face: int32 = browserFallbacks[browserFallback(font)].face;
		return face >= 0 && glyphIndex(face, codepoint) != 0;
	}

	export function browserFaceOf(font: FontId): CodepointFace {
		const browser: BrowserFallback = browserFallbacks[browserFallback(font)];
		return { face: browser.face, scale: browser.scale };
	}
}
