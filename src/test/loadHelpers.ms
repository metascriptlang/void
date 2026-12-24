import { LoadEntry } from "../loader/load";

// A local file is read on the pool, so its entry settles later, as a fetched one does.
export async function settled(entry: LoadEntry): Promise<void> {
	try { await entry.loaded; } catch (e) {}
}

// Pending for ever: whoever awaits it keeps the loader's own timer armed.
export class Stalled extends LoadEntry {
	constructor() { super("stalled"); this.holders = 1; }
	letGo(): void { this.holders = 0; }
}

export function pass(ms: float64): void {
	const until = performance.now() + ms;
	while (performance.now() < until) {}
}
