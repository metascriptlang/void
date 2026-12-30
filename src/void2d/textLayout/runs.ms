import { Color } from "../types";
import { FontId } from "../font";

export const OBJECT_REPLACEMENT: int32 = 0xFFFC;
export const NO_RUN: int32 = -1;

export enum UnderlineStyle { Solid, Double, Dotted, Dashed, Wavy }

// Room a line keeps for something the caller draws, sitting `ascent` above the baseline and
// `descent` below it. Its run covers one U+FFFC, the character Unicode gives such an object.
export struct TextBox {
	width: float32;
	ascent: float32;
	descent: float32;
}

export const NO_TEXT_BOX: TextBox = { width: 0.0, ascent: 0.0, descent: 0.0 };

export struct TextRun {
	len: int32;
	font: FontId;
	size: float32;   // 0: the label's
	box: TextBox;
	color: Color;
	background: Color;
	underline: Color;
	underlineStyle: UnderlineStyle;
	strikethrough: Color;
	overline: Color;
}

@inline export function boxesOf(runs: Readonly<Span<TextRun>>): Vec<TextBox> {
	let out: Vec<TextBox> = new Array(0);
	let any: boolean = false;
	for (const run of runs) { any = any || run.box != NO_TEXT_BOX; }
	if (!any) { return out; }
	for (const run of runs) { out.push(run.box); }
	return out;
}

// GPUI's font_runs (text_system.rs:1078-1111 @a923622): a background never splits shaping, any
// other change of style does.
export function splitsShaping(a: TextRun, b: TextRun): boolean {
	return a.font != b.font || a.size != b.size || a.box != b.box || a.color != b.color ||
		a.underline != b.underline || a.underlineStyle != b.underlineStyle ||
		a.strikethrough != b.strikethrough || a.overline != b.overline;
}

// What of a run its shape depends on; its length is kept beside it.
export struct RunShape {
	font: FontId;
	size: float32;
	box: TextBox;
	splits: boolean;
}

export function runShapeAfter(
	runs: Readonly<Span<TextRun>>, previous: int32, run: int32,
): RunShape {
	return {
		font: runs[run].font, size: runs[run].size, box: runs[run].box,
		splits: previous != NO_RUN && splitsShaping(runs[previous], runs[run]),
	};
}
