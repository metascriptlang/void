import { DEFAULT_FONT } from "../font";
import { release } from "../glyphAtlas";
import { TextDirection } from "../textDirection";
import {
	Align,
	PLAIN_LINES,
	TextErrorKind,
	TextLayout,
	TextStyle,
	WrapAffinity,
	emptyLineShapes,
} from "../textLayout";
import { Color } from "../types";
import { glyphAtlas } from "./atlas";
import {
	CURSOR_BLINK_TIME,
	LabelText,
	NO_CURSOR,
	NO_LINE_EMIT_KEY,
	NO_PLACEMENT_KEY,
	TextRegime,
} from "./records";

export let labelTexts: Vec<LabelText> = [];
let freeLabelTexts: Vec<int32> = [];

const CLEAR: Color = { r: 0.0, g: 0.0, b: 0.0, a: 0.0 };

function emptyLayout(): TextLayout {
	return {
		glyphs: new Array(0),
		bidi: {
			levels: new Array(0),
			resets: new Array(0),
			logicalX: new Array(0),
			lineLevels: new Array(0),
		},
		lines: new Array(0),
		ascent: 0.0,
		descent: 0.0,
		lineHeight: 0.0,
		width: 0.0,
		height: 0.0,
		decoration: {
			underlineTop: 0.0,
			underlineThickness: 0.0,
			strikethroughTop: 0.0,
			strikethroughThickness: 0.0,
		},
	};
}

export function allocateLabelText(): int32 {
	const style: TextStyle = {
		font: DEFAULT_FONT,
		size: 0.0,
		letterSpacing: 0.0,
		lineSpacing: 0.0,
		maxWidth: 0.0,
		align: Align.Left,
	};
	const entry: LabelText = {
		text: "",
		stale: true,
		layout: emptyLayout(),
		style: style,
		placed: new Array(0),
		placedValid: false,
		placementRetryable: false,
		coverageInSdf: false,
		colourGlyphs: 0,
		regime: TextRegime.Bitmap,
		key: NO_PLACEMENT_KEY,
		refused: 0,
		runs: new Array(0),
		decorations: new Array(0),
		lineShapes: emptyLineShapes(style),
		shapedText: "",
		shapedWithShaping: false,
		reshape: true,
		direction: TextDirection.Auto,
		textRefused: false,
		textRefusal: { kind: TextErrorKind.ArabicNeedsShaper, index: 0 },
		options: PLAIN_LINES,
		shapingBreaks: new Array(0),
		cellWidths: new Array(0),
		constraintWidths: new Array(0),
		highlights: new Array(0),
		selection: { start: 0, length: 0, color: CLEAR },
		cursorIndex: NO_CURSOR,
		cursorAffinity: WrapAffinity.Upstream,
		cursorColor: CLEAR,
		cursorBlinkTime: CURSOR_BLINK_TIME,
		blinkClock: 0.0,
		rowsXMax: 0.0,
		selectionStale: true,
		highlightSpans: new Array(0),
		cursorX: 0.0,
		outlineWidth: 0.0,
		outlineColor: CLEAR,
		placedOutline: new Array(0),
		placedLines: new Array(0),
		emitKey: NO_LINE_EMIT_KEY,
		linesEmitted: false,
		emitRunColours: new Array(0),
	};
	if ((freeLabelTexts.length as int32) > 0) {
		const index: int32 = freeLabelTexts.pop();
		labelTexts[index] = entry;
		return index;
	}
	labelTexts.push(entry);
	return (labelTexts.length as int32) - 1;
}

export function releasePlacement(this entry: LabelText): void {
	for (const p of entry.placed) { glyphAtlas.release(p.tile); }
	for (const p of entry.placedOutline) { glyphAtlas.release(p.tile); }
	entry.placed.length = 0;
	entry.placedOutline.length = 0;
	entry.placedLines.length = 0;
	entry.placedValid = false;
	entry.placementRetryable = false;
}

export function releaseLabelGlyphs(index: int32): void {
	labelTexts[index].releasePlacement();
}

export function releaseLabelText(index: int32): void {
	const entry: LabelText = labelTexts[index];
	entry.releasePlacement();
	entry.layout = emptyLayout();
	entry.lineShapes = emptyLineShapes(entry.style);
	freeLabelTexts.push(index);
}
