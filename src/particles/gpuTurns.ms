// The order a frame's particle dispatches are recorded in. Each names the systems it touches, and
// stands one turn after the last dispatch that touched any of them; recorded turn by turn, the
// dispatches of a turn share no buffer, so the GPU runs them side by side (Niagara groups its
// emitters' dispatches so, FNiagaraGpuDispatchGroup). In the order the systems step, 64 of them
// waited for each other: 7.8 ms against 2.0
// (~/metascript/.wt/traces/void-particles/many-systems.md).

// Dispatch `part` of a work, in turn `turn`.
export struct GpuTurn {
	turn: int32;
	work: int32;
	part: int32;
}

export struct GpuTurns<T> {
	works: Vec<T>;
	entries: Vec<GpuTurn>;
	// By system, the last turn that touched it.
	last: Vec<int32>;
	turns: int32;
}

// Works and the order their dispatches are recorded in.
export struct GpuOrdered<T> {
	works: Vec<T>;
	order: Vec<GpuTurn>;
}

// Adds a work of `parts` dispatches one after the other, each touching `system` and, unless it is
// negative, `other`.
export function add<T>(
	this ref t: GpuTurns<T>, work: T, parts: int32, system: int32, other: int32 = -1,
): void {
	const most: int32 = Math.max(system, other) as int32;
	while ((t.last.length as int32) <= most) { t.last.push(0); }
	let turn: int32 = Math.max(t.last[system], other < 0 ? 0 : t.last[other]) as int32;
	for (let part = 0; part < parts; part++) {
		turn = turn + 1;
		t.entries.push({ turn, work: t.works.length as int32, part });
	}
	t.last[system] = turn;
	if (other >= 0) { t.last[other] = turn; }
	t.turns = Math.max(t.turns, turn) as int32;
	t.works.push(work);
}

export function isEmpty<T>(this t: GpuTurns<T>): boolean { return t.works.length == 0; }

// Takes every work out, its dispatches turn by turn and a turn's in the order they were added.
export function taken<T>(this ref t: GpuTurns<T>): GpuOrdered<T> {
	let starts: Vec<int32> = new Array(t.turns + 2);
	for (let i = 0; i < starts.length; i++) { starts[i] = 0; }
	for (const e of t.entries) { starts[e.turn + 1] += 1; }
	for (let i = 1; i < starts.length; i++) { starts[i] += starts[i - 1]; }
	let order: Vec<GpuTurn> = new Array(t.entries.length);
	for (const e of t.entries) {
		order[starts[e.turn]] = e;
		starts[e.turn] += 1;
	}
	let works: Vec<T> = move t.works;
	t.works = [];
	t.entries.length = 0;
	t.last.length = 0;
	t.turns = 0;
	return { works: move works, order: move order };
}
