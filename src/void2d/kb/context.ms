import { kbBreakBegin, KB_JAPANESE_LINE_BREAK_STYLE_NORMAL, kbBreakAddCodepoint } from "./break";
import { KbVariationAxisInfo } from "./config";
import { KbFont } from "./font";
import { kbClearActiveGlyphs } from "./glyph";
import { kbGetVariationAxisInfo, kbGetVariationInfo } from "./shapeConfig";
import { KB_BREAK_FLAG_LINE, KB_BREAK_FLAG_MANUAL } from "./shapeTables";
import {
	MAX_SIMULTANEOUS_FEATURES,
	KbContextFlag,
	KbContextFont,
	KbShapeContext,
	ensureInput,
	noRunAttributes,
	zeroInput,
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

function axisValue(axis: Readonly<KbVariationAxisInfo>, variations: KbVariation[]): float32 {
	for (const variation of variations) {
		if (variation.tag == axis.tag) {
			return variation.value;
		}
	}
	return axis.defaultValue;
}

export function kbShapePushFont(
	ctx: KbShapeContext,
	font: KbFont,
	variations: KbVariation[],
): void {
	const same = ctx.fonts.find((existing) => existing.font === font);
	const entry = new KbContextFont(font, same?.serial ?? (ctx.fonts.length as int32));
	const axisCount = kbGetVariationInfo(font).axisCount;
	for (let axisIndex: int32 = 0; axisIndex < axisCount; axisIndex++) {
		entry.variationVector.push(axisValue(kbGetVariationAxisInfo(font, axisIndex), variations));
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
	ctx.flags |= KbContextFlag.FeatureOverridesDirty;
	ctx.paragraphDirection = paragraphDirection;
	ctx.language = language;
	ctx.inputCount = 0;
	ctx.lastGraphemeBreak = -1;
	ctx.lastLineBreakIndex = 0;
	ctx.run = noRunAttributes();
	ctx.breakState = kbBreakBegin(
		paragraphDirection,
		KB_JAPANESE_LINE_BREAK_STYLE_NORMAL,
		0,
	);
}

// The hoisted list copies the first UniqueCount pushed overrides, not the deduplicated ones, as the
// C does.
function hoistFeatureOverrides(ctx: KbShapeContext): void {
	const pushed = ctx.scratchFeatureOverrides;
	const uniqueTags: uint32[] = [];
	for (const feature of pushed) {
		if (!uniqueTags.includes(feature.tag)) {
			uniqueTags.push(feature.tag);
		}
	}
	if (pushed.length > 0) {
		ctx.currentFeatureOverrides = ctx.hoisted.length as int32;
		ctx.hoisted.push(pushed.slice(0, uniqueTags.length));
	}
	ctx.currentFeatureOverrideCount = uniqueTags.length as int32;
	ctx.flags = ctx.flags.excl(KbContextFlag.FeatureOverridesDirty);
}

export function kbShapeCodepointWithUserId(
	ctx: KbShapeContext,
	codepoint: int32,
	userId: int32,
): void {
	if (ctx.flags.has(KbContextFlag.FeatureOverridesDirty)) {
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
	if (ctx.flags.has(KbContextFlag.StartOfManualRun)) {
		entry.breakFlags |= KB_BREAK_FLAG_MANUAL;
		if (ctx.flags.has(KbContextFlag.UseManualBreakInfo)) {
			entry.direction = ctx.manualRunDirection;
			entry.script = ctx.manualRunScript;
		}
		ctx.flags = ctx.flags.excl(KbContextFlag.StartOfManualRun);
	}
	ensureInput(ctx, flatIndex);
	ctx.input[flatIndex] = entry;
	if (ctx.lastGraphemeBreak < 0) {
		ctx.lastGraphemeBreak = flatIndex;
	}
	ctx.inputCount += 1;

	if (!ctx.flags.has(KbContextFlag.ManualSegmentation)) {
		ctx.breakState.kbBreakAddCodepoint(codepoint, 1, false);
		updateBreaks(ctx);
	}
}

export function kbShapePushFeature(
	ctx: KbShapeContext,
	tag: uint32,
	value: int32,
): void {
	if (ctx.scratchFeatureOverrides.length < MAX_SIMULTANEOUS_FEATURES) {
		ctx.scratchFeatureOverrides.push({ tag, value });
		ctx.flags |= KbContextFlag.FeatureOverridesDirty;
	}
}

export function kbShapePopFeature(ctx: KbShapeContext, tag: uint32): boolean {
	for (let i = (ctx.scratchFeatureOverrides.length as int32) - 1; i >= 0; i--) {
		if (ctx.scratchFeatureOverrides[i].tag == tag) {
			ctx.scratchFeatureOverrides.splice(i, 1);
			ctx.flags |= KbContextFlag.FeatureOverridesDirty;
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
