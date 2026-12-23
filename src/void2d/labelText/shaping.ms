import { fontResolutionEpoch } from "../font";
import {
	TextRun,
	TextStyle,
	describe,
	emptyLineShapes,
	shapeLines,
	textShapingOn,
	wrapLines,
} from "../textLayout";
import { runDecorations } from "./decorations";
import { LabelText } from "./records";
import { labelTexts } from "./table";

// A font that arrived since the text was shaped may draw it with another face, so it is laid out
// again, as Flutter's paragraphs are (systemFontsDidChange, rendering/paragraph.dart:881).
export function fontsChanged(this entry: LabelText): boolean {
	return entry.lineShapes.fontEpoch != fontResolutionEpoch();
}

function shapeStale(this entry: LabelText, text: string, style: TextStyle): boolean {
	const shapedWith: TextStyle = entry.lineShapes.style;
	return entry.reshape || entry.fontsChanged() ||
		(entry.lineShapes.lines.length as int32) == 0 || !text.equals(entry.shapedText) ||
		entry.shapedWithShaping != textShapingOn() || style.font != shapedWith.font ||
		style.size != shapedWith.size || style.letterSpacing != shapedWith.letterSpacing;
}

// A width, alignment or line-option change wraps the shaped text again; only a change to what
// is shaped looks glyphs up (T1 "a width change lays out no glyph again").
export function shapeLabel(index: int32, text: string, style: TextStyle): void {
	const entry: LabelText = labelTexts[index];
	entry.placedValid = false;
	if (entry.shapeStale(text, style)) {
		const shaped = shapeLines(
			text, style, entry.runs, entry.shapingBreaks, entry.direction, entry.lineShapes,
		);
		entry.shapedText = text;
		entry.shapedWithShaping = textShapingOn();
		entry.reshape = false;
		entry.textRefused = !shaped.ok;
		if (!shaped.ok) {
			entry.textRefusal = shaped.error;
			console.log(`void2d: label text is not drawn: ${shaped.error.describe()}`);
			entry.shapeNothing(style);
		}
	}
	entry.style = style;
	entry.selectionStale = true;
	wrapLines(
		entry.lineShapes,
		style,
		entry.options,
		entry.cellWidths,
		entry.constraintWidths,
		entry.layout,
	);
	entry.decorations = entry.runDecorations();
}

function shapeNothing(this entry: LabelText, style: TextStyle): void {
	const noRuns: Vec<TextRun> = new Array(0);
	const noBreaks: Vec<int32> = new Array(0);
	entry.lineShapes = emptyLineShapes(style);
	const empty = shapeLines("", style, noRuns, noBreaks, entry.direction, entry.lineShapes);
	if (!empty.ok) {
		console.log(`void2d: the empty text was refused: ${empty.error.describe()}`);
		unreachable;
	}
}
