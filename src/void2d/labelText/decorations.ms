import { decorationMetrics, faceMetrics, glyphAdvance, glyphIndex } from "../face";
import { fontFace } from "../font";
import { LineBox, NO_RUN, RunSegment, TextRun, UnderlineStyle, runSegments } from "../textLayout";
import { Color } from "../types";
import { Decoration, DecorationKind, LabelText } from "./records";

enum RunSlot {
	Background,
	Underline,
	Strikethrough,
	Overline,
}

struct Band {
	kind: DecorationKind;
	y: float32;
	h: float32;
	cell: float32;
}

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
		entry.lineDecorations(li as int32, segments, RunSlot.Background, out);
		entry.lineDecorations(li as int32, segments, RunSlot.Underline, out);
		entry.lineDecorations(li as int32, segments, RunSlot.Strikethrough, out);
		entry.lineDecorations(li as int32, segments, RunSlot.Overline, out);
	}
	return out;
}

function lineDecorations(
	this entry: LabelText,
	line: int32,
	segments: Readonly<Span<RunSegment>>,
	slot: RunSlot,
	ref out: Vec<Decoration>,
): void {
	let open: boolean = false;
	for (const segment of segments) {
		const drawn: Decoration | null = entry.decorationOf(line, segment, slot);
		if (drawn === null) {
			open = false;
			continue;
		}
		const last: int32 = (out.length as int32) - 1;
		if (open && drawn.continues(out[last])) {
			out[last].w = segment.right - out[last].x;
		} else {
			out.push(drawn);
			open = true;
		}
	}
}

function continues(this a: Decoration, b: Decoration): boolean {
	return a.kind == b.kind && a.y == b.y && a.h == b.h && a.cell == b.cell && a.color == b.color;
}

function decorationOf(
	this entry: LabelText,
	li: int32,
	segment: RunSegment,
	slot: RunSlot,
): Decoration | null {
	if (segment.run == NO_RUN) { return null; }
	const run: TextRun = entry.runs[segment.run];
	const color: Color = run.slotColor(slot);
	if (!(color.a > 0.0)) { return null; }
	const line: LineBox = entry.layout.lines[li];
	const band: Band = match (slot) {
		RunSlot.Background => backgroundBand(line),
		RunSlot.Underline => entry.underlineBand(line, run),
		RunSlot.Strikethrough => entry.strikethroughBand(line, run),
		RunSlot.Overline => entry.overlineBand(line, run),
	};
	return {
		kind: band.kind,
		line: li,
		x: segment.x0,
		y: band.y,
		w: segment.right - segment.x0,
		h: band.h,
		color: color,
		cell: band.cell,
	};
}

function slotColor(this run: TextRun, slot: RunSlot): Color {
	return match (slot) {
		RunSlot.Background => run.background,
		RunSlot.Underline => run.underline,
		RunSlot.Strikethrough => run.strikethrough,
		RunSlot.Overline => run.overline,
	};
}

function backgroundBand(line: LineBox): Band {
	return { kind: DecorationKind.Background, y: line.top, h: line.height, cell: 0.0 };
}

function underlineBand(this entry: LabelText, line: LineBox, run: TextRun): Band {
	const face: int32 = fontFace(run.font);
	const size: float32 = entry.sizeOf(run);
	const metrics = decorationMetrics(face, size);
	const y: float32 = line.baseline + metrics.underlineTop;
	const h: float32 = metrics.underlineThickness;
	return match (run.underlineStyle) {
		UnderlineStyle.Solid => ({ kind: DecorationKind.Underline, y: y, h: h, cell: 0.0 }),
		UnderlineStyle.Double => ({
			kind: DecorationKind.DoubleUnderline, y: y - h, h: h * 3.0, cell: 0.0,
		}),
		UnderlineStyle.Dotted => ({
			kind: DecorationKind.DottedUnderline, y: y, h: h, cell: entry.cellOf(face, size),
		}),
		UnderlineStyle.Dashed => ({
			kind: DecorationKind.DashedUnderline, y: y, h: h, cell: entry.cellOf(face, size),
		}),
		UnderlineStyle.Wavy => ({ kind: DecorationKind.WavyUnderline, y: y, h: h, cell: 0.0 }),
	};
}

function strikethroughBand(this entry: LabelText, line: LineBox, run: TextRun): Band {
	const metrics = decorationMetrics(fontFace(run.font), entry.sizeOf(run));
	return {
		kind: DecorationKind.Strikethrough,
		y: line.baseline + metrics.strikethroughTop,
		h: metrics.strikethroughThickness,
		cell: 0.0,
	};
}

function overlineBand(this entry: LabelText, line: LineBox, run: TextRun): Band {
	const face: int32 = fontFace(run.font);
	const size: float32 = entry.sizeOf(run);
	return {
		kind: DecorationKind.Overline,
		y: line.baseline - faceMetrics(face, size).ascent,
		h: decorationMetrics(face, size).underlineThickness,
		cell: 0.0,
	};
}

function sizeOf(this entry: LabelText, run: TextRun): float32 {
	return run.size > 0.0 ? run.size : entry.style.size;
}

function cellOf(this entry: LabelText, face: int32, size: float32): float32 {
	if (entry.options.forceWidth > 0.0) { return entry.options.forceWidth; }
	return glyphAdvance(face, glyphIndex(face, "0".code), size);
}

export function decorationsDiffer(
	stored: Readonly<Span<TextRun>>,
	runs: Readonly<Span<TextRun>>,
): boolean {
	for (let r: int32 = 0; r < (runs.length as int32); r++) {
		if (stored[r].background != runs[r].background ||
			stored[r].underline != runs[r].underline ||
			stored[r].underlineStyle != runs[r].underlineStyle ||
			stored[r].strikethrough != runs[r].strikethrough ||
			stored[r].overline != runs[r].overline) {
			return true;
		}
	}
	return false;
}
