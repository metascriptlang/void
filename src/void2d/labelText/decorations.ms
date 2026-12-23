import { decorationMetrics, faceMetrics, glyphAdvance, glyphIndex } from "../face";
import { fontFace } from "../font";
import { LineBox, NO_RUN, RunSegment, TextRun, UnderlineStyle, runSegments } from "../textLayout";
import { Color } from "../types";
import { Decoration, DecorationKind, LabelText } from "./records";

function decorated(runs: Readonly<Span<TextRun>>): boolean {
	for (const run of runs) {
		if (run.background.a > 0.0 || run.underline.a > 0.0 || run.strikethrough.a > 0.0 ||
			run.overline.a > 0.0) {
			return true;
		}
	}
	return false;
}

// GPUI's segments (line.rs:790-937): one per run per line; the backgrounds fill the line box,
// underline and strikethrough sit where the run's face puts them. A dotted or dashed underline
// repeats per cell as Ghostty's sprites do (font/sprite/draw/special.zig:15-140), the grid's
// cell, or else the run's `0` advance as CSS's `ch`.
export function runDecorations(this entry: LabelText): Vec<Decoration> {
	let out: Vec<Decoration> = new Array(0);
	if (!decorated(entry.runs)) { return out; }
	for (let li = 0; li < (entry.layout.lines.length as int32); li++) {
		const segments: Vec<RunSegment> = entry.layout.runSegments(li);
		const line: LineBox = entry.layout.lines[li];
		entry.lineDecorations(line, segments, DecorationKind.Background, out);
		entry.lineDecorations(line, segments, DecorationKind.Underline, out);
		entry.lineDecorations(line, segments, DecorationKind.Strikethrough, out);
		entry.lineDecorations(line, segments, DecorationKind.Overline, out);
	}
	return out;
}

function underlineKind(run: TextRun): DecorationKind {
	return match (run.underlineStyle) {
		UnderlineStyle.Solid => DecorationKind.Underline,
		UnderlineStyle.Double => DecorationKind.DoubleUnderline,
		UnderlineStyle.Dotted => DecorationKind.DottedUnderline,
		UnderlineStyle.Dashed => DecorationKind.DashedUnderline,
		UnderlineStyle.Wavy => DecorationKind.WavyUnderline,
	};
}

function cellOf(face: int32, size: float32, gridCell: float32): float32 {
	if (gridCell > 0.0) { return gridCell; }
	return glyphAdvance(face, glyphIndex(face, "0".code), size);
}

function slotColor(run: TextRun, slot: DecorationKind): Color {
	return match (slot) {
		DecorationKind.Background => run.background,
		DecorationKind.Underline => run.underline,
		DecorationKind.Overline => run.overline,
		DecorationKind.Strikethrough => run.strikethrough,
		_ => {
			console.log(`void2d: no run colour for decoration slot ${slot}`);
			unreachable;
		},
	};
}

function lineDecorations(
	this entry: LabelText,
	line: LineBox,
	segments: Readonly<Span<RunSegment>>,
	slot: DecorationKind,
	ref out: Vec<Decoration>,
): void {
	const gridCell: float32 = entry.options.forceWidth;
	let open: boolean = false;
	let openKind: DecorationKind = slot;
	let openX: float32 = 0.0;
	let openRight: float32 = 0.0;
	let openY: float32 = 0.0;
	let openH: float32 = 0.0;
	let openCell: float32 = 0.0;
	let openColor: Color = { r: 0.0, g: 0.0, b: 0.0, a: 0.0 };
	for (const segment of segments) {
		const run: int32 = segment.run;
		const x0: float32 = segment.x0;
		const right: float32 = segment.right;
		let color: Color = { r: 0.0, g: 0.0, b: 0.0, a: 0.0 };
		let kind: DecorationKind = slot;
		let y: float32 = line.top;
		let h: float32 = line.height;
		let cell: float32 = 0.0;
		if (run != NO_RUN) {
			color = slotColor(entry.runs[run], slot);
		}
		if (color.a > 0.0 && slot != DecorationKind.Background) {
			const style: TextRun = entry.runs[run];
			const face: int32 = fontFace(style.font);
			const size: float32 = style.size > 0.0 ? style.size : entry.style.size;
			const deco = decorationMetrics(face, size);
			if (slot == DecorationKind.Underline) {
				kind = underlineKind(style);
				y = line.baseline + deco.underlineTop;
				h = deco.underlineThickness;
				if (kind == DecorationKind.DoubleUnderline) {
					y = y - h;
					h = h * 3.0;
				}
				if (kind == DecorationKind.DottedUnderline || kind == DecorationKind.DashedUnderline) {
					cell = cellOf(face, size, gridCell);
				}
			} else if (slot == DecorationKind.Overline) {
				y = line.baseline - faceMetrics(face, size).ascent;
				h = deco.underlineThickness;
			} else {
				y = line.baseline + deco.strikethroughTop;
				h = deco.strikethroughThickness;
			}
		}
		const same: boolean = open && color.a > 0.0 && kind == openKind && y == openY &&
			h == openH && cell == openCell && color.r == openColor.r && color.g == openColor.g &&
			color.b == openColor.b && color.a == openColor.a;
		if (same) {
			openRight = right;
			continue;
		}
		if (open) {
			out.push({
				kind: openKind, x: openX, y: openY, w: openRight - openX, h: openH,
				color: openColor, cell: openCell,
			});
		}
		open = color.a > 0.0;
		openKind = kind;
		openX = x0;
		openRight = right;
		openY = y;
		openH = h;
		openCell = cell;
		openColor = color;
	}
	if (open) {
		out.push({
			kind: openKind, x: openX, y: openY, w: openRight - openX, h: openH, color: openColor,
			cell: openCell,
		});
	}
}

export function decorationsDiffer(stored: Readonly<Span<TextRun>>, runs: Readonly<Span<TextRun>>): boolean {
	for (let r: int32 = 0; r < (runs.length as int32); r++) {
		if (stored[r].background != runs[r].background || stored[r].underline != runs[r].underline ||
			stored[r].underlineStyle != runs[r].underlineStyle ||
			stored[r].strikethrough != runs[r].strikethrough ||
			stored[r].overline != runs[r].overline) {
			return true;
		}
	}
	return false;
}
