import {
	KB_BREAK_FLAG_DIRECTION,
	KB_BREAK_FLAG_PARAGRAPH_DIRECTION,
	KB_DIRECTION_DONT_KNOW,
	KB_DIRECTION_LTR,
	KB_DIRECTION_RTL,
} from "../shapeTables";
import { BREAK_STATE_FLAG_SAW_R_AFTER_L, KbBreakState, int16Of, doBreak } from "./state";

export const BIDI_NI: uint8 = 0;
export const BIDI_BN: uint8 = 1;
export const BIDI_L: uint8 = 2;
export const BIDI_R: uint8 = 3;
export const BIDI_NSM: uint8 = 4;
export const BIDI_AL: uint8 = 5;
export const BIDI_AN: uint8 = 6;
export const BIDI_EN: uint8 = 7;
export const BIDI_ES: uint8 = 8;
export const BIDI_ET: uint8 = 9;
export const BIDI_CS: uint8 = 10;

export const SET_ET_ES_CS: uint32 = (1 << 9) | (1 << 8) | (1 << 10);
export const SET_NI_ET_ES_CS: uint32 = 1 | (1 << 9) | (1 << 8) | (1 << 10);
export const SET_R_AN_EN: uint32 = (1 << 3) | (1 << 6) | (1 << 7);

export function inSet(value: uint8, set: uint32): boolean {
	return (((1 as uint32) << (value as uint32)) & set) != 0;
}

export function startParagraph(this ref state: KbBreakState): void {
	const direction = state.userParagraphDirection;
	let startOfTextClass: uint8 = BIDI_NI;
	let flags: uint32 = 0;
	match (direction) {
		KB_DIRECTION_LTR => {
			startOfTextClass = BIDI_L;
		},
		KB_DIRECTION_RTL => {
			flags = BREAK_STATE_FLAG_SAW_R_AFTER_L;
			startOfTextClass = BIDI_R;
		},
		_ => {
		},
	};
	state.paragraphDirection = (direction & 0xFF) as uint32;
	state.bidirectionalClass1 = startOfTextClass;
	state.flags = flags;
}

export function flushDirection(
	this ref state: KbBreakState,
	ref lastDirection: uint8,
	bidirectionalClass: uint8,
	positionOffset: int32,
): void {
	let breakFlags: uint32 = 0;
	let direction: uint32 = KB_DIRECTION_DONT_KNOW;
	match (bidirectionalClass) {
		BIDI_L => {
			breakFlags = KB_BREAK_FLAG_DIRECTION | KB_BREAK_FLAG_PARAGRAPH_DIRECTION;
			direction = KB_DIRECTION_LTR;
		},
		BIDI_R => {
			breakFlags = KB_BREAK_FLAG_DIRECTION | KB_BREAK_FLAG_PARAGRAPH_DIRECTION;
			direction = KB_DIRECTION_RTL;
		},
		BIDI_AN | BIDI_EN => {
			breakFlags = KB_BREAK_FLAG_DIRECTION;
			direction = KB_DIRECTION_LTR;
		},
		BIDI_NI => {
			breakFlags = KB_BREAK_FLAG_DIRECTION;
		},
		_ => {
		},
	};
	if (
		(breakFlags & KB_BREAK_FLAG_DIRECTION) != 0 &&
		direction != (lastDirection as uint32)
	) {
		lastDirection = direction as uint8;
		state.doBreak(positionOffset, KB_BREAK_FLAG_DIRECTION, direction, 0, 0);
	}
	if (
		(breakFlags & KB_BREAK_FLAG_PARAGRAPH_DIRECTION) != 0 &&
		state.paragraphDirection == 0
	) {
		const startOfParagraphOffset = int16Of(
			state.paragraphStartPosition - state.currentPosition,
		);
		state.doBreak(
			startOfParagraphOffset,
			KB_BREAK_FLAG_PARAGRAPH_DIRECTION,
			0,
			direction,
			0,
		);
		state.paragraphDirection = (direction & 0xFF) as uint32;
	}
}
