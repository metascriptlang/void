import { TextDirection } from "../textDirection";
import { BidiClass, removedByX9, isolateInitiator, directionOfLevel } from "./classes";
import { NO_MATCH, matchIsolates, paragraphOf, explicitLevels } from "./explicit";
import { resolveBrackets, resolveNeutrals } from "./neutral";
import { resolveWeak } from "./weak";

function implicitLevel(c: BidiClass, level: int32): int32 {
	if ((level & 1) == 0) {
		if (c == BidiClass.R) { return level + 1; }
		if (c == BidiClass.AN || c == BidiClass.EN) { return level + 2; }
		return level;
	}
	if (c == BidiClass.L || c == BidiClass.EN || c == BidiClass.AN) { return level + 1; }
	return level;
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
