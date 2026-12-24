import { NodeRef } from "../node";
import { NO_LABEL_TEXT, labelTexts, LabelText, labelLines, labelRefusal } from "../labelText";
import {
	TextLayout, TextStyle, LineBox, LineOptions, TextRun, PLAIN_LINES, TextError, WrapAffinity,
	shapeText, wrapText,
} from "../textLayout";
import { TextDirection } from "../textDirection";
import { Bounds2D } from "../types";
import { shapeIfChanged } from "./sync";
import { stop } from "../stop";

function shapedPayload(n: NodeRef, call: string): int32 {
	const i: int32 = n.labelRow(call);
	shapeIfChanged(n.scene, i);
	return n.scene.payloads[i];
}

export function textLayout(this n: NodeRef): TextLayout {
	return labelTexts[shapedPayload(n, "textLayout")].layout;
}

export function textWidth(this n: NodeRef): float32 {
	return labelTexts[shapedPayload(n, "textWidth")].layout.width;
}

export function textHeight(this n: NodeRef): float32 {
	return labelTexts[shapedPayload(n, "textHeight")].layout.height;
}

function layoutLike(
	payload: int32, text: string, style: TextStyle,
): Result<TextLayout, TextError> {
	const noRuns: Vec<TextRun> = new Array(0);
	const noBreaks: Vec<int32> = new Array(0);
	const options: LineOptions = payload == NO_LABEL_TEXT ? PLAIN_LINES : labelLines(payload);
	const direction: TextDirection =
		payload == NO_LABEL_TEXT ? TextDirection.Auto : labelTexts[payload].direction;
	const shaped = try shapeText(text, style, noRuns, noBreaks, direction);
	return Result.ok(wrapText(shaped, style, options));
}

export function calcTextWidth(this n: NodeRef, text: string): Result<float32, TextError> {
	const payload: int32 = n.scene.payloads[n.labelRow("calcTextWidth")];
	const laid = try layoutLike(payload, text, { ...labelTexts[payload].style, maxWidth: 0.0 });
	return Result.ok(laid.width);
}

export function splitText(this n: NodeRef, text: string): Result<string, TextError> {
	const payload: int32 = n.scene.payloads[n.labelRow("splitText")];
	const laid = try layoutLike(payload, text, labelTexts[payload].style);
	return Result.ok(laid.splitText(text));
}

export function textStatus(this n: NodeRef): Result<void, TextError> {
	return labelRefusal(shapedPayload(n, "textStatus"));
}

export function xForIndex(
	this n: NodeRef, index: int32, affinity: WrapAffinity = WrapAffinity.Upstream,
): float32 {
	return labelTexts[shapedPayload(n, "xForIndex")].layout.xForIndex(index, affinity);
}

export function indexAt(this n: NodeRef, x: float32, y: float32): int32 {
	return labelTexts[shapedPayload(n, "indexAt")].layout.indexAt(x, y);
}

export function characterAt(this n: NodeRef, x: float32, y: float32): int32 {
	return labelTexts[shapedPayload(n, "characterAt")].layout.characterAt(x, y);
}

// Where a label left room for the TextBox of one of its runs, in the label's own space; null when
// truncation or maxLines cut that part of the text away. Put a child of the label there.
export function textBox(this n: NodeRef, run: int32): Bounds2D | null {
	const entry: LabelText = labelTexts[shapedPayload(n, "textBox")];
	if (run < 0 || run >= (entry.runs.length as int32)) {
		stop(`textBox of run ${run}, and the label has ${entry.runs.length}`);
	}
	return entry.layout.boxOfRun(run, entry.runs[run].box);
}

export function lineBoxAt(
	this n: NodeRef, index: int32, affinity: WrapAffinity = WrapAffinity.Upstream,
): LineBox {
	return labelTexts[shapedPayload(n, "lineBoxAt")].layout.lineBoxAt(index, affinity);
}
