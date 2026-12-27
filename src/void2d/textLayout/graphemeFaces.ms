import { glyphIndex } from "../face";
import { CodepointFace, FontId, Presentation, codepointFaceFor, fontFace } from "../font";
import { GraphemeCursor, startGraphemes, breaksBefore } from "../grapheme";
import { Codepoint, clusterPresentation, isControl, isJoiner } from "./codepoints";

when (emcc || js) {
	import { askBrowserForEmoji } from "./browserEmoji";
}

enum GraphemeCoverage {
	NoFaceCoversAll,
}

function faceOf(font: FontId, codepoint: int32, mode: Presentation): CodepointFace {
	if (isControl(codepoint)) { return { face: fontFace(font), scale: 1.0 }; }
	return codepointFaceFor(font, codepoint, mode);
}

function coversGrapheme(
	face: int32, cps: Readonly<Span<Codepoint>>, first: int32, end: int32,
): boolean {
	for (let k = first; k < end; k++) {
		if (!isJoiner(cps[k].value) && glyphIndex(face, cps[k].value) == 0) { return false; }
	}
	return true;
}

function memberPresentation(first: int32, k: int32, base: Presentation): Presentation {
	return k == first ? base : Presentation.Any;
}

function graphemeFace(
	font: FontId,
	cps: Readonly<Span<Codepoint>>,
	first: int32,
	end: int32,
): Result<CodepointFace, GraphemeCoverage> {
	const base: Presentation = clusterPresentation(cps, first, end);
	for (let k = first; k < end; k++) {
		if (isJoiner(cps[k].value)) { continue; }
		const candidate: CodepointFace = faceOf(
			font, cps[k].value, memberPresentation(first, k, base),
		);
		if (coversGrapheme(candidate.face, cps, first, end)) { return Result.ok(candidate); }
	}
	return Result.err(GraphemeCoverage.NoFaceCoversAll);
}

function memberFace(
	cps: Readonly<Span<Codepoint>>, first: int32, k: int32, base: Presentation,
): CodepointFace {
	if (isJoiner(cps[k].value)) {
		if (k > first) { return { face: cps[k - 1].face, scale: cps[k - 1].scale }; }
		return { face: fontFace(cps[k].font), scale: 1.0 };
	}
	return faceOf(cps[k].font, cps[k].value, memberPresentation(first, k, base));
}

function assignGrapheme(cps: Span<Codepoint>, first: int32, end: int32): void {
	const font: FontId = cps[first].font;
	if (cps[first].box) {
		for (let k = first; k < end; k++) { cps[k].face = fontFace(font); }
		return;
	}
	if (end - first > 1) {
		const whole = graphemeFace(font, cps, first, end);
		if (whole.ok) {
			for (let k = first; k < end; k++) {
				cps[k].face = whole.value.face;
				cps[k].scale = whole.value.scale;
			}
			return;
		}
	}
	const base: Presentation = clusterPresentation(cps, first, end);
	for (let k = first; k < end; k++) {
		const source: CodepointFace = memberFace(cps, first, k, base);
		cps[k].face = source.face;
		cps[k].scale = source.scale;
	}
}

function settleGrapheme(cps: Span<Codepoint>, first: int32, end: int32): void {
	assignGrapheme(cps, first, end);
	when (emcc || js) { askBrowserForEmoji(cps, first, end); }
}

@inline export function assignFaces(cps: Span<Codepoint>): void {
	let cursor: GraphemeCursor = startGraphemes();
	let first: int32 = 0;
	const count: int32 = cps.length as int32;
	for (let i = 0; i < count; i++) {
		const boundary: boolean = breaksBefore(cursor, cps[i].value);
		cps[i].clusterStart = boundary;
		if (boundary && i > first) {
			settleGrapheme(cps, first, i);
			first = i;
		}
	}
	if (count > first) { settleGrapheme(cps, first, count); }
}
