import { kbBreakBegin, KB_JAPANESE_LINE_BREAK_STYLE_NORMAL, kbBreakAddCodepoint } from "./break";
import { KbFeatureOverride } from "./config";
import { KbFont } from "./font";
import { kbClearActiveGlyphs } from "./glyph";
import { kbGetVariationAxisInfo, kbGetVariationInfo } from "./shapeConfig";
import { KB_BREAK_FLAG_LINE, KB_BREAK_FLAG_MANUAL } from "./shapeTables";
import {
	MAX_SIMULTANEOUS_FEATURES,
	FLAG_MANUAL_SEGMENTATION,
	FLAG_START_OF_MANUAL_RUN,
	FLAG_USE_MANUAL_BREAK_INFO,
	FLAG_FEATURE_OVERRIDES_DIRTY,
	KbContextFont,
	KbShapeContext,
	zeroInput,
	ensureInput,
} from "./context/state";
import { updateBreaks } from "./context/segmentation";
export { KbGlyphIterator, KbRun, KbShapeContext } from "./context/state";
export {
	kbShapeBeginManualRuns,
	kbShapeNextManualRun,
	kbShapeEndManualRuns,
	kbShapeManualBreak,
} from "./context/segmentation";
export { kbShapeEnd, kbShapeRun, kbGlyphIteratorNext } from "./context/runs";

export struct KbVariation {
	tag: uint32;
	value: float32;
}

export class KbShapeCodepoint {
	font: KbFont | null = null;
	featureOverrideCount: int32 = 0;
	codepoint: int32 = 0;
	userId: int32 = 0;
	breakFlags: uint32 = 0;
	script: uint32 = 0;
	direction: uint32 = 0;
	paragraphDirection: uint32 = 0;
}

export function kbShapePushFont(
	ctx: KbShapeContext,
	font: KbFont,
	variations: KbVariation[],
): void {
	let serial = ctx.fonts.length as int32;
	for (const existing of ctx.fonts) {
		if (existing.font === font) {
			serial = existing.serial;
			break;
		}
	}
	const entry = new KbContextFont(font, serial);
	const axisCount = kbGetVariationInfo(font).axisCount;
	for (let axisIndex: int32 = 0; axisIndex < axisCount; axisIndex++) {
		const axis = kbGetVariationAxisInfo(font, axisIndex);
		let value = axis.defaultValue;
		for (const variation of variations) {
			if (variation.tag == axis.tag) {
				value = variation.value;
				break;
			}
		}
		entry.variationVector.push(value);
	}
	ctx.fonts.push(entry);
}

export function kbShapeBegin(
	ctx: KbShapeContext,
	paragraphDirection: uint32,
	language: uint32,
): void {
	ctx.hoisted = [];
	for (const entry of ctx.fonts) {
		entry.normalized = null;
	}
	kbClearActiveGlyphs(ctx.storage);
	ctx.breakStartIndex = 0;
	ctx.currentFeatureOverrides = -1;
	ctx.currentFeatureOverrideCount = 0;
	ctx.flags |= FLAG_FEATURE_OVERRIDES_DIRTY;
	ctx.paragraphDirection = paragraphDirection;
	ctx.language = language;
	ctx.inputCount = 0;
	ctx.lastGraphemeBreak = -1;
	ctx.lastLineBreakIndex = 0;
	ctx.runFont = 0;
	ctx.runScript = 0;
	ctx.runDirection = 0;
	ctx.breakState = kbBreakBegin(
		paragraphDirection,
		KB_JAPANESE_LINE_BREAK_STYLE_NORMAL,
		0,
	);
}

// The hoisted list copies the first UniqueCount pushed overrides, not the deduplicated ones, as the
// C does.
function hoistFeatureOverrides(ctx: KbShapeContext): void {
	const scratchCount = ctx.scratchFeatureOverrides.length as int32;
	let newCount = scratchCount;
	if (scratchCount > 0) {
		const uniqueTags: uint32[] = [];
		for (let i = scratchCount; i > 0; i--) {
			const tag = ctx.scratchFeatureOverrides[i - 1].tag;
			if (uniqueTags.indexOf(tag) < 0) {
				uniqueTags.push(tag);
			}
		}
		const hoisted: KbFeatureOverride[] = [];
		for (let i: int32 = 0; i < (uniqueTags.length as int32); i++) {
			hoisted.push(ctx.scratchFeatureOverrides[i]);
		}
		ctx.currentFeatureOverrides = ctx.hoisted.length as int32;
		ctx.hoisted.push(hoisted);
		newCount = uniqueTags.length as int32;
	}
	ctx.currentFeatureOverrideCount = newCount;
	ctx.flags &= ~FLAG_FEATURE_OVERRIDES_DIRTY;
}

export function kbShapeCodepointWithUserId(
	ctx: KbShapeContext,
	codepoint: int32,
	userId: int32,
): void {
	if ((ctx.flags & FLAG_FEATURE_OVERRIDES_DIRTY) != 0) {
		hoistFeatureOverrides(ctx);
	}

	const flatIndex = ctx.inputCount;
	let entry = zeroInput();
	entry.codepoint = codepoint;
	entry.userId = userId;
	entry.overrides = ctx.currentFeatureOverrides;
	entry.overrideCount = ctx.currentFeatureOverrideCount;
	if (flatIndex != 0 && flatIndex == ctx.lastLineBreakIndex) {
		entry.breakFlags |= KB_BREAK_FLAG_LINE;
	}
	if ((ctx.flags & FLAG_START_OF_MANUAL_RUN) != 0) {
		entry.breakFlags |= KB_BREAK_FLAG_MANUAL;
		if ((ctx.flags & FLAG_USE_MANUAL_BREAK_INFO) != 0) {
			entry.direction = ctx.manualRunDirection;
			entry.script = ctx.manualRunScript;
		}
		ctx.flags &= ~FLAG_START_OF_MANUAL_RUN;
	}
	ensureInput(ctx, flatIndex);
	ctx.input[flatIndex] = entry;
	if (ctx.lastGraphemeBreak < 0) {
		ctx.lastGraphemeBreak = flatIndex;
	}
	ctx.inputCount += 1;

	if ((ctx.flags & FLAG_MANUAL_SEGMENTATION) == 0) {
		ctx.breakState.kbBreakAddCodepoint(codepoint, 1, false);
		updateBreaks(ctx);
	}
}

export function kbShapePushFeature(
	ctx: KbShapeContext,
	tag: uint32,
	value: int32,
): void {
	if (
		(ctx.scratchFeatureOverrides.length as int32) < MAX_SIMULTANEOUS_FEATURES
	) {
		ctx.scratchFeatureOverrides.push({ tag, value });
		ctx.flags |= FLAG_FEATURE_OVERRIDES_DIRTY;
	}
}

export function kbShapePopFeature(ctx: KbShapeContext, tag: uint32): boolean {
	for (let i = (ctx.scratchFeatureOverrides.length as int32) - 1; i >= 0; i--) {
		if (ctx.scratchFeatureOverrides[i].tag == tag) {
			ctx.scratchFeatureOverrides.splice(i, 1);
			ctx.flags |= FLAG_FEATURE_OVERRIDES_DIRTY;
			return true;
		}
	}
	return false;
}

// kbts_ShapeGetShapeCodepoint, ParagraphDirection included: the C fills it from Direction.
export function kbShapeGetShapeCodepoint(
	ctx: KbShapeContext,
	index: int32,
): KbShapeCodepoint | null {
	if (index < 0 || index >= ctx.inputCount) {
		return null;
	}
	const item = ctx.input[index];
	const result = new KbShapeCodepoint();
	result.font =
		item.fontPlusOne != 0 ? ctx.fonts[item.fontPlusOne - 1].font : null;
	result.featureOverrideCount = item.overrideCount;
	result.codepoint = item.codepoint;
	result.userId = item.userId;
	result.breakFlags = item.breakFlags;
	result.script = item.script;
	result.direction = item.direction;
	result.paragraphDirection = item.direction;
	return result;
}
