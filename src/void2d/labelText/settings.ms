import { TextDirection } from "../textDirection";
import { LineOptions, NO_RUN, TextError, TextRun, splitsShaping } from "../textLayout";
import { Color } from "../types";
import { decorationsDiffer, runDecorations } from "./decorations";
import { LabelText } from "./records";
import { labelTexts } from "./table";
import { stopIn } from "../stop";

function shapesAlike(stored: Readonly<Span<TextRun>>, runs: Readonly<Span<TextRun>>): boolean {
	if (stored.length != runs.length) { return false; }
	let previous: int32 = NO_RUN;
	for (let r: int32 = 0; r < (runs.length as int32); r++) {
		if (stored[r].len != runs[r].len || stored[r].font != runs[r].font ||
			stored[r].size != runs[r].size || stored[r].box != runs[r].box) {
			return false;
		}
		if (runs[r].len == 0) { continue; }
		if (previous != NO_RUN &&
			splitsShaping(stored[previous], stored[r]) != splitsShaping(runs[previous], runs[r])) {
			return false;
		}
		previous = r;
	}
	return true;
}

export function setLabelRuns(index: int32, runs: Readonly<Span<TextRun>>): boolean {
	const entry: LabelText = labelTexts[index];
	if (entry.reshape || !shapesAlike(entry.runs, runs)) {
		entry.runs = [...runs];
		entry.reshape = true;
		return true;
	}
	const redecorates: boolean = decorationsDiffer(entry.runs, runs);
	for (let r: int32 = 0; r < (runs.length as int32); r++) { entry.runs[r] = runs[r]; }
	if (redecorates) { entry.decorations = entry.runDecorations(); }
	return false;
}

export function setLabelShapingBreaks(index: int32, breaks: Readonly<Span<int32>>): void {
	labelTexts[index].shapingBreaks = [...breaks];
	labelTexts[index].reshape = true;
}

export function setLabelCellWidths(index: int32, widths: Readonly<Span<uint8>>): void {
	labelTexts[index].cellWidths = [...widths];
}

export function setLabelConstraintWidths(index: int32, widths: Readonly<Span<uint8>>): void {
	labelTexts[index].constraintWidths = [...widths];
}

export function setLabelDirection(index: int32, direction: TextDirection): void {
	labelTexts[index].direction = direction;
	labelTexts[index].reshape = true;
}

export function labelDirection(index: int32): TextDirection {
	return labelTexts[index].direction;
}

export function labelRefusal(index: int32): Result<void, TextError> {
	if (labelTexts[index].textRefused) { return Result.err(labelTexts[index].textRefusal); }
	return Result.ok(null);
}

export function setLabelOutline(index: int32, width: float32, color: Color): void {
	when (voidTextOutline) {
		const entry: LabelText = labelTexts[index];
		entry.outlineWidth = width;
		entry.outlineColor = color;
	} else {
		if (width > 0.0) {
			stopIn("text outline", "setOutline needs the outline module; " +
				"build with -d:voidTextOutline");
		}
	}
}

export function setLabelLines(index: int32, options: LineOptions): void {
	labelTexts[index].options = options;
}

export function labelLines(index: int32): LineOptions {
	return labelTexts[index].options;
}
