import {
	BidiClass,
	bidiClassOf,
	bracketCode,
	mirrorOf,
	removedByX9,
	resolveLevels,
} from "./bidi";
import {
	NO_RESET,
	SEPARATOR_RESET,
	TextDirection,
	WHITESPACE_RESET,
} from "./textDirection";

const NEWLINE: int32 = 10;

function resetOf(c: BidiClass): int32 {
	if (c == BidiClass.B || c == BidiClass.S) { return SEPARATOR_RESET; }
	if (c == BidiClass.WS || c == BidiClass.LRI || c == BidiClass.RLI || c == BidiClass.FSI ||
		c == BidiClass.PDI || removedByX9(c)) {
		return WHITESPACE_RESET;
	}
	return NO_RESET;
}

export function resolveText(
	values: Readonly<Span<int32>>,
	direction: TextDirection,
	ref levels: Vec<int32>,
	ref resets: Vec<int32>,
	ref paragraphs: Vec<int32>,
): void {
	const count: int32 = values.length as int32;
	let start: int32 = 0;
	while (true) {
		let end: int32 = start;
		while (end < count && values[end] != NEWLINE) { end = end + 1; }
		const stop: int32 = end < count ? end + 1 : end;
		let classes: Vec<BidiClass> = new Array(0);
		let brackets: Vec<int32> = new Array(0);
		for (let i = start; i < stop; i++) {
			classes.push(bidiClassOf(values[i]));
			brackets.push(bracketCode(values[i]));
		}
		let resolved: Vec<int32> = new Array(0);
		paragraphs.push(resolveLevels(classes, brackets, direction, resolved));
		for (let i = 0; i < (classes.length as int32); i++) {
			levels.push(resolved[i]);
			resets.push(resetOf(classes[i]));
		}
		if (end >= count) { break; }
		start = end + 1;
	}
}

struct Extent {
	low: float32;
	high: float32;
}

function extentOf(
	xs: Readonly<Span<float32>>, advances: Readonly<Span<float32>>, from: int32, to: int32,
): Extent {
	let low: float32 = xs[from];
	let high: float32 = xs[from] + advances[from];
	for (let k = from + 1; k < to; k++) {
		if (xs[k] < low) { low = xs[k]; }
		if (xs[k] + advances[k] > high) { high = xs[k] + advances[k]; }
	}
	return { low, high };
}

export function clusterEdges(
	levels: Readonly<Span<int32>>,
	starts: Readonly<Span<boolean>>,
	xs: Readonly<Span<float32>>,
	advances: Readonly<Span<float32>>,
	paragraph: int32,
	ref edges: Vec<float32>,
): void {
	const count: int32 = levels.length as int32;
	if (count == 0) {
		edges.push(0.0);
		return;
	}
	let first: Vec<int32> = new Array(0);
	for (let i = 0; i < count; i++) {
		if (i == 0 || starts[i]) { first.push(i); }
	}
	const clusters: int32 = first.length as int32;
	let extents: Vec<Extent> = new Array(0);
	for (let c = 0; c < clusters; c++) {
		const stop: int32 = c + 1 < clusters ? first[c + 1] : count;
		extents.push(extentOf(xs, advances, first[c], stop));
	}
	let line: Extent = extents[0];
	for (const extent of extents) {
		if (extent.low < line.low) { line.low = extent.low; }
		if (extent.high > line.high) { line.high = extent.high; }
	}

	const embedding: int32 = paragraph & 1;
	for (let j = 0; j <= clusters; j++) {
		const next: int32 = j < clusters ? levels[first[j]] & 1 : embedding;
		const previous: int32 = j > 0 ? levels[first[j - 1]] & 1 : embedding;
		const leading: float32 = j < clusters
			? (next == 0 ? xs[first[j]] : extents[j].high)
			: (embedding == 0 ? line.high : line.low);
		const trailing: float32 = j > 0
			? (previous == 0 ? extents[j - 1].high : extents[j - 1].low)
			: (embedding == 0 ? line.low : line.high);
		const sameDirection: boolean = j < clusters && previous == next;
		edges.push(sameDirection || previous != embedding ? leading : trailing);
	}
}

function sortByLow(ref spans: Vec<Extent>): void {
	for (let a = 1; a < (spans.length as int32); a++) {
		const held: Extent = spans[a];
		let b: int32 = a - 1;
		while (b >= 0 && spans[b].low > held.low) {
			spans[b + 1] = spans[b];
			b = b - 1;
		}
		spans[b + 1] = held;
	}
}

export function selectedSpans(
	starts: Readonly<Span<boolean>>,
	indices: Readonly<Span<int32>>,
	xs: Readonly<Span<float32>>,
	advances: Readonly<Span<float32>>,
	from: int32,
	to: int32,
	gap: float32,
	extraLow: float32,
	extraHigh: float32,
	ref out: Vec<float32>,
): void {
	const count: int32 = xs.length as int32;
	let spans: Vec<Extent> = new Array(0);
	let k: int32 = 0;
	while (k < count) {
		let stop: int32 = k + 1;
		while (stop < count && !starts[stop]) { stop = stop + 1; }
		if (indices[k] >= from && indices[k] < to) { spans.push(extentOf(xs, advances, k, stop)); }
		k = stop;
	}
	if (extraHigh > extraLow) { spans.push({ low: extraLow, high: extraHigh }); }
	sortByLow(spans);

	const total: int32 = spans.length as int32;
	let a: int32 = 0;
	while (a < total) {
		let right: float32 = spans[a].high;
		let b: int32 = a + 1;
		while (b < total && spans[b].low <= right + gap) {
			if (spans[b].high > right) { right = spans[b].high; }
			b = b + 1;
		}
		out.push(spans[a].low);
		out.push(right);
		a = b;
	}
}

export function joiningLetter(codepoint: int32): boolean {
	return bidiClassOf(codepoint) == BidiClass.AL;
}

export function mirroredValue(codepoint: int32): int32 {
	const mirror: int32 = mirrorOf(codepoint);
	return mirror == 0 ? codepoint : mirror;
}

// A run that reaches past `inkRight` is cut there, so trailing whitespace at the paragraph level
// hangs outside the ink on the paragraph-end side (UAX #9 L1).
export function visualPositions(
	levels: Readonly<Span<int32>>,
	xs: Readonly<Span<float32>>,
	advances: Readonly<Span<float32>>,
	inkRight: float32,
	ref out: Vec<float32>,
): void {
	const count: int32 = levels.length as int32;
	for (let i = 0; i < count; i++) { out.push(xs[i]); }
	let highest: int32 = 0;
	let lowestOdd: int32 = 1000;
	for (let i = 0; i < count; i++) {
		if (levels[i] > highest) { highest = levels[i]; }
		if ((levels[i] & 1) == 1 && levels[i] < lowestOdd) { lowestOdd = levels[i]; }
	}
	for (let level = highest; level >= lowestOdd; level--) {
		let i: int32 = 0;
		while (i < count) {
			if (levels[i] < level) {
				i = i + 1;
				continue;
			}
			let end: int32 = i;
			while (end < count && levels[end] >= level) { end = end + 1; }
			const left: float32 = xs[i];
			const logicalRight: float32 = xs[end - 1] + advances[end - 1];
			const clipped: boolean = end == count && logicalRight > inkRight;
			const right: float32 = clipped ? inkRight : logicalRight;
			for (let k = i; k < end; k++) {
				out[k] = left + right - (out[k] + advances[k]);
			}
			i = end;
		}
	}
}
