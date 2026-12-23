import { BIDI_CLASS_RANGES, BIDI_BRACKETS, BIDI_MIRRORS } from "./bidiTable";
import { rangeValue, pairValue } from "./unicodeRanges";
import { TextDirection } from "./textDirection";

export enum BidiClass {
	L,
	R,
	AL,
	EN,
	ES,
	ET,
	AN,
	CS,
	NSM,
	BN,
	B,
	S,
	WS,
	ON,
	LRE,
	LRO,
	RLE,
	RLO,
	PDF,
	LRI,
	RLI,
	FSI,
	PDI,
}

export const MAX_DEPTH: int32 = 125;
export const MAX_BRACKET_STACK: int32 = 63;

const NO_MATCH: int32 = -1;

export function bidiClassOf(codepoint: int32): BidiClass {
	if (codepoint < 0 || codepoint > 0x10FFFF) { return BidiClass.L; }
	return rangeValue(BIDI_CLASS_RANGES, 5, 31, codepoint) as BidiClass;
}

export function bracketCode(codepoint: int32): int32 {
	return pairValue(BIDI_BRACKETS, codepoint);
}

export function mirrorOf(codepoint: int32): int32 {
	return pairValue(BIDI_MIRRORS, codepoint);
}

export function removedByX9(c: BidiClass): boolean {
	return c == BidiClass.BN || c == BidiClass.LRE || c == BidiClass.RLE ||
		c == BidiClass.LRO || c == BidiClass.RLO || c == BidiClass.PDF;
}

function isolateInitiator(c: BidiClass): boolean {
	return c == BidiClass.LRI || c == BidiClass.RLI || c == BidiClass.FSI;
}

function neutralOrIsolate(c: BidiClass): boolean {
	return c == BidiClass.B || c == BidiClass.S || c == BidiClass.WS || c == BidiClass.ON ||
		c == BidiClass.FSI || c == BidiClass.LRI || c == BidiClass.RLI || c == BidiClass.PDI;
}

function strongDirection(c: BidiClass): BidiClass {
	return c == BidiClass.L ? BidiClass.L : BidiClass.R;
}

function directionOfLevel(level: int32): BidiClass {
	return (level & 1) == 1 ? BidiClass.R : BidiClass.L;
}

function matchIsolates(classes: Readonly<Span<BidiClass>>, ref matching: Vec<int32>): void {
	const count: int32 = classes.length as int32;
	for (let i = 0; i < count; i++) { matching.push(NO_MATCH); }
	let open: Vec<int32> = new Array(0);
	for (let i = 0; i < count; i++) {
		const c: BidiClass = classes[i];
		if (isolateInitiator(c)) {
			open.push(i);
		} else if (c == BidiClass.PDI && (open.length as int32) > 0) {
			const from: int32 = open.pop();
			matching[from] = i;
		} else if (c == BidiClass.B) {
			while ((open.length as int32) > 0) { open.pop(); }
		}
	}
}

function firstStrong(
	classes: Readonly<Span<BidiClass>>, matching: Readonly<Span<int32>>, from: int32, to: int32,
): BidiClass {
	let i: int32 = from;
	while (i < to) {
		const c: BidiClass = classes[i];
		if (c == BidiClass.L) { return BidiClass.L; }
		if (c == BidiClass.R || c == BidiClass.AL) { return BidiClass.R; }
		if (isolateInitiator(c)) {
			if (matching[i] == NO_MATCH) { return BidiClass.BN; }
			i = matching[i];
		}
		i = i + 1;
	}
	return BidiClass.BN;
}

enum Override { Neutral, Left, Right }

struct Status {
	level: int32;
	override: Override;
	isolate: boolean;
}

struct ExplicitState {
	stack: Vec<Status>;
	overflowIsolates: int32;
	overflowEmbeddings: int32;
	validIsolates: int32;
}

function top(this s: ExplicitState): Status {
	return s.stack[(s.stack.length as int32) - 1];
}

function nextLevel(this s: ExplicitState, odd: boolean): int32 {
	const level: int32 = s.top().level;
	return ((level & 1) == 1) == odd ? level + 2 : level + 1;
}

function overridden(this s: ExplicitState, c: BidiClass): BidiClass {
	return match (s.top().override) {
		Override.Left => BidiClass.L,
		Override.Right => BidiClass.R,
		Override.Neutral => c,
	};
}

function hasRoomFor(this s: ExplicitState, level: int32): boolean {
	return level <= MAX_DEPTH && s.overflowIsolates == 0 && s.overflowEmbeddings == 0;
}

function embed(this ref s: ExplicitState, odd: boolean, override: Override): void {
	const level: int32 = s.nextLevel(odd);
	if (s.hasRoomFor(level)) {
		s.stack.push({ level, override, isolate: false });
	} else if (s.overflowIsolates == 0) {
		s.overflowEmbeddings += 1;
	}
}

function isolate(this ref s: ExplicitState, odd: boolean): void {
	const level: int32 = s.nextLevel(odd);
	if (s.hasRoomFor(level)) {
		s.validIsolates += 1;
		s.stack.push({ level, override: Override.Neutral, isolate: true });
	} else {
		s.overflowIsolates += 1;
	}
}

function endIsolate(this ref s: ExplicitState): void {
	if (s.overflowIsolates > 0) {
		s.overflowIsolates -= 1;
	} else if (s.validIsolates > 0) {
		s.overflowEmbeddings = 0;
		while (!s.top().isolate) { s.stack.pop(); }
		s.stack.pop();
		s.validIsolates -= 1;
	}
}

function endEmbedding(this ref s: ExplicitState): void {
	if (s.overflowIsolates > 0) { return; }
	if (s.overflowEmbeddings > 0) {
		s.overflowEmbeddings -= 1;
	} else if (!s.top().isolate && (s.stack.length as int32) >= 2) {
		s.stack.pop();
	}
}

function explicitStart(paragraph: int32): ExplicitState {
	return {
		stack: [{ level: paragraph, override: Override.Neutral, isolate: false }],
		overflowIsolates: 0,
		overflowEmbeddings: 0,
		validIsolates: 0,
	};
}

function explicitLevels(
	classes: Readonly<Span<BidiClass>>,
	matching: Readonly<Span<int32>>,
	paragraph: int32,
	ref levels: Vec<int32>,
	ref types: Vec<BidiClass>,
): void {
	const count: int32 = classes.length as int32;
	let state: ExplicitState = explicitStart(paragraph);
	for (let i = 0; i < count; i++) {
		const c: BidiClass = classes[i];
		if (c == BidiClass.PDI) { state.endIsolate(); }
		if (c == BidiClass.B) { state = explicitStart(paragraph); }
		levels.push(state.top().level);
		types.push(removedByX9(c) || c == BidiClass.B ? c : state.overridden(c));
		match (c) {
			BidiClass.RLE => { state.embed(true, Override.Neutral); },
			BidiClass.LRE => { state.embed(false, Override.Neutral); },
			BidiClass.RLO => { state.embed(true, Override.Right); },
			BidiClass.LRO => { state.embed(false, Override.Left); },
			BidiClass.RLI => { state.isolate(true); },
			BidiClass.LRI => { state.isolate(false); },
			BidiClass.FSI => {
				const end: int32 = matching[i] == NO_MATCH ? count : matching[i];
				state.isolate(firstStrong(classes, matching, i + 1, end) == BidiClass.R);
			},
			BidiClass.PDF => { state.endEmbedding(); },
			_ => {},
		};
	}
}

function lastStrongBefore(t: Readonly<Span<BidiClass>>, from: int32, sos: BidiClass): BidiClass {
	for (let j = from - 1; j >= 0; j--) {
		if (t[j] == BidiClass.L || t[j] == BidiClass.R || t[j] == BidiClass.AL) { return t[j]; }
	}
	return sos;
}

function applyW1(ref t: Vec<BidiClass>, sos: BidiClass): void {
	for (let i = 0; i < (t.length as int32); i++) {
		if (t[i] != BidiClass.NSM) { continue; }
		const previous: BidiClass = i == 0 ? sos : t[i - 1];
		t[i] = isolateInitiator(previous) || previous == BidiClass.PDI ? BidiClass.ON : previous;
	}
}

function applyW2(ref t: Vec<BidiClass>, sos: BidiClass): void {
	for (let i = 0; i < (t.length as int32); i++) {
		if (t[i] == BidiClass.EN && lastStrongBefore(t, i, sos) == BidiClass.AL) {
			t[i] = BidiClass.AN;
		}
	}
}

function applyW3(ref t: Vec<BidiClass>): void {
	for (let i = 0; i < (t.length as int32); i++) {
		if (t[i] == BidiClass.AL) { t[i] = BidiClass.R; }
	}
}

function applyW4(ref t: Vec<BidiClass>): void {
	for (let i = 1; i + 1 < (t.length as int32); i++) {
		const before: BidiClass = t[i - 1];
		if (before != t[i + 1]) { continue; }
		if ((before == BidiClass.EN && (t[i] == BidiClass.ES || t[i] == BidiClass.CS)) ||
			(before == BidiClass.AN && t[i] == BidiClass.CS)) {
			t[i] = before;
		}
	}
}

function applyW5(ref t: Vec<BidiClass>): void {
	const m: int32 = t.length as int32;
	let at: int32 = 0;
	while (at < m) {
		if (t[at] != BidiClass.ET) {
			at = at + 1;
			continue;
		}
		let end: int32 = at;
		while (end < m && t[end] == BidiClass.ET) { end = end + 1; }
		const beside: boolean = (at > 0 && t[at - 1] == BidiClass.EN) ||
			(end < m && t[end] == BidiClass.EN);
		if (beside) {
			for (let k = at; k < end; k++) { t[k] = BidiClass.EN; }
		}
		at = end;
	}
}

function applyW6(ref t: Vec<BidiClass>): void {
	for (let i = 0; i < (t.length as int32); i++) {
		if (t[i] == BidiClass.ES || t[i] == BidiClass.ET || t[i] == BidiClass.CS) {
			t[i] = BidiClass.ON;
		}
	}
}

function applyW7(ref t: Vec<BidiClass>, sos: BidiClass): void {
	for (let i = 0; i < (t.length as int32); i++) {
		if (t[i] == BidiClass.EN && lastStrongBefore(t, i, sos) == BidiClass.L) {
			t[i] = BidiClass.L;
		}
	}
}

function resolveWeak(ref t: Vec<BidiClass>, sos: BidiClass): void {
	applyW1(t, sos);
	applyW2(t, sos);
	applyW3(t);
	applyW4(t);
	applyW5(t);
	applyW6(t);
	applyW7(t, sos);
}

struct BracketPair {
	open: int32;
	close: int32;
}

function pairBrackets(
	t: Readonly<Span<BidiClass>>, codes: Readonly<Span<int32>>, ref pairs: Vec<BracketPair>,
): void {
	const m: int32 = t.length as int32;
	let opens: Vec<int32> = new Array(0);
	for (let i = 0; i < m; i++) {
		const code: int32 = codes[i];
		if (code == 0 || t[i] != BidiClass.ON) { continue; }
		if ((code & 1) == 1) {
			if ((opens.length as int32) == MAX_BRACKET_STACK) { break; }
			opens.push(i);
			continue;
		}
		for (let k = (opens.length as int32) - 1; k >= 0; k--) {
			if ((codes[opens[k]] >> 1) == (code >> 1)) {
				pairs.push({ open: opens[k], close: i });
				while ((opens.length as int32) > k) { opens.pop(); }
				break;
			}
		}
	}
	for (let a = 1; a < (pairs.length as int32); a++) {
		const held: BracketPair = pairs[a];
		let b: int32 = a - 1;
		while (b >= 0 && pairs[b].open > held.open) {
			pairs[b + 1] = pairs[b];
			b = b - 1;
		}
		pairs[b + 1] = held;
	}
}

function followNsm(
	ref t: Vec<BidiClass>, nsm: Readonly<Span<boolean>>, from: int32, to: BidiClass,
): void {
	let k: int32 = from + 1;
	while (k < (t.length as int32) && nsm[k]) {
		t[k] = to;
		k = k + 1;
	}
}

function strongOrNumber(c: BidiClass): boolean {
	return c == BidiClass.L || c == BidiClass.R || c == BidiClass.EN || c == BidiClass.AN;
}

function directionBefore(t: Readonly<Span<BidiClass>>, from: int32, sos: BidiClass): BidiClass {
	for (let k = from - 1; k >= 0; k--) {
		if (strongOrNumber(t[k])) { return strongDirection(t[k]); }
	}
	return sos;
}

function pairDirection(
	t: Readonly<Span<BidiClass>>, pair: BracketPair, embedding: BidiClass, sos: BidiClass,
): BidiClass | null {
	let foundOpposite: boolean = false;
	for (let k = pair.open + 1; k < pair.close; k++) {
		if (strongOrNumber(t[k])) {
			if (strongDirection(t[k]) == embedding) { return embedding; }
			foundOpposite = true;
		}
	}
	return foundOpposite ? directionBefore(t, pair.open, sos) : null;
}

function resolveBrackets(
	ref t: Vec<BidiClass>,
	codes: Readonly<Span<int32>>,
	nsm: Readonly<Span<boolean>>,
	level: int32,
	sos: BidiClass,
): void {
	let pairs: Vec<BracketPair> = new Array(0);
	pairBrackets(t, codes, pairs);
	const embedding: BidiClass = directionOfLevel(level);
	for (const pair of pairs) {
		const resolved = pairDirection(t, pair, embedding, sos);
		if (resolved != null) {
			t[pair.open] = resolved;
			t[pair.close] = resolved;
			followNsm(t, nsm, pair.open, resolved);
			followNsm(t, nsm, pair.close, resolved);
		}
	}
}

function resolveNeutrals(
	ref t: Vec<BidiClass>, level: int32, sos: BidiClass, eos: BidiClass,
): void {
	const m: int32 = t.length as int32;
	const embedding: BidiClass = directionOfLevel(level);
	let at: int32 = 0;
	while (at < m) {
		if (!neutralOrIsolate(t[at])) {
			at = at + 1;
			continue;
		}
		let end: int32 = at;
		while (end < m && neutralOrIsolate(t[end])) { end = end + 1; }
		const before: BidiClass = at == 0 ? sos : strongDirection(t[at - 1]);
		const after: BidiClass = end == m ? eos : strongDirection(t[end]);
		const resolved: BidiClass = before == after ? before : embedding;
		for (let k = at; k < end; k++) { t[k] = resolved; }
		at = end;
	}
}

function implicitLevel(c: BidiClass, level: int32): int32 {
	if ((level & 1) == 0) {
		if (c == BidiClass.R) { return level + 1; }
		if (c == BidiClass.AN || c == BidiClass.EN) { return level + 2; }
		return level;
	}
	if (c == BidiClass.L || c == BidiClass.EN || c == BidiClass.AN) { return level + 1; }
	return level;
}

function paragraphOf(
	classes: Readonly<Span<BidiClass>>,
	matching: Readonly<Span<int32>>,
	direction: TextDirection,
): int32 {
	return match (direction) {
		TextDirection.Ltr => 0,
		TextDirection.Rtl => 1,
		TextDirection.Auto =>
			firstStrong(classes, matching, 0, classes.length as int32) == BidiClass.R ? 1 : 0,
	};
}

export function paragraphLevel(
	classes: Readonly<Span<BidiClass>>, direction: TextDirection,
): int32 {
	let matching: Vec<int32> = new Array(0);
	if (direction == TextDirection.Auto) { matchIsolates(classes, matching); }
	return paragraphOf(classes, matching, direction);
}

struct LevelRun {
	start: int32;
	end: int32;
	following: int32;
	follows: boolean;
}

function levelRuns(
	kept: Readonly<Span<int32>>, explicit: Readonly<Span<int32>>, ref runOf: Vec<int32>,
): Vec<LevelRun> {
	let runs: Vec<LevelRun> = new Array(0);
	for (let k = 0; k < (kept.length as int32); k++) {
		if (k == 0 || explicit[kept[k]] != explicit[kept[k - 1]]) {
			runs.push({ start: k, end: k, following: NO_MATCH, follows: false });
		}
		const run: int32 = (runs.length as int32) - 1;
		runs[run].end = k + 1;
		runOf[kept[k]] = run;
	}
	return runs;
}

function joinIsolatedRuns(
	ref runs: Vec<LevelRun>,
	kept: Readonly<Span<int32>>,
	runOf: Readonly<Span<int32>>,
	classes: Readonly<Span<BidiClass>>,
	matching: Readonly<Span<int32>>,
): void {
	for (let r = 0; r < (runs.length as int32); r++) {
		const last: int32 = kept[runs[r].end - 1];
		if (!isolateInitiator(classes[last]) || matching[last] == NO_MATCH) { continue; }
		const target: int32 = runOf[matching[last]];
		if (kept[runs[target].start] != matching[last]) { continue; }
		runs[r].following = target;
		runs[target].follows = true;
	}
}

function sequenceFrom(
	first: int32, runs: Readonly<Span<LevelRun>>, kept: Readonly<Span<int32>>,
): Vec<int32> {
	let positions: Vec<int32> = new Array(0);
	let run: int32 = first;
	while (run != NO_MATCH) {
		for (let k = runs[run].start; k < runs[run].end; k++) { positions.push(kept[k]); }
		run = runs[run].following;
	}
	return positions;
}

function resolveSequence(
	positions: Readonly<Span<int32>>,
	types: Readonly<Span<BidiClass>>,
	brackets: Readonly<Span<int32>>,
	level: int32,
	sos: BidiClass,
	eos: BidiClass,
	ref levels: Vec<int32>,
): void {
	let t: Vec<BidiClass> = new Array(0);
	let nsm: Vec<boolean> = new Array(0);
	let codes: Vec<int32> = new Array(0);
	for (const p of positions) {
		t.push(types[p]);
		nsm.push(types[p] == BidiClass.NSM);
		codes.push(brackets.length > 0 ? brackets[p] : 0);
	}
	resolveWeak(t, sos);
	if (brackets.length > 0) { resolveBrackets(t, codes, nsm, level, sos); }
	resolveNeutrals(t, level, sos, eos);
	for (let k = 0; k < (positions.length as int32); k++) {
		levels[positions[k]] = implicitLevel(t[k], level);
	}
}

// A character X9 removes takes the level of the one before it, or the paragraph level when it
// comes first (UAX #9 section 5.2).
export function resolveLevels(
	classes: Readonly<Span<BidiClass>>,
	brackets: Readonly<Span<int32>>,
	direction: TextDirection,
	ref levels: Vec<int32>,
): int32 {
	const count: int32 = classes.length as int32;
	let matching: Vec<int32> = new Array(0);
	matchIsolates(classes, matching);
	const paragraph: int32 = paragraphOf(classes, matching, direction);
	let explicit: Vec<int32> = new Array(0);
	let types: Vec<BidiClass> = new Array(0);
	explicitLevels(classes, matching, paragraph, explicit, types);

	let kept: Vec<int32> = new Array(0);
	let runOf: Vec<int32> = new Array(0);
	for (let i = 0; i < count; i++) {
		if (!removedByX9(classes[i])) { kept.push(i); }
		runOf.push(NO_MATCH);
	}
	let runs: Vec<LevelRun> = levelRuns(kept, explicit, runOf);
	joinIsolatedRuns(runs, kept, runOf, classes, matching);

	let resolved: Vec<int32> = new Array(0);
	for (let i = 0; i < count; i++) { resolved.push(explicit[i]); }
	for (let r = 0; r < (runs.length as int32); r++) {
		if (runs[r].follows) { continue; }
		const positions: Vec<int32> = sequenceFrom(r, runs, kept);
		const level: int32 = explicit[positions[0]];
		const last: int32 = positions[(positions.length as int32) - 1];
		const start: int32 = runs[r].start;
		const end: int32 = runs[runOf[last]].end;
		const unmatched: boolean = isolateInitiator(classes[last]) && matching[last] == NO_MATCH;
		const before: int32 = start > 0 ? explicit[kept[start - 1]] : paragraph;
		const after: int32 =
			unmatched || end == (kept.length as int32) ? paragraph : explicit[kept[end]];
		const sos: BidiClass = directionOfLevel(Math.max(level, before));
		const eos: BidiClass = directionOfLevel(Math.max(level, after));
		resolveSequence(positions, types, brackets, level, sos, eos, resolved);
	}

	let carried: int32 = paragraph;
	for (let i = 0; i < count; i++) {
		carried = removedByX9(classes[i]) ? carried : resolved[i];
		levels.push(carried);
	}
	return paragraph;
}

// Characters X9 removes count as whitespace here (UAX #9 section 5.2).
export function resetLineEnds(
	classes: Readonly<Span<BidiClass>>,
	paragraph: int32,
	from: int32,
	to: int32,
	ref levels: Vec<int32>,
): void {
	let trailing: boolean = true;
	for (let i = to - 1; i >= from; i--) {
		const c: BidiClass = classes[i];
		if (c == BidiClass.B || c == BidiClass.S) {
			levels[i] = paragraph;
			trailing = true;
		} else if (c == BidiClass.WS || isolateInitiator(c) || c == BidiClass.PDI ||
			removedByX9(c)) {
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
