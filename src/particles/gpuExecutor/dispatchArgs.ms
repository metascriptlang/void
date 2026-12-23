import { Counter } from "../stepBindings";
import { SimParams, Word } from "../simBlocks";
import { access, atomicLoad, atomicStore, binding, max, min, vec2i, vec2u } from "../../shader/std";
import { SimInput } from "./cells";
import {
	COUNT_ALIVE, COUNT_BIRTHS, COUNT_DEAD, COUNT_DEAD_SNAPSHOT, COUNT_EVENTS, COUNT_REACH,
} from "./counters";

// The args buffer: the update's three dispatch words, then the dispatches over the alive list the
// step wrote, one group per 64 particles and one per SORT_BLOCK, at least one of each so an emptied
// system still writes its draw's count, then the dispatches over its events and its births.
export const ALIVE_ARGS_OFFSET: int64 = 12;
export const SORT_ARGS_OFFSET: int64 = 24;
export const SORT_BLOCK: int32 = 1024;
const ALIVE_WORD: int32 = 3;
const SORT_WORD: int32 = 6;
export const EVENT_ARGS_OFFSET: int64 = 36;
export const BIRTH_ARGS_OFFSET: int64 = 48;
const EVENT_WORD: int32 = 9;
const BIRTH_WORD: int32 = 12;
export const ARGS_WORDS: int32 = 15;

export struct ArgsBindings {
	@binding(0) params: SimParams;
	@binding(3) @access(read_write) counters: Counter[];
	@binding(6) @access(read_write) args: Word[];
}

export struct FinishBindings {
	@binding(3) @access(read_write) counters: Counter[];
	@binding(6) @access(read_write) args: Word[];
}

// The dispatch over the children asked of this system since its last step.
export function simBirthArgsCs(input: SimInput, b: ArgsBindings): void {
	if (input.id.x != 0) { return; }
	const asked = atomicLoad(b.counters[COUNT_BIRTHS].v);
	b.args[BIRTH_WORD].v = (min(asked, vec2u(vec2i(b.params.counts.y as int32, 0)).x) + 63) / 64;
}

// How far the update walks. A fresh dead stack gives out slot 0 first and no birth reaches below
// the stack's lowest height, so the slots never held are the last ones, as many as that height.
export function simArgsCs(input: SimInput, b: ArgsBindings): void {
	if (input.id.x != 0) { return; }
	const free = atomicLoad(b.counters[COUNT_DEAD].v);
	const before = atomicLoad(b.counters[COUNT_REACH].v);
	const reach = max(before, vec2u(vec2i(b.params.counts.y as int32, 0)).x - free);
	atomicStore(b.counters[COUNT_REACH].v, reach);
	b.args[0].v = (reach + 63) / 64;
	b.args[1].v = 1;
	b.args[2].v = 1;
	atomicStore(b.counters[COUNT_ALIVE].v, 0);
	atomicStore(b.counters[COUNT_EVENTS].v, 0);
	atomicStore(b.counters[COUNT_BIRTHS].v, 0);
}

export function simFinishCs(input: SimInput, b: FinishBindings): void {
	if (input.id.x != 0) { return; }
	const dead = atomicLoad(b.counters[COUNT_DEAD].v);
	atomicStore(b.counters[COUNT_DEAD_SNAPSHOT].v, dead);
	const written = atomicLoad(b.counters[COUNT_ALIVE].v);
	b.args[ALIVE_WORD].v = max(1, (written + 63) / 64);
	b.args[SORT_WORD].v = max(1, (written + 1023) / 1024);
	const events = atomicLoad(b.counters[COUNT_EVENTS].v);
	b.args[EVENT_WORD].v = (events + 63) / 64;
}
