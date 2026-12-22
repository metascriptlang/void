import { GpuOrdered, GpuTurns, add, isEmpty, taken } from "../particles/gpuTurns";

function said(ref turns: GpuTurns<string>): string {
	const now: GpuOrdered<string> = turns.taken();
	let line = "";
	let turn: int32 = 0;
	for (const e of now.order) {
		if (e.turn != turn) { line += "| "; }
		turn = e.turn;
		line += `${now.works[e.work]}${e.part} `;
	}
	return line.trimEnd();
}

test "works on systems of their own run side by side, a system's own one after the other" {
	let turns: GpuTurns<string> = { works: [], entries: [], last: [], turns: 0 };
	turns.add("a", 3, 0);
	turns.add("b", 2, 4);
	turns.add("A", 1, 0);
	assert !turns.isEmpty();
	assert said(turns) == "| a0 b0 | a1 b1 | a2 | A0";
	assert turns.isEmpty() && said(turns) == "";
}

test "a work between two systems waits for both and holds both back" {
	let turns: GpuTurns<string> = { works: [], entries: [], last: [], turns: 0 };
	turns.add("parent", 2, 0);
	turns.add("hand", 1, 0, 1);
	turns.add("child", 2, 1);
	turns.add("other", 1, 2);
	turns.add("again", 1, 0);
	assert said(turns) == "| parent0 other0 | parent1 | hand0 | child0 again0 | child1";
}
