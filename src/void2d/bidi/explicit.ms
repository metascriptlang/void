import { TextDirection } from "../textDirection";
import { BidiClass, removedByX9, isolateInitiator } from "./classes";

export const MAX_DEPTH: int32 = 125;
export const NO_MATCH: int32 = -1;

export function matchIsolates(classes: Readonly<Span<BidiClass>>, ref matching: Vec<int32>): void {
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

export function explicitLevels(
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

export function paragraphOf(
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
