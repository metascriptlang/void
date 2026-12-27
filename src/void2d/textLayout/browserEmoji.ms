when (emcc || js) {
	import {
		browserEmojiGlyph,
		glyphAdvance,
		glyphIndex,
		hasColourTables,
		isBrowserEmojiFace,
	} from "../face";
	import { Presentation, browserEmojiFace, fontFace } from "../font";
	import { ClusterBreak, graphemeProperty } from "../grapheme";
	import {
		Codepoint, TEXT_PRESENTATION, clusterPresentation, isControl, isJoiner,
	} from "./codepoints";
	import { Cell, UNSHAPED } from "./shaperCells";

	const COMBINING_KEYCAP: int32 = 0x20E3;

	function mayBeEmoji(cps: Readonly<Span<Codepoint>>, first: int32, end: int32): boolean {
		if (cps[first].box || (end - first == 1 && cps[first].value < 0x80)) { return false; }
		if (cps[end - 1].value == COMBINING_KEYCAP) { return true; }
		const base = graphemeProperty(cps[first].value);
		return base.pictographic || base.cluster == ClusterBreak.RegionalIndicator;
	}

	function holdsEmoji(cps: Readonly<Span<Codepoint>>, first: int32, end: int32): boolean {
		for (let k = first; k < end; k++) {
			const value: int32 = cps[k].value;
			if (value == COMBINING_KEYCAP || graphemeProperty(value).emojiPresentation) {
				return true;
			}
		}
		return false;
	}

	function missesGlyph(cps: Readonly<Span<Codepoint>>, first: int32, end: int32): boolean {
		for (let k = first; k < end; k++) {
			const value: int32 = cps[k].value;
			if (isJoiner(value) || isControl(value)) { continue; }
			if (glyphIndex(cps[k].face, value) == 0) { return true; }
		}
		return false;
	}

	// The primary face keeps an emoji it holds, as on every other backend; GPUI's apply_fallback
	// takes that one from it too.
	function loadedFacesDraw(
		cps: Readonly<Span<Codepoint>>, first: int32, end: int32,
	): boolean {
		if (missesGlyph(cps, first, end)) { return false; }
		const face: int32 = cps[first].face;
		if (hasColourTables(face)) { return true; }
		const mode: Presentation = clusterPresentation(cps, first, end);
		if (mode != Presentation.Default) { return mode == Presentation.Text; }
		return face == fontFace(cps[first].font) || !holdsEmoji(cps, first, end);
	}

	function graphemeGlyph(
		face: int32, cps: Readonly<Span<Codepoint>>, first: int32, end: int32,
	): int32 {
		let values: int32[] = [];
		for (let k = first; k < end; k++) {
			if (cps[k].value != TEXT_PRESENTATION) { values.push(cps[k].value); }
		}
		return browserEmojiGlyph(face, values);
	}

	// GPUI's Canvas fallback (gpui_platform_web/src/text_system.rs apply_fallback @a923622): the
	// browser is asked for the whole grapheme, because a flag, a keycap or a family is in colour
	// only as one.
	export function askBrowserForEmoji(cps: Span<Codepoint>, first: int32, end: int32): void {
		if (!mayBeEmoji(cps, first, end) || loadedFacesDraw(cps, first, end)) { return; }
		const face: int32 = browserEmojiFace();
		if (face < 0 || graphemeGlyph(face, cps, first, end) == 0) { return; }
		for (let k = first; k < end; k++) {
			cps[k].face = face;
			cps[k].scale = 1.0;
		}
	}

	export function cellBrowserEmoji(cps: Readonly<Span<Codepoint>>, ref cells: Vec<Cell>): void {
		const count: int32 = cps.length as int32;
		let first: int32 = 0;
		while (first < count) {
			let end: int32 = first + 1;
			while (end < count && !cps[end].clusterStart) { end = end + 1; }
			if (isBrowserEmojiFace(cps[first].face)) {
				while ((cells.length as int32) < count) { cells.push(UNSHAPED); }
				const face: int32 = cps[first].face;
				const glyph: int32 = graphemeGlyph(face, cps, first, end);
				for (let k = first; k < end; k++) {
					cells[k] = { ...UNSHAPED, shaped: true, shapeStart: k == first };
				}
				cells[first].glyph = glyph;
				cells[first].advance = glyphAdvance(face, glyph, cps[first].size);
			}
			first = end;
		}
	}
}
