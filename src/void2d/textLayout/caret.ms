import { clusterEdges } from "../bidiLayout";
import { slotLevels, lineIsBidi } from "./bidiRows";
import { LineBox, TextLayout } from "./layout";

export function splitText(this l: TextLayout, text: string): string {
	let out: string = "";
	for (let i = 0; i < (l.lines.length as int32); i++) {
		if (i > 0) { out += "\n"; }
		out += text.byteSlice(l.lines[i].byteStart, l.lines[i].byteEnd);
	}
	return out;
}

// GPUI's WrapAffinity (line_layout.rs:581-588): an index two rows share at a wrap with no
// separator is the end of the upper row, or the start of the lower one.
export enum WrapAffinity {
	Upstream,
	Downstream,
}

function lineOfIndex(this l: TextLayout, index: int32, affinity: WrapAffinity): int32 {
	const last: int32 = (l.lines.length as int32) - 1;
	for (let i = 0; i < last; i++) {
		if (index < l.lines[i + 1].indexStart ||
			(index == l.lines[i].indexEnd && affinity == WrapAffinity.Upstream)) {
			return i;
		}
	}
	return last;
}

// GPUI's x_for_index (line_layout.rs:61-129), over every line: the x of the caret before
// `index`, a UTF-16 unit; past a line's last glyph it is the line's end.
export function xForIndex(
	this l: TextLayout, index: int32, affinity: WrapAffinity = WrapAffinity.Upstream,
): float32 {
	if ((l.lines.length as int32) == 0) { return 0.0; }
	const li: int32 = l.lineOfIndex(index, affinity);
	const line: LineBox = l.lines[li];
	const end: int32 = line.firstGlyph + line.glyphCount;
	if (l.lineIsBidi(li)) {
		const edges = l.lineEdges(li);
		const clusters: int32 = edges.starts.length as int32;
		for (let k = line.firstGlyph; k < end; k++) {
			if (l.glyphs[k].index < index) { continue; }
			for (let j = 0; j < clusters; j++) {
				if (edges.starts[j] >= k) { return edges.edges[j]; }
			}
		}
		return edges.edges[clusters];
	}
	for (let k = line.firstGlyph; k < end; k++) {
		if (l.glyphs[k].index >= index) { return l.glyphs[k].x; }
	}
	return l.clusterEnd(line);
}

function distance(a: float32, b: float32): float32 {
	return a < b ? b - a : a - b;
}

struct LineEdges {
	starts: Vec<int32>;
	edges: Vec<float32>;
}

// The strong caret of every cluster boundary of a line, then of its end: edges[j] is the
// boundary before the cluster that starts at slot starts[j].
function lineEdges(this l: TextLayout, li: int32): LineEdges {
	const first: int32 = l.lines[li].firstGlyph;
	const end: int32 = first + l.lines[li].glyphCount;
	let flags: Vec<boolean> = new Array(0);
	let xs: Vec<float32> = new Array(0);
	let advances: Vec<float32> = new Array(0);
	let starts: Vec<int32> = new Array(0);
	for (let k = first; k < end; k++) {
		flags.push(l.glyphs[k].clusterStart);
		xs.push(l.glyphs[k].x);
		advances.push(l.glyphs[k].advance);
		if (k == first || l.glyphs[k].clusterStart) { starts.push(k); }
	}
	let edges: Vec<float32> = new Array(0);
	clusterEdges(l.slotLevels(li), flags, xs, advances, l.bidi.lineLevels[li], edges);
	return { starts: starts, edges: edges };
}

function clusterEnd(this l: TextLayout, line: LineBox): float32 {
	if (line.glyphCount == 0) { return line.x; }
	let right: float32 = line.x;
	for (let k = line.firstGlyph + line.glyphCount - 1; k >= line.firstGlyph; k--) {
		const edge: float32 = l.glyphs[k].x + l.glyphs[k].advance;
		if (edge > right) { right = edge; }
		if (l.glyphs[k].clusterStart) { break; }
	}
	return right;
}

export function lineBoxAt(
	this l: TextLayout, index: int32, affinity: WrapAffinity = WrapAffinity.Upstream,
): LineBox {
	return l.lines[l.lineOfIndex(index, affinity)];
}

function lineUnder(this l: TextLayout, y: float32): int32 {
	let li: int32 = 0;
	while (li + 1 < (l.lines.length as int32) && y >= l.lines[li + 1].top) { li = li + 1; }
	return li;
}

export const NO_CHARACTER: int32 = -1;

// GPUI's index_for_position (line_layout.rs:833-855): the character the point is on, where
// indexAt is the caret stop nearest to it.
export function characterAt(this l: TextLayout, x: float32, y: float32): int32 {
	if ((l.lines.length as int32) == 0 || y < 0.0 || y >= l.height) { return NO_CHARACTER; }
	const line: LineBox = l.lines[l.lineUnder(y)];
	const end: int32 = line.firstGlyph + line.glyphCount;
	let found: int32 = NO_CHARACTER;
	let nearest: float32 = Infinity as float32;
	let rowLeft: float32 = Infinity as float32;
	let rowRight: float32 = -Infinity as float32;
	let k: int32 = line.firstGlyph;
	while (k < end) {
		const first: int32 = k;
		let left: float32 = l.glyphs[k].x;
		let right: float32 = left + l.glyphs[k].advance;
		k = k + 1;
		while (k < end && !l.glyphs[k].clusterStart) {
			left = Math.min(left, l.glyphs[k].x);
			right = Math.max(right, l.glyphs[k].x + l.glyphs[k].advance);
			k = k + 1;
		}
		rowLeft = Math.min(rowLeft, left);
		rowRight = Math.max(rowRight, right);
		const apart: float32 = x < left ? left - x : x < right ? -1.0 : x - right;
		if (apart <= nearest) {
			nearest = apart;
			found = l.glyphs[first].index;
		}
	}
	return rowLeft <= x && x < rowRight ? found : NO_CHARACTER;
}

// GPUI's closest_index_for_x on the line under `y`: the grapheme boundary nearest to `x`.
export function indexAt(this l: TextLayout, x: float32, y: float32): int32 {
	if ((l.lines.length as int32) == 0) { return 0; }
	const li: int32 = l.lineUnder(y);
	const line: LineBox = l.lines[li];
	const end: int32 = line.firstGlyph + line.glyphCount;
	if (l.lineIsBidi(li)) {
		const edges = l.lineEdges(li);
		const clusters: int32 = edges.starts.length as int32;
		let best: int32 = l.glyphs[edges.starts[0]].index;
		let nearest: float32 = distance(x, edges.edges[0]);
		for (let j = 1; j <= clusters; j++) {
			const apart: float32 = distance(x, edges.edges[j]);
			if (apart <= nearest) {
				nearest = apart;
				best = j < clusters ? l.glyphs[edges.starts[j]].index : line.indexEnd;
			}
		}
		return best;
	}
	for (let k = line.firstGlyph; k < end; k++) {
		if (!l.glyphs[k].clusterStart) { continue; }
		let right: float32 = l.glyphs[k].x + l.glyphs[k].advance;
		let next: int32 = k + 1;
		while (next < end && !l.glyphs[next].clusterStart) {
			right = l.glyphs[next].x + l.glyphs[next].advance;
			next = next + 1;
		}
		if (x < (l.glyphs[k].x + right) * 0.5) { return l.glyphs[k].index; }
	}
	return line.indexEnd;
}
