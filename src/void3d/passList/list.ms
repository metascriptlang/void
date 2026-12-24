import { Phase } from "../material";

// First-seen numbers for 64-bit keys: an open-addressing table, cleared for each sort.
export struct Ranks {
	keys: Vec<uint64>;
	numbers: Vec<int32>;
	mask: int32;
	count: int32;
}

// `bins[i]` is the cull row's bin of `indices[i]` when collectVisibleCulled filled the list, so
// the walks after it never read the row again; -1 otherwise.
export struct PassList {
	phase: Phase;
	indices: Vec<int32>;
	bins: Vec<int32>;
	depths: Vec<float32>;
	layers: Vec<int32>;
	orders: Vec<int32>;
	count: int32;
	highs: Vec<uint64>;
	lows: Vec<uint64>;
	tails: Vec<uint64>;
	ends: Vec<uint64>;
	positions: Vec<int32>;
	spare: Vec<int32>;
	spareDepths: Vec<float32>;
	pipelines: Ranks;
	textures: Ranks;
	binCounts: Vec<int32>;
	binGroups: Vec<int32>;
	groupEnds: Vec<int32>;
}

// Items of a list, in its order: what a preset draws of it in a pass of their own.
export interface ListPart {
	order: Vec<int32>;
	bins: Vec<int32>;
}

function noRanks(): Ranks {
	return { keys: [], numbers: [], mask: 0, count: 0 };
}

export function forPhase(this typeof PassList, phase: Phase): PassList {
	return {
		phase: phase, indices: [], bins: [], depths: [], layers: [], orders: [], count: 0,
		highs: [], lows: [], tails: [], ends: [], positions: [], spare: [], spareDepths: [],
		pipelines: noRanks(), textures: noRanks(), binCounts: [], binGroups: [], groupEnds: [],
	};
}

export function reserve(ref list: PassList, length: int32): void {
	while ((list.indices.length as int32) < length) { list.indices.push(0); }
	while ((list.bins.length as int32) < length) { list.bins.push(-1); }
	while ((list.depths.length as int32) < length) { list.depths.push(0.0); }
	while ((list.layers.length as int32) < length) { list.layers.push(0); }
	while ((list.orders.length as int32) < length) { list.orders.push(0); }
	while ((list.highs.length as int32) < length) { list.highs.push(0); }
	while ((list.lows.length as int32) < length) { list.lows.push(0); }
	while ((list.tails.length as int32) < length) { list.tails.push(0); }
	while ((list.ends.length as int32) < length) { list.ends.push(0); }
	while ((list.positions.length as int32) < length) { list.positions.push(0); }
	while ((list.spare.length as int32) < length) { list.spare.push(0); }
	while ((list.spareDepths.length as int32) < length) { list.spareDepths.push(0.0); }
}
