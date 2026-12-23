import { TextDirection } from "../textDirection";
import { LineOptions, TextError, TextRun } from "../textLayout";
import { Color } from "../types";
import { decorationsDiffer, runDecorations } from "./decorations";
import { LabelText } from "./records";
import { labelTexts } from "./table";

function shapesAlike(stored: Readonly<Span<TextRun>>, runs: Readonly<Span<TextRun>>): boolean {
	if (stored.length != runs.length) { return false; }
	for (let r: int32 = 0; r < (runs.length as int32); r++) {
		if (stored[r].len != runs[r].len || stored[r].font != runs[r].font ||
			stored[r].size != runs[r].size || stored[r].box != runs[r].box) {
			return false;
		}
	}
	return true;
}

export function setLabelRuns(index: int32, runs: Readonly<Span<TextRun>>): boolean {
	const entry: LabelText = labelTexts[index];
	if (entry.reshape || !shapesAlike(entry.runs, runs)) {
		let kept: Vec<TextRun> = new Array(0);
		for (const run of runs) { kept.push(run); }
		entry.runs = kept;
		entry.reshape = true;
		return true;
	}
	const redecorates: boolean = decorationsDiffer(entry.runs, runs);
	for (let r: int32 = 0; r < (runs.length as int32); r++) { entry.runs[r] = runs[r]; }
	if (redecorates) {
		entry.decorations = entry.runDecorations();
	}
	return false;
}

export function setLabelShapingBreaks(index: int32, breaks: Readonly<Span<int32>>): void {
	let kept: Vec<int32> = new Array(0);
	for (const at of breaks) { kept.push(at); }
	labelTexts[index].shapingBreaks = kept;
	labelTexts[index].reshape = true;
}

export function setLabelCellWidths(index: int32, widths: Readonly<Span<uint8>>): void {
	let kept: Vec<uint8> = new Array(0);
	for (const width of widths) { kept.push(width); }
	labelTexts[index].cellWidths = kept;
}

export function setLabelConstraintWidths(index: int32, widths: Readonly<Span<uint8>>): void {
	let kept: Vec<uint8> = new Array(0);
	for (const width of widths) { kept.push(width); }
	labelTexts[index].constraintWidths = kept;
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
			console.log(
				"void2d text outline: setOutline needs the outline module; " +
				"build with -d:voidTextOutline",
			);
			unreachable;
		}
	}
}

export function setLabelLines(index: int32, options: LineOptions): void {
	labelTexts[index].options = options;
}

export function labelLines(index: int32): LineOptions {
	return labelTexts[index].options;
}
