import {
	KbBreak,
	kbBreakBegin,
	KB_JAPANESE_LINE_BREAK_STYLE_NORMAL,
	kbBreakEnd,
	kbBreakNext,
} from "../break";
import { KbFont, kbCodepointToGlyphId } from "../font";
import {
	KB_BREAK_FLAG_DIRECTION,
	KB_BREAK_FLAG_GRAPHEME,
	KB_BREAK_FLAG_LINE_HARD,
	KB_BREAK_FLAG_PARAGRAPH_DIRECTION,
	KB_BREAK_FLAG_SCRIPT,
} from "../shapeTables";
import { kbCombiningClass } from "../unicode";
import {
	KbContextFlag,
	KbInputCodepoint,
	KbShapeContext,
	ensureInput,
} from "./state";

// kbts_FontCoverageTest*. The C's recomposition search runs over a parent count it has just zeroed,
// so no mark ever recomposes with its base: a mark the font lacks fails the test.
function fontCovers(
	font: KbFont,
	input: KbInputCodepoint[],
	start: int32,
	end: int32,
): boolean {
	let currentBaseError = false;
	let error = false;
	for (let i = start; i < end && !error; i++) {
		const codepoint = input[i].codepoint;
		if (kbCombiningClass(((codepoint as int64) & 0xFFFFFFFF) as uint32) == 0) {
			error = currentBaseError;
			currentBaseError = (kbCodepointToGlyphId(font, codepoint) & 0xFFFF) == 0;
		} else if ((kbCodepointToGlyphId(font, codepoint) & 0xFFFF) == 0) {
			error = true;
		}
	}
	return !(currentBaseError || error);
}

function coveringFontPlusOne(ctx: KbShapeContext, position: int32): int32 {
	for (let index = (ctx.fonts.length as int32) - 1; index >= 0; index--) {
		if (fontCovers(ctx.fonts[index].font, ctx.input, ctx.lastGraphemeBreakIndex, position)) {
			return index + 1;
		}
	}
	return 0;
}

function applyBreak(ctx: KbShapeContext, found: KbBreak): void {
	const position = found.position + ctx.breakStartIndex;
	ensureInput(ctx, position);

	if ((found.flags & KB_BREAK_FLAG_LINE_HARD) != 0) {
		ctx.lastLineBreakIndex = position;
	}
	if ((found.flags & KB_BREAK_FLAG_GRAPHEME) != 0) {
		if (ctx.lastGraphemeBreak >= 0) {
			ctx.input[ctx.lastGraphemeBreak].fontPlusOne = coveringFontPlusOne(ctx, position);
		}
		ctx.lastGraphemeBreak = position;
		ctx.lastGraphemeBreakIndex = position;
	}

	ctx.input[position].breakFlags |= found.flags;
	if ((found.flags & KB_BREAK_FLAG_SCRIPT) != 0) {
		ctx.input[position].script = found.script;
	}
	if ((found.flags & KB_BREAK_FLAG_DIRECTION) != 0) {
		ctx.input[position].direction = found.direction;
	}
	if ((found.flags & KB_BREAK_FLAG_PARAGRAPH_DIRECTION) != 0) {
		ctx.input[position].paragraphDirection = found.paragraphDirection;
	}
}

export function updateBreaks(ctx: KbShapeContext): void {
	if (ctx.flags.has(KbContextFlag.ManualSegmentation)) {
		return;
	}
	let found: KbBreak = {
		position: 0,
		flags: 0,
		direction: 0,
		paragraphDirection: 0,
		script: 0,
	};
	while (ctx.breakState.kbBreakNext(out found)) {
		applyBreak(ctx, found);
	}
}

export function kbShapeBeginManualRuns(ctx: KbShapeContext): void {
	if (ctx.inputCount > 0) {
		ctx.breakState.kbBreakEnd();
		updateBreaks(ctx);
	}
	ctx.flags |= KbContextFlag.ManualSegmentation;
}

export function kbShapeNextManualRun(
	ctx: KbShapeContext,
	direction: uint32,
	script: uint32,
): void {
	if (ctx.flags.has(KbContextFlag.ManualSegmentation)) {
		ctx.flags |= KbContextFlag.StartOfManualRun;
		ctx.flags |= KbContextFlag.UseManualBreakInfo;
		ctx.manualRunDirection = direction;
		ctx.manualRunScript = script;
	}
}

export function kbShapeEndManualRuns(ctx: KbShapeContext): void {
	if (ctx.flags.has(KbContextFlag.ManualSegmentation)) {
		ctx.flags = ctx.flags.excl(KbContextFlag.ManualSegmentation);
		if (ctx.inputCount > 0) {
			ctx.breakState = kbBreakBegin(
				ctx.paragraphDirection,
				KB_JAPANESE_LINE_BREAK_STYLE_NORMAL,
				0,
			);
			ctx.breakStartIndex = ctx.inputCount;
		}
	}
}

export function kbShapeManualBreak(ctx: KbShapeContext): void {
	kbShapeBeginManualRuns(ctx);
	ctx.flags |= KbContextFlag.StartOfManualRun;
	kbShapeEndManualRuns(ctx);
}
