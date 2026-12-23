import { NO_RESET, SEPARATOR_RESET, WHITESPACE_RESET } from "../textDirection";
import { BidiClass, removedByX9, isolateInitiator } from "./classes";
import { MAX_DEPTH } from "./explicit";

// Characters X9 removes count as whitespace here (UAX #9 section 5.2).
export function resetOf(c: BidiClass): int32 {
	if (c == BidiClass.B || c == BidiClass.S) { return SEPARATOR_RESET; }
	if (c == BidiClass.WS || isolateInitiator(c) || c == BidiClass.PDI || removedByX9(c)) {
		return WHITESPACE_RESET;
	}
	return NO_RESET;
}

export function resetLineEnds(
	classes: Readonly<Span<BidiClass>>,
	paragraph: int32,
	from: int32,
	to: int32,
	ref levels: Vec<int32>,
): void {
	let trailing: boolean = true;
	for (let i = to - 1; i >= from; i--) {
		const reset: int32 = resetOf(classes[i]);
		if (reset == SEPARATOR_RESET) {
			levels[i] = paragraph;
			trailing = true;
		} else if (reset == WHITESPACE_RESET) {
			if (trailing) { levels[i] = paragraph; }
		} else {
			trailing = false;
		}
	}
}

function reverseWithin(ref order: Vec<int32>, first: int32, last: int32): void {
	let a: int32 = first;
	let b: int32 = last;
	while (a < b) {
		const held: int32 = order[a];
		order[a] = order[b];
		order[b] = held;
		a = a + 1;
		b = b - 1;
	}
}

export function reorderLine(
	levels: Readonly<Span<int32>>, from: int32, to: int32, ref order: Vec<int32>,
): void {
	const base: int32 = (order.length as int32) - from;
	let highest: int32 = 0;
	let lowestOdd: int32 = MAX_DEPTH + 2;
	for (let i = from; i < to; i++) {
		order.push(i);
		if (levels[i] > highest) { highest = levels[i]; }
		if ((levels[i] & 1) == 1 && levels[i] < lowestOdd) { lowestOdd = levels[i]; }
	}
	for (let level = highest; level >= lowestOdd; level--) {
		let i: int32 = from;
		while (i < to) {
			if (levels[i] < level) {
				i = i + 1;
				continue;
			}
			let end: int32 = i;
			while (end < to && levels[end] >= level) { end = end + 1; }
			reverseWithin(order, base + i, base + end - 1);
			i = end;
		}
	}
}
