import { glyphFaceBytes } from "../glyph";
import { KbFontBoundsError } from "../kb/blob";
import {
	KbShapeContext,
	kbGlyphIteratorNext,
	kbShapeBegin,
	kbShapeCodepointWithUserId,
	kbShapeEnd,
	kbShapeGetShapeCodepoint,
	kbShapeManualBreak,
	kbShapePopFeature,
	kbShapePushFeature,
	kbShapeRun,
} from "../kb/context";
import { kbZeroGlyph } from "../kb/glyph";
import { KB_LANGUAGE_DONT_KNOW } from "../kb/languages";
import { ShapeFont, shapeFontFor } from "./fonts";
import { shapeManualRuns } from "./manualRuns";
import { ShapeDirection, ShapedGlyph } from "./types";

when (c && (macos || ios)) {
	import { CoreTextFault, shapeWithCoreText } from "./coreText";
}

const MAX_FEATURES: int32 = 32;
const ENGINE_ERROR: string = "the shaper reported an error";
const BAD_TAG: string = "a feature tag is four printable ASCII characters";

enum FaceRefusal { NotLoaded, Refused }

let currentFont: ShapeFont | null = null;
let passOpen: boolean = false;
let nextIndex: int32 = 0;
let features: uint32[] = [];
let shaped: ShapedGlyph[] = [];
let forcedDirection: uint32 = 0;
let input: int32[] = [];
let inputBreak: boolean[] = [];
let breakNext: boolean = false;
let refusedFaces: Vec<int32> = new Array(0);

function stopShaping(what: string, reason: string): never {
	console.log(`void2d shaper: ${what}: ${reason}`);
	unreachable;
}

function endPass(): void {
	features = [];
	passOpen = false;
	forcedDirection = 0;
}

function closeShape(font: ShapeFont): void {
	for (let i = (features.length as int32) - 1; i >= 0; i--) {
		kbShapePopFeature(font.context, features[i]);
	}
	endPass();
}

function stopOnEngineError(what: string, font: ShapeFont): never {
	font.renewContext();
	endPass();
	shaped = [];
	stopShaping(what, ENGINE_ERROR);
}

function stopOnThrown(e: Error, what: string, font: ShapeFont): never {
	if (!(e instanceof KbFontBoundsError)) { throw e; }
	stopOnEngineError(what, font);
}

function openFont(what: string): ShapeFont {
	const font = currentFont;
	if (!passOpen || font == null) { stopShaping(what, "no shaping pass is open"); }
	return font;
}

function takesInputWhole(font: ShapeFont): boolean {
	return forcedDirection != 0 || font.platform != null;
}

function beginPass(face: int32, direction: ShapeDirection): Result<void, FaceRefusal> {
	if (passOpen) { stopShaping("begin", "a shaping pass is already open"); }
	const bytes = glyphFaceBytes(face);
	if (bytes == null) { return Result.err(FaceRefusal.NotLoaded); }
	let font: ShapeFont | null = null;
	try {
		font = shapeFontFor(bytes);
	} catch (e) {
		if (!(e instanceof KbFontBoundsError)) { throw e; }
		stopShaping("begin", ENGINE_ERROR);
	}
	if (font == null) { return Result.err(FaceRefusal.Refused); }
	const engineDirection = (direction as int32) as uint32;
	currentFont = font;
	if (font.platform == null) {
		kbShapeBegin(font.context, engineDirection, KB_LANGUAGE_DONT_KNOW);
	}
	shaped = [];
	nextIndex = 0;
	input = [];
	inputBreak = [];
	breakNext = false;
	forcedDirection = engineDirection;
	passOpen = true;
	return Result.ok(null);
}

function tagId(tag: string): uint32 | null {
	if (tag.byteLength < 4 || (tag.byteLength > 4 && tag.byteAt(4) != 0)) { return null; }
	let id: uint32 = 0;
	for (let i: int32 = 3; i >= 0; i--) {
		const byte: int32 = tag.byteAt(i);
		if (byte == 0 || byte > 0x7e) { return null; }
		id = (id << 8) | (byte as uint32);
	}
	return id;
}

function endCoreText(platform: Ptr<void>, font: ShapeFont): void {
	when (c && (macos || ios)) {
		const direction: ShapeDirection =
			forcedDirection == 2 ? ShapeDirection.Rtl : ShapeDirection.Ltr;
		const ended = shapeWithCoreText(platform, input, inputBreak, direction, shaped);
		closeShape(font);
		if (!ended.ok) {
			stopShaping("end", match (ended.error) {
				CoreTextFault.Overflow => "CoreText returned more glyphs than the run can hold",
				CoreTextFault.Substituted => "CoreText substituted another font for the face",
				CoreTextFault.Failed => "CoreText did not shape the run",
			});
		}
	} else {
		unreachable;
	}
}

function collectRuns(context: KbShapeContext): boolean {
	let glyph = kbZeroGlyph();
	let run = kbShapeRun(context);
	for (let index: int32 = 0; run !== null; index++) {
		const direction = (run.direction as int32) as ShapeDirection;
		while (kbGlyphIteratorNext(run.glyphs, out glyph)) {
			const source = kbShapeGetShapeCodepoint(context, glyph.userIdOrCodepointIndex);
			if (source === null) { return false; }
			shaped.push({
				glyph: glyph.id as int32,
				advanceX: glyph.advanceX,
				advanceY: glyph.advanceY,
				offsetX: glyph.offsetX,
				offsetY: glyph.offsetY,
				index: source.userId,
				codepoint: glyph.codepoint as int32,
				direction,
				run: index,
			});
		}
		run = kbShapeRun(context);
	}
	return true;
}

export function shaperCompiled(): boolean { return true; }

export function shaperBegin(face: int32, direction: ShapeDirection): void {
	const begun = beginPass(face, direction);
	if (!begun.ok) {
		stopShaping("begin", match (begun.error) {
			FaceRefusal.NotLoaded => "the face is not loaded",
			FaceRefusal.Refused => "the shaper refused the font",
		});
	}
}

export function shaperTryBegin(face: int32, direction: ShapeDirection): boolean {
	const begun = beginPass(face, direction);
	if (begun.ok) { return true; }
	if (begun.error == FaceRefusal.NotLoaded) { return false; }
	for (const seen of refusedFaces) {
		if (seen == face) { return false; }
	}
	refusedFaces.push(face);
	console.log(
		`void2d shaper: face ${face} is refused by the shaper, its text is laid out ` +
		`without ligatures, GPOS or cluster handling`,
	);
	return false;
}

export function shaperFeature(tag: string, value: int32): void {
	const font = openFont("feature");
	if (font.platform != null) { return; }
	const id = tagId(tag);
	if (id == null) { stopShaping(`feature ${tag}`, BAD_TAG); }
	if ((features.length as int32) == MAX_FEATURES) {
		stopShaping(`feature ${tag}`, `more than ${MAX_FEATURES} feature overrides in one pass`);
	}
	kbShapePushFeature(font.context, id, value);
	features.push(id);
}

export function shaperCodepoint(codepoint: int32): void {
	const font = openFont("codepoint");
	if (takesInputWhole(font)) {
		input.push(codepoint);
		inputBreak.push(breakNext);
		breakNext = false;
		return;
	}
	try {
		kbShapeCodepointWithUserId(font.context, codepoint, nextIndex);
	} catch (e) {
		stopOnThrown(e, "codepoint", font);
	}
	nextIndex++;
}

export function shaperBreak(): void {
	const font = openFont("break");
	if (takesInputWhole(font)) {
		breakNext = true;
		return;
	}
	try {
		kbShapeManualBreak(font.context);
	} catch (e) {
		stopOnThrown(e, "break", font);
	}
}

export function shaperEnd(): int32 {
	const font = openFont("end");
	const platform = font.platform;
	if (platform != null) {
		endCoreText(platform, font);
		return shaped.length as int32;
	}
	let collected: boolean = false;
	try {
		if (forcedDirection != 0) {
			shapeManualRuns(font.context, input, inputBreak, forcedDirection);
		}
		kbShapeEnd(font.context);
		collected = collectRuns(font.context);
	} catch (e) {
		stopOnThrown(e, "end", font);
	}
	if (!collected) { stopOnEngineError("end", font); }
	closeShape(font);
	return shaped.length as int32;
}

export function shaperGlyph(index: int32): ShapedGlyph {
	const count = shaped.length as int32;
	if (index < 0 || index >= count) {
		console.log(`void2d shaper: glyph ${index} is outside the ${count} of the last pass`);
		unreachable;
	}
	return shaped[index];
}
