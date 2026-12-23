import { TextStyle } from "../textStyle";
import { TextDirection } from "../textDirection";
import { faceMetrics, decorationMetrics } from "../face";
import { fontFace } from "../font";
import { CellMetrics } from "../nerdFont";
import { constraintBox, mismatchedCells, mismatchedConstraints } from "./cellGrid";
import { TextLayout, ShapedText } from "./layout";
import { LineOptions, PLAIN_LINES } from "./lineOptions";
import { RowLimit, NO_ROW_LIMIT, holdsText, LineWrap, emptyWrap } from "./lineWrap";
import { wrapsAt, wrapParagraph, paragraphEndFrom } from "./paragraph";
import { TextError } from "./refusal";
import { rowHeight, alignLines } from "./rowMetrics";
import { TextRun } from "./runs";
import { shapeText } from "./shapeText";

export function wrapText(shaped: ShapedText, style: TextStyle, options: LineOptions): TextLayout {
	const noCells: Vec<uint8> = new Array(0);
	return wrapOnGrid(shaped, style, options, noCells, noCells);
}

function laidOut(rows: LineWrap, style: TextStyle, primary: int32): TextLayout {
	alignLines(rows.glyphs, rows.rows, style, rows.width);
	const metrics = faceMetrics(primary, style.size);
	return {
		glyphs: move rows.glyphs,
		bidi: move rows.bidi,
		lines: move rows.rows,
		ascent: metrics.ascent,
		descent: metrics.descent,
		lineHeight: rowHeight(style, metrics),
		width: rows.width,
		height: rows.top - style.lineSpacing,
		decoration: decorationMetrics(primary, style.size),
	};
}

export function wrapOnGrid(
	shaped: ShapedText, style: TextStyle, options: LineOptions, cellWidths: Readonly<Span<uint8>>,
	constraintWidths: Readonly<Span<uint8>>,
): TextLayout {
	if (mismatchedCells(shaped.bytes, cellWidths)) { return wrapText(shaped, style, options); }
	if (mismatchedConstraints(shaped.bytes, constraintWidths)) {
		const noConstraints: Vec<uint8> = new Array(0);
		return wrapOnGrid(shaped, style, options, cellWidths, noConstraints);
	}
	const primary: int32 = fontFace(style.font);
	const cellBox: CellMetrics = constraintBox(primary, style, options, constraintWidths);
	const wrapping: boolean = wrapsAt(shaped, style, options, cellWidths);
	const count: int32 = shaped.glyphs.length as int32;
	let rows: LineWrap = emptyWrap();
	let start: int32 = 0;
	while (true) {
		const paragraphEnd: int32 = paragraphEndFrom(shaped, start);
		const limit: RowLimit = options.maxLines <= 0 ? NO_ROW_LIMIT : {
			rows: options.maxLines - (rows.rows.length as int32),
			textBelow: holdsText(shaped.glyphs, paragraphEnd),
		};
		wrapParagraph(
			shaped, start, paragraphEnd, style, options, cellWidths, constraintWidths, cellBox, wrapping,
			limit, primary, rows,
		);
		if (paragraphEnd >= count || (rows.rows.length as int32) == options.maxLines) { break; }
		start = paragraphEnd + 1;
	}
	return laidOut(rows, style, primary);
}

export function layout(
	this typeof TextLayout,
	text: string,
	style: TextStyle,
	direction: TextDirection = TextDirection.Auto,
): Result<TextLayout, TextError> {
	const plain: Vec<TextRun> = new Array(0);
	return layoutRuns(text, style, plain, direction);
}

export function layoutRuns(
	text: string,
	style: TextStyle,
	runs: Readonly<Span<TextRun>>,
	direction: TextDirection = TextDirection.Auto,
): Result<TextLayout, TextError> {
	const noBreaks: Vec<int32> = new Array(0);
	const shaped = try shapeText(text, style, runs, noBreaks, direction);
	return Result.ok(wrapText(shaped, style, PLAIN_LINES));
}

export function calcTextWidth(text: string, style: TextStyle): Result<float32, TextError> {
	const laid = try TextLayout.layout(text, { ...style, maxWidth: 0.0 });
	return Result.ok(laid.width);
}
