import { Color } from "../types";
import {
	LabelText,
	labelTexts,
	allocateLabelText,
	setLabelRuns,
	setLabelShapingBreaks,
	setLabelDirection,
	labelDirection,
	setLabelLines,
	setLabelCellWidths,
	setLabelConstraintWidths,
	labelLines,
	setLabelSelection,
	setLabelHighlights,
	TextHighlight,
	setLabelCursor,
	setLabelBlinkTime,
	setLabelOutline,
} from "../labelText";
import { FontId } from "../font";
import { Align, TextRun, TextStyle, Truncate, WrapAffinity } from "../textLayout";
import { TextDirection } from "../textDirection";
import { DrawKind, Changed } from "./records";
import { Scene2D } from "./store";
import { NodeRef, refOf, liveRow, markChanged, requireKind } from "./nodeRef";
import { newRow } from "./rows";

export function label(this s: Scene2D, text: string, size: float32, color: Color): NodeRef {
	const payload: int32 = allocateLabelText();
	labelTexts[payload].text = text;
	labelTexts[payload].style = { ...labelTexts[payload].style, size: size };
	const i: int32 = s.newRow(DrawKind.Label, payload);
	s.paints[i] = { ...s.paints[i], color: color };
	return s.refOf(i);
}

export function labelRow(this n: NodeRef, call: string): int32 {
	const i: int32 = n.liveRow(call);
	requireKind(n, i, DrawKind.Label, call, "text");
	return i;
}

function labelEntry(n: NodeRef, call: string): int32 {
	return n.scene.payloads[n.labelRow(call)];
}

function textChanged(n: NodeRef, call: string): int32 {
	const i: int32 = n.labelRow(call);
	const payload: int32 = n.scene.payloads[i];
	labelTexts[payload].stale = true;
	n.scene.markChanged(i, Changed.Text);
	return payload;
}

export function text(this n: NodeRef): string {
	return labelTexts[labelEntry(n, "text")].text;
}

export function textStyle(this n: NodeRef): TextStyle {
	return labelTexts[labelEntry(n, "textStyle")].style;
}

export function setText(this n: NodeRef, value: string): NodeRef {
	const i: int32 = n.labelRow("setText");
	const entry: LabelText = labelTexts[n.scene.payloads[i]];
	if (entry.text.equals(value)) { return n; }
	entry.text = value;
	entry.stale = true;
	n.scene.markChanged(i, Changed.Text);
	return n;
}

function putTextStyle(n: NodeRef, i: int32, style: TextStyle): void {
	const entry: LabelText = labelTexts[n.scene.payloads[i]];
	if (entry.style == style) { return; }
	entry.style = style;
	entry.stale = true;
	n.scene.markChanged(i, Changed.Text);
}

export function setTextStyle(this n: NodeRef, style: TextStyle): NodeRef {
	putTextStyle(n, n.labelRow("setTextStyle"), style);
	return n;
}

export function setFont(this n: NodeRef, font: FontId): NodeRef {
	const i: int32 = n.labelRow("setFont");
	putTextStyle(n, i, { ...labelTexts[n.scene.payloads[i]].style, font: font });
	return n;
}

export function setTextAlign(this n: NodeRef, align: Align): NodeRef {
	const i: int32 = n.labelRow("setTextAlign");
	putTextStyle(n, i, { ...labelTexts[n.scene.payloads[i]].style, align: align });
	return n;
}

export function setLetterSpacing(this n: NodeRef, spacing: float32): NodeRef {
	const i: int32 = n.labelRow("setLetterSpacing");
	putTextStyle(n, i, { ...labelTexts[n.scene.payloads[i]].style, letterSpacing: spacing });
	return n;
}

export function setLineSpacing(this n: NodeRef, spacing: float32): NodeRef {
	const i: int32 = n.labelRow("setLineSpacing");
	putTextStyle(n, i, { ...labelTexts[n.scene.payloads[i]].style, lineSpacing: spacing });
	return n;
}

export function setLineHeight(this n: NodeRef, height: float32): NodeRef {
	const i: int32 = n.labelRow("setLineHeight");
	putTextStyle(n, i, { ...labelTexts[n.scene.payloads[i]].style, lineHeight: height });
	return n;
}

export function setMaxWidth(this n: NodeRef, width: float32): NodeRef {
	const i: int32 = n.labelRow("setMaxWidth");
	putTextStyle(n, i, { ...labelTexts[n.scene.payloads[i]].style, maxWidth: width });
	return n;
}

export function setTextRuns(this n: NodeRef, runs: Readonly<Span<TextRun>>): NodeRef {
	const i: int32 = n.labelRow("setTextRuns");
	const reshapes: boolean = setLabelRuns(n.scene.payloads[i], runs);
	if (reshapes) {
		textChanged(n, "setTextRuns");
	} else {
		n.scene.markChanged(i, Changed.Paint);
	}
	return n;
}

export function setShapingBreaks(this n: NodeRef, breaks: Readonly<Span<int32>>): NodeRef {
	setLabelShapingBreaks(textChanged(n, "setShapingBreaks"), breaks);
	return n;
}

export function setCellWidths(this n: NodeRef, widths: Readonly<Span<uint8>>): NodeRef {
	setLabelCellWidths(textChanged(n, "setCellWidths"), widths);
	return n;
}

export function setConstraintWidths(this n: NodeRef, widths: Readonly<Span<uint8>>): NodeRef {
	setLabelConstraintWidths(textChanged(n, "setConstraintWidths"), widths);
	return n;
}

export function setTextDirection(this n: NodeRef, direction: TextDirection): NodeRef {
	setLabelDirection(textChanged(n, "setTextDirection"), direction);
	return n;
}

export function textDirection(this n: NodeRef): TextDirection {
	return labelDirection(labelEntry(n, "textDirection"));
}

export function setTruncate(this n: NodeRef, truncate: Truncate): NodeRef {
	const index: int32 = textChanged(n, "setTruncate");
	setLabelLines(index, { ...labelLines(index), truncate: truncate });
	return n;
}

// GPUI's line_clamp; setTruncate puts the ellipsis on the last row, and 0 shows every row.
export function setMaxLines(this n: NodeRef, rows: int32): NodeRef {
	const index: int32 = textChanged(n, "setMaxLines");
	setLabelLines(index, { ...labelLines(index), maxLines: rows });
	return n;
}

export function setHangingIndent(this n: NodeRef, indent: float32): NodeRef {
	const index: int32 = textChanged(n, "setHangingIndent");
	setLabelLines(index, { ...labelLines(index), hangingIndent: indent });
	return n;
}

// h2d's Text.wordBreak.
export function setWordBreak(this n: NodeRef, on: boolean): NodeRef {
	const index: int32 = textChanged(n, "setWordBreak");
	setLabelLines(index, { ...labelLines(index), wordBreak: on });
	return n;
}

// h2d's TextInput.selectionRange; a length of 0 clears it.
export struct SelectionRange {
	start: int32;
	length: int32;
}

export function setSelectionRange(this n: NodeRef, range: SelectionRange, color: Color): NodeRef {
	const i: int32 = n.labelRow("setSelectionRange");
	setLabelSelection(n.scene.payloads[i], range.start, range.length, color);
	n.scene.markChanged(i, Changed.Text);
	return n;
}

// Ranges filled behind the text and under the selection, in the order given, each joined across its
// rows as the selection is: search results, other people's selections. An empty list clears them.
export function setHighlights(this n: NodeRef, highlights: Readonly<Span<TextHighlight>>): NodeRef {
	const i: int32 = n.labelRow("setHighlights");
	setLabelHighlights(n.scene.payloads[i], highlights);
	n.scene.markChanged(i, Changed.Text);
	return n;
}

// h2d's TextInput.cursorIndex; -1 hides the caret, and moving it restarts the blink.
export function setCursorIndex(
	this n: NodeRef, index: int32, color: Color, affinity: WrapAffinity = WrapAffinity.Upstream,
): NodeRef {
	const i: int32 = n.labelRow("setCursorIndex");
	setLabelCursor(n.scene.payloads[i], index, color, affinity);
	n.scene.markChanged(i, Changed.Text);
	return n;
}

// h2d's TextInput.cursorBlinkTime, 0.5 s by default; 0 keeps the caret on, for a host that
// blinks it itself through setCursorIndex.
export function setCursorBlinkTime(this n: NodeRef, seconds: float32): NodeRef {
	const i: int32 = n.labelRow("setCursorBlinkTime");
	setLabelBlinkTime(n.scene.payloads[i], seconds);
	n.scene.markChanged(i, Changed.Text);
	return n;
}

export function setForceWidth(this n: NodeRef, cell: float32): NodeRef {
	const index: int32 = textChanged(n, "setForceWidth");
	setLabelLines(index, { ...labelLines(index), forceWidth: cell });
	return n;
}

// Godot's LabelSettings.outline_size and outline_color, one outline per label; a width of 0
// clears it. The width is in the label's own units, like its size.
export function setOutline(this n: NodeRef, width: float32, color: Color): NodeRef {
	const i: int32 = n.labelRow("setOutline");
	if (!(width >= 0.0)) {
		console.log(`void2d text outline: setOutline width ${width} is not zero or above`);
		unreachable;
	}
	setLabelOutline(n.scene.payloads[i], width, color);
	n.scene.markChanged(i, Changed.Text);
	return n;
}
