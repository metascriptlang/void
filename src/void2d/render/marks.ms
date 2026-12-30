import { drawUiInstance, currentRenderScale } from "../draw";
import { InstanceMode, uiInstance } from "../instance";
import {
	LabelText, HighlightSpan, Decoration, DecorationKind, baselineOn, fraction, regimeOf,
} from "../labelText";
import { LineBox } from "../textLayout";
import { Color, Transform2D, vec2 } from "../types";
import { BlendMode } from "../../gpu/state";
import { axisAligned, snapEdge, snapStroke } from "../snap";
import { faded } from "./colours";
import { SELECTION_MARGIN } from "./extents";
import { sharedGlyphView } from "./box";

export const SELECTION_RADIUS: float32 = 2.0;

// A run segment's box in local units, its edges on device pixels when the label is
// axis-aligned; `thickness` > 0 makes the height a stroke of at least one device pixel.
export function segmentBox(
	x0: float32,
	x1: float32,
	y: float32,
	height: float32,
	stroke: boolean,
	world: Transform2D,
	scale: float32,
): [float32, float32, float32, float32] {
	if (!axisAligned(world.a, world.b, world.c, world.d)) { return [x0, y, x1 - x0, height]; }
	const a: float32 = world.a * scale;
	const d: float32 = world.d * scale;
	const tx: float32 = world.tx * scale;
	const ty: float32 = world.ty * scale;
	const left: float32 = snapEdge(a * x0 + tx);
	const right: float32 = snapEdge(a * x1 + tx);
	const top: float32 = snapEdge(d * y + ty);
	const bottom: float32 = stroke ? top + snapStroke(height * d) : snapEdge(d * (y + height) + ty);
	return [(left - tx) / a, (top - ty) / d, (right - left) / a, (bottom - top) / d];
}

export function emitRunBox(
	blend: BlendMode,
	world: Transform2D,
	box: [float32, float32, float32, float32],
	fill: Color,
): void {
	const [x, y, w, h] = box;
	if (w <= 0.0 || h <= 0.0) { return; }
	const origin = vec2(x, y) * world;
	drawUiInstance(sharedGlyphView(), blend,
		uiInstance(InstanceMode.Box, world, origin.x, origin.y, w, h, fill));
}

const LINE_SOLID: float32 = 0.0;
const LINE_WAVY: float32 = 1.0;
const LINE_DOTTED: float32 = 2.0;
const LINE_DASHED: float32 = 3.0;

function emitRunLine(
	blend: BlendMode,
	world: Transform2D,
	box: [float32, float32, float32, float32],
	pattern: float32,
	repeat: float32,
	fill: Color,
): void {
	const [x, y, w, h] = box;
	if (w <= 0.0 || h <= 0.0) { return; }
	const quadH: float32 = pattern == LINE_WAVY ? repeat * 3.0 : h;
	const origin = vec2(x, y + (h - quadH) * 0.5) * world;
	drawUiInstance(sharedGlyphView(), blend, {
		...uiInstance(InstanceMode.Underline, world, origin.x, origin.y, w, quadH, fill),
		borders: [h, pattern, x, repeat],
	});
}

function linePattern(kind: DecorationKind): float32 {
	return match (kind) {
		DecorationKind.WavyUnderline => LINE_WAVY,
		DecorationKind.DottedUnderline => LINE_DOTTED,
		DecorationKind.DashedUnderline => LINE_DASHED,
		DecorationKind.Underline | DecorationKind.DoubleUnderline => LINE_SOLID,
		DecorationKind.Strikethrough | DecorationKind.Overline => LINE_SOLID,
		DecorationKind.Background => LINE_SOLID,
	};
}

// How far the baseline a decoration was measured from moves when its line is drawn.
export function baselineShift(text: LabelText, li: int32, world: Transform2D, scale: float32): float32 {
	const line: LineBox = text.layout.lines[li];
	return text.baselineOn(line, regimeOf(world), fraction(world.ty * scale), world.d * scale) - line.baseline;
}

export function emitDecorations(
	blend: BlendMode,
	text: LabelText,
	world: Transform2D,
	na: float32,
	backgrounds: boolean,
): void {
	const scale: float32 = currentRenderScale();
	for (let i = 0; i < (text.decorations.length as int32); i++) {
		const d: Decoration = text.decorations[i];
		const background: boolean = d.kind == DecorationKind.Background;
		if (background != backgrounds) { continue; }
		const y: float32 = background ? d.y : d.y + baselineShift(text, d.line, world, scale);
		if (d.kind == DecorationKind.DoubleUnderline) {
			const bar: float32 = d.h / 3.0;
			const upper = segmentBox(d.x, d.x + d.w, y, bar, true, world, scale);
			const lower = segmentBox(d.x, d.x + d.w, y + 2.0 * bar, bar, true, world, scale);
			emitRunLine(blend, world, upper, LINE_SOLID, 0.0, d.color.faded(na));
			emitRunLine(blend, world, lower, LINE_SOLID, 0.0, d.color.faded(na));
			continue;
		}
		const box = segmentBox(d.x, d.x + d.w, y, d.h, !background, world, scale);
		if (background) {
			emitRunBox(blend, world, box, d.color.faded(na));
		} else {
			const repeat: float32 = d.kind == DecorationKind.WavyUnderline ? d.h : d.cell;
			emitRunLine(blend, world, box, linePattern(d.kind), repeat, d.color.faded(na));
		}
	}
}

const NO_SPAN: [float32, float32] = [0.0, -1.0];

// The span of the same highlight on the row above (`step` -1) or below (1) that shares the most
// of span `k`'s width.
function neighbourSpan(this text: LabelText, k: int32, step: int32): [float32, float32] {
	const own: HighlightSpan = text.highlightSpans[k];
	let best: [float32, float32] = NO_SPAN;
	let reach: float32 = -1e30;
	for (let n: int32 = k + step; n >= 0 && n < (text.highlightSpans.length as int32); n += step) {
		const span: HighlightSpan = text.highlightSpans[n];
		if (span.highlight != own.highlight || Math.abs(span.row - own.row) > 1) { break; }
		if (span.row == own.row) { continue; }
		const overlap: float32 = Math.min(span.x1, own.x1) - Math.max(span.x0, own.x0);
		if (overlap > reach || (step < 0 && overlap == reach)) {
			reach = overlap;
			best = [span.x0, span.x1];
		}
	}
	return best;
}

// Makepad's selection (draw_selection.rs:5-113): a quad per row carrying its neighbours' x and
// width; the fragment shader joins them with Zed's corners (selectionDistance). Highlights are
// drawn in the order given, the selection over them.
export function emitHighlights(
	blend: BlendMode, text: LabelText, world: Transform2D, na: float32,
): void {
	const leading: float32 = text.style.lineSpacing * 0.5;
	for (let k: int32 = 0; k < (text.highlightSpans.length as int32); k++) {
		const span: HighlightSpan = text.highlightSpans[k];
		const x0: float32 = span.x0;
		if (span.x1 <= x0) { continue; }
		const [p0, p1] = text.neighbourSpan(k, -1);
		const [q0, q1] = text.neighbourSpan(k, 1);
		const line: LineBox = text.layout.lines[span.row];
		const w: float32 = span.x1 - x0;
		const h: float32 = line.height + text.style.lineSpacing;
		const origin = vec2(x0 - SELECTION_MARGIN, line.top - leading) * world;
		drawUiInstance(sharedGlyphView(), blend, {
			...uiInstance(
				InstanceMode.Selection, world, origin.x, origin.y, w + SELECTION_MARGIN * 2.0, h,
				text.highlightColor(span.highlight).faded(na),
			),
			borders: [w * 0.5, h * 0.5, SELECTION_RADIUS, 0.0],
			params1: [
				p1 > p0 ? p0 - x0 : 0.0, p1 > p0 ? p1 - p0 : 0.0,
				q1 > q0 ? q0 - x0 : 0.0, q1 > q0 ? q1 - q0 : 0.0,
			],
		});
	}
}
