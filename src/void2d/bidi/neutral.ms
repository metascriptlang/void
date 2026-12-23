import { BidiClass, directionOfLevel } from "./classes";

export const MAX_BRACKET_STACK: int32 = 63;

function neutralOrIsolate(c: BidiClass): boolean {
	return c == BidiClass.B || c == BidiClass.S || c == BidiClass.WS || c == BidiClass.ON ||
		c == BidiClass.FSI || c == BidiClass.LRI || c == BidiClass.RLI || c == BidiClass.PDI;
}

function strongDirection(c: BidiClass): BidiClass {
	return c == BidiClass.L ? BidiClass.L : BidiClass.R;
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

export function resolveBrackets(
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

export function resolveNeutrals(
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
