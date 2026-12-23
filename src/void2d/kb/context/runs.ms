import { kbBreakEnd } from "../break";
import { KbShapeConfig } from "../config";
import { kbShapeDirect } from "../engine";
import {
	KB_GLYPH_SENTINEL,
	KbGlyph,
	KbGlyphStorage,
	kbClearActiveGlyphs,
	kbPushGlyph,
	kbZeroGlyph,
} from "../glyph";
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
import { findOrCreateGlyphConfig, findOrCreateShapeConfig, runFontEntry } from "./runConfigs";
import { updateBreaks } from "./segmentation";
import {
	KbContextFlag,
	KbContextFont,
	KbGlyphIterator,
	KbInputCodepoint,
	KbRun,
	KbRunAttributes,
	KbShapeContext,
	ensureInput,
	noRunAttributes,
	zeroInput,
} from "./state";

function beginParagraph(ctx: KbShapeContext): void {
	ctx.run = noRunAttributes();
	if (ctx.fonts.length > 0) {
		ctx.run.fontPlusOne = ctx.flags.has(KbContextFlag.ManualSegmentation)
			? 1
			: (ctx.fonts.length as int32);
	}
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
	const glyphConfig =
		item.overrideCount > 0
			? findOrCreateGlyphConfig(ctx, config, ctx.hoisted[item.overrides])
			: 0;
	const font = runFontEntry(ctx, fontPlusOne).font;
	kbPushGlyph(ctx.storage, font, item.codepoint, glyphConfig, index);
}

function differsFrom(
	this run: Readonly<KbRunAttributes>,
	item: Readonly<KbInputCodepoint>,
): boolean {
	return (
		(item.fontPlusOne != 0 && item.fontPlusOne != run.fontPlusOne) ||
		(item.script != 0 && item.script != run.script) ||
		(item.direction != 0 && item.direction != run.direction) ||
		(item.paragraphDirection != 0 && item.paragraphDirection != run.paragraphDirection)
	);
}

function adoptFrom(this ref run: KbRunAttributes, item: Readonly<KbInputCodepoint>): void {
	if (item.fontPlusOne != 0) {
		run.fontPlusOne = item.fontPlusOne;
	}
	if (item.script != 0) {
		run.script = item.script;
	}
	if (item.direction != 0) {
		run.direction = item.direction;
	}
	if (item.paragraphDirection != 0) {
		run.paragraphDirection = item.paragraphDirection;
	}
}

function normalizedVector(entry: KbContextFont): int32[] {
	const known = entry.normalized;
	if (known != null) {
		return known;
	}
	const fresh = new Array<int32>(entry.variationVector.length);
	kbNormalizeVariationVector(entry.font, entry.variationVector, fresh);
	entry.normalized = fresh;
	return fresh;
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

function newRun(
	ctx: KbShapeContext,
	attributes: Readonly<KbRunAttributes>,
	flags: uint32,
	config: KbShapeConfig | null,
): KbRun {
	const run = new KbRun(
		runFontEntry(ctx, attributes.fontPlusOne).font,
		new KbGlyphIterator(ctx.storage),
	);
	run.script = attributes.script;
	run.paragraphDirection = attributes.paragraphDirection;
	run.direction = attributes.direction;
	run.flags = flags;
	run.config = config;
	return run;
}

function closingLineBreak(ctx: KbShapeContext): KbRun | null {
	ctx.doneShapingRuns = true;
	ensureInput(ctx, ctx.inputCount);
	const flags = ctx.input[ctx.inputCount].breakFlags;
	return (flags & KB_BREAK_FLAG_LINE_HARD) != 0 ? newRun(ctx, ctx.run, flags, null) : null;
}

// kbts_ShapeRun: the next run of the text given since kbShapeBegin, shaped, or null when every run
// has been returned. Its glyphs stay valid until the next call.
export function kbShapeRun(ctx: KbShapeContext): KbRun | null {
	if (ctx.doneShapingRuns) {
		return null;
	}
	kbClearActiveGlyphs(ctx.storage);

	let initialized = ctx.runStarted;
	if (!ctx.runStarted) {
		ctx.runStarted = ctx.inputCount > 0;
		ctx.runNext = 0;
		ctx.runEnd = ctx.inputCount;
	}
	if (!ctx.runStarted || ctx.runNext >= ctx.runEnd) {
		return closingLineBreak(ctx);
	}

	const firstIndex = ctx.runNext;
	const flags = ctx.input[firstIndex].breakFlags;
	let run = ctx.run;
	let config: KbShapeConfig | null = null;
	while (ctx.runNext < ctx.runEnd) {
		const index = ctx.runNext;
		if (
			(ctx.input[index].breakFlags & KB_BREAK_FLAG_DIRECTION) != 0 &&
			ctx.input[index].direction == 0
		) {
			ctx.input[index].direction = run.paragraphDirection;
		}

		const item = ctx.input[index];
		if (index == firstIndex && (flags & KB_BREAK_FLAG_LINE_HARD) != 0) {
			const paragraphDirection = run.paragraphDirection;
			beginParagraph(ctx);
			run = ctx.run;
			run.paragraphDirection = paragraphDirection;
			initialized = false;
		}

		const newLine =
			index != firstIndex &&
			(item.breakFlags & (KB_BREAK_FLAG_LINE_HARD | KB_BREAK_FLAG_MANUAL)) != 0;
		if (newLine || run.differsFrom(item)) {
			ctx.run.adoptFrom(item);
			if (initialized || newLine) {
				break;
			}
			run = ctx.run;
			config = findOrCreateShapeConfig(ctx, run);
			initialized = true;
		}

		const runConfig = config ?? findOrCreateShapeConfig(ctx, run);
		config = runConfig;
		pushRunGlyph(ctx, run.fontPlusOne, runConfig, index);
		ctx.runNext += 1;
	}

	if (config == null) {
		throw new Error("kb shape context: a run broke before its first glyph");
	}
	if (run.direction == 0) {
		const rightToLeft =
			config.shaper == KB_SHAPER_ARABIC || config.shaper == KB_SHAPER_HEBREW;
		run.direction = rightToLeft ? KB_DIRECTION_RTL : KB_DIRECTION_LTR;
	}
	const entry = runFontEntry(ctx, run.fontPlusOne);
	const normalized = normalizedVector(entry);
	shapeGlyphs(entry.font.blob, config, ctx.storage, run.direction, normalized);
	return newRun(ctx, run, flags, config);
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
