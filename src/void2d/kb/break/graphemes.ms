import { KB_GRAPHEME_BREAK_TRANSITION } from "../breakTables";
import { KbBreakState, Pending, graphemeFlags } from "./state";

const GRAPHEME_STATE_COUNT: int32 = 13;
const GRAPHEME_STATE_B0: uint8 = 14;
const GRAPHEME_STATE_B01: uint8 = 15;
const GRAPHEME_STATE_B1: uint8 = 16;
const GRAPHEME_STATE_LAST: uint8 = 28;

export function graphemeStage(
	this ref state: KbBreakState,
	ref pending: Pending,
	graphemeBreakClass: uint8,
): void {
	if (pending.endOfText && !pending.startOfText) {
		pending.flagState |= graphemeFlags(1);
		state.graphemeBreakState = 0;
		return;
	}

	const row = (graphemeBreakClass as int32) * GRAPHEME_STATE_COUNT;
	let next = KB_GRAPHEME_BREAK_TRANSITION[row + (state.graphemeBreakState as int32)];
	match (next) {
		GRAPHEME_STATE_B01 => {
			pending.flagState |= graphemeFlags(1) | graphemeFlags(0);
			next = 0;
		},
		GRAPHEME_STATE_B0 => {
			pending.flagState |= graphemeFlags(0);
			next = 0;
		},
		_ => {
			if (next >= GRAPHEME_STATE_B1 && next <= GRAPHEME_STATE_LAST) {
				pending.flagState |= graphemeFlags(1);
				next -= GRAPHEME_STATE_B1;
			}
		},
	};
	state.graphemeBreakState = next;
}
