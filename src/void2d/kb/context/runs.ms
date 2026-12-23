import { kbBreakEnd } from "../break";
import { KbShapeConfig } from "../config";
import {
	KbGlyph,
	KbGlyphStorage,
	KB_GLYPH_SENTINEL,
	kbClearActiveGlyphs,
	kbPushGlyph,
	kbZeroGlyph,
} from "../glyph";
import { kbShapeDirect } from "../engine";
import { kbPlaceShapeScratch } from "../scratch";
import { kbNormalizeVariationVector } from "../shapeConfig";
import {
	KB_BREAK_FLAG_DIRECTION,
	KB_BREAK_FLAG_LINE_HARD,
	KB_BREAK_FLAG_MANUAL,
	KB_DIRECTION_LTR,
	KB_DIRECTION_RTL,
	KB_SHAPER_ARABIC,
	KB_SHAPER_HEBREW,
} from "../shapeTables";
import {
	FLAG_MANUAL_SEGMENTATION,
	KbGlyphIterator,
	KbRun,
	KbShapeContext,
	zeroInput,
	ensureInput,
} from "./state";
import { updateBreaks } from "./segmentation";
import { runFontEntry, findOrCreateShapeConfig, findOrCreateGlyphConfig } from "./runConfigs";

function beginParagraph(ctx: KbShapeContext): void {
	let fontPlusOne: int32 = 0;
	if (ctx.fonts.length > 0) {
		fontPlusOne =
			(ctx.flags & FLAG_MANUAL_SEGMENTATION) == 0
				? (ctx.fonts.length as int32)
				: 1;
	}
	ctx.runFont = fontPlusOne;
	ctx.runScript = 0;
	ctx.runParagraphDirection = 0;
	ctx.runDirection = 0;
}

export function kbShapeEnd(ctx: KbShapeContext): void {
	ensureInput(ctx, ctx.inputCount);
	ctx.input[ctx.inputCount] = zeroInput();
	ctx.breakState.kbBreakEnd();
	updateBreaks(ctx);
	ctx.runStarted = false;
	ctx.doneShapingRuns = false;
	beginParagraph(ctx);
}

function pushRunGlyph(
	ctx: KbShapeContext,
	fontPlusOne: int32,
	config: KbShapeConfig,
	index: int32,
): void {
	const item = ctx.input[index];
	const glyphConfig = findOrCreateGlyphConfig(
		ctx,
		config,
		item.overrides,
		item.overrideCount,
	);
	kbPushGlyph(
		ctx.storage,
		runFontEntry(ctx, fontPlusOne).font,
		item.codepoint,
		glyphConfig,
		index,
	);
}

function shapeGlyphs(
	m: Span<uint8>,
	config: KbShapeConfig,
	storage: KbGlyphStorage,
	direction: uint32,
	normalized: int32[],
): void {
	kbShapeDirect(kbPlaceShapeScratch(config, storage), m, direction, normalized);
}

// kbts_ShapeRun: the next run of the text given since kbShapeBegin, shaped, or null when every run
// has been returned. Its glyphs stay valid until the next call.
export function kbShapeRun(ctx: KbShapeContext): KbRun | null {
	if (ctx.doneShapingRuns) {
		return null;
	}
	let runFont = ctx.runFont;
	let runScript = ctx.runScript;
	let runParagraphDirection = ctx.runParagraphDirection;
	let runDirection = ctx.runDirection;
	const language = ctx.language;
	let config: KbShapeConfig | null = null;
	let flags: uint32 = 0;
	let result = false;

	kbClearActiveGlyphs(ctx.storage);

	let initialized = true;
	if (!ctx.runStarted) {
		ctx.runStarted = ctx.inputCount > 0;
		ctx.runNext = 0;
		ctx.runEnd = ctx.inputCount;
		initialized = false;
	}

	if (ctx.runStarted && ctx.runNext < ctx.runEnd) {
		while (ctx.runNext < ctx.runEnd) {
			const index = ctx.runNext;
			ctx.runNext += 1;

			if (
				(ctx.input[index].breakFlags & KB_BREAK_FLAG_DIRECTION) != 0 &&
				ctx.input[index].direction == 0
			) {
				ctx.input[index].direction = runParagraphDirection;
			}

			const first = !result;
			result = true;

			const item = ctx.input[index];
			const newLine =
				!first &&
				(item.breakFlags & (KB_BREAK_FLAG_LINE_HARD | KB_BREAK_FLAG_MANUAL)) !=
					0;

			if (first) {
				flags = item.breakFlags;
				if ((item.breakFlags & KB_BREAK_FLAG_LINE_HARD) != 0) {
					beginParagraph(ctx);
					runFont = ctx.runFont;
					runScript = 0;
					runDirection = 0;
					initialized = false;
				}
			}

			if (
				(item.fontPlusOne != 0 && item.fontPlusOne != runFont) ||
				(item.script != 0 && item.script != runScript) ||
				(item.direction != 0 && item.direction != runDirection) ||
				(item.paragraphDirection != 0 &&
					item.paragraphDirection != runParagraphDirection) ||
				newLine
			) {
				if (item.fontPlusOne != 0) {
					ctx.runFont = item.fontPlusOne;
				}
				if (item.script != 0) {
					ctx.runScript = item.script;
				}
				if (item.direction != 0) {
					ctx.runDirection = item.direction;
				}
				if (item.paragraphDirection != 0) {
					ctx.runParagraphDirection = item.paragraphDirection;
				}

				if (initialized || newLine) {
					ctx.runNext -= 1;
					break;
				}
				runFont = ctx.runFont;
				runScript = ctx.runScript;
				runDirection = ctx.runDirection;
				runParagraphDirection = ctx.runParagraphDirection;
				const created = findOrCreateShapeConfig(
					ctx,
					runFont,
					runScript,
					language,
				);
				config = created;
				pushRunGlyph(ctx, runFont, created, index);
				initialized = true;
			} else {
				const existing =
					config ?? findOrCreateShapeConfig(ctx, runFont, runScript, language);
				config = existing;
				pushRunGlyph(ctx, runFont, existing, index);
			}
		}

		if (result) {
			const runConfig = config;
			if (runConfig == null) {
				throw new Error("kb shape context: a run broke before its first glyph");
			}
			if (runDirection == 0) {
				runDirection = KB_DIRECTION_LTR;
				if (
					runConfig.shaper == KB_SHAPER_ARABIC ||
					runConfig.shaper == KB_SHAPER_HEBREW
				) {
					runDirection = KB_DIRECTION_RTL;
				}
			}
			const entry = runFontEntry(ctx, runFont);
			let normalized = entry.normalized;
			if (normalized == null) {
				const fresh: int32[] = [];
				for (let i: int32 = 0; i <
				(entry.variationVector.length as int32); i++) {
					fresh.push(0);
				}
				kbNormalizeVariationVector(entry.font, entry.variationVector, fresh);
				entry.normalized = fresh;
				normalized = fresh;
			}
			const m: Span<uint8> = entry.font.blob[0 .. entry.font.blob.length];
			shapeGlyphs(m, runConfig, ctx.storage, runDirection, normalized);
		}
	} else {
		ensureInput(ctx, ctx.inputCount);
		if ((ctx.input[ctx.inputCount].breakFlags & KB_BREAK_FLAG_LINE_HARD) != 0) {
			flags = ctx.input[ctx.inputCount].breakFlags;
			result = true;
		}
		ctx.doneShapingRuns = true;
	}

	if (!result) {
		return null;
	}
	const run = new KbRun(
		runFontEntry(ctx, runFont).font,
		new KbGlyphIterator(ctx.storage),
	);
	run.script = runScript;
	run.paragraphDirection = runParagraphDirection;
	run.direction = runDirection;
	run.flags = flags;
	run.config = config;
	return run;
}

export function kbGlyphIteratorNext(
	it: KbGlyphIterator,
	out glyph: KbGlyph,
): boolean {
	if (it.current == KB_GLYPH_SENTINEL) {
		glyph = kbZeroGlyph();
		return false;
	}
	glyph = it.storage.glyphs[it.current];
	it.current = it.storage.glyphs[it.current].next;
	return true;
}
