import { BidiClass, isolateInitiator } from "./classes";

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

export function resolveWeak(ref t: Vec<BidiClass>, sos: BidiClass): void {
	applyW1(t, sos);
	applyW2(t, sos);
	applyW3(t);
	applyW4(t);
	applyW5(t);
	applyW6(t);
	applyW7(t, sos);
}
