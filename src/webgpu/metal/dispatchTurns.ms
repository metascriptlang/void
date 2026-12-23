// The last dispatches that read and wrote a resource, numbered from 1.
export struct DispatchTurns {
	read: int64;
	wrote: int64;
}

// The next dispatch's number, and the last one everything after it waits for.
let dispatchTurn: int64 = 1;
let settledTurn: int64 = 0;

@inline export function meets(this ref turns: DispatchTurns, writes: boolean): boolean {
	const met = turns.wrote > settledTurn && turns.wrote < dispatchTurn ||
		writes && turns.read > settledTurn && turns.read < dispatchTurn;
	if (writes) { turns.wrote = dispatchTurn; } else { turns.read = dispatchTurn; }
	return met;
}

@inline export function settleTurns(): void { settledTurn = dispatchTurn - 1; }

@inline export function nextTurn(): void { dispatchTurn += 1; }
