import {
	KB_BREAK_FLAG_DIRECTION,
	KB_BREAK_FLAG_PARAGRAPH_DIRECTION,
	KB_DIRECTION_DONT_KNOW,
	KB_DIRECTION_LTR,
	KB_DIRECTION_RTL,
} from "../shapeTables";
import {
	BREAK_STATE_FLAG_SAW_AL_AFTER_LR,
	BREAK_STATE_FLAG_SAW_R_AFTER_L,
	KbBreakState,
	Pending,
	doBreak,
	int16Of,
	wrapInt16,
} from "./state";

const BIDI_NI: uint8 = 0;
const BIDI_BN: uint8 = 1;
const BIDI_L: uint8 = 2;
const BIDI_R: uint8 = 3;
const BIDI_NSM: uint8 = 4;
const BIDI_AL: uint8 = 5;
const BIDI_AN: uint8 = 6;
const BIDI_EN: uint8 = 7;
const BIDI_ES: uint8 = 8;
const BIDI_ET: uint8 = 9;
const BIDI_CS: uint8 = 10;

const SET_ET_ES_CS: uint32 = (1 << 9) | (1 << 8) | (1 << 10);
const SET_NI_ET_ES_CS: uint32 = 1 | (1 << 9) | (1 << 8) | (1 << 10);
const SET_R_AN_EN: uint32 = (1 << 3) | (1 << 6) | (1 << 7);

function inSet(value: uint8, set: uint32): boolean {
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
		direction != (state.lastDirection as uint32)
	) {
		state.lastDirection = direction as uint8;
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

function resolveNumber(this state: KbBreakState, ref pending: Pending): void {
	if (
		state.bidirectionalClass2 == BIDI_EN &&
		(pending.bidirectional1 == BIDI_ES || pending.bidirectional1 == BIDI_CS)
	) {
		pending.bidirectional1 = BIDI_EN;
	}
	if (
		state.paragraphDirection != 0 &&
		(pending.flags & BREAK_STATE_FLAG_SAW_R_AFTER_L) == 0
	) {
		pending.bidirectionalClass = BIDI_L;
	}
}

function resolveClass(this state: KbBreakState, ref pending: Pending): boolean {
	let treatAsAn = false;
	match (pending.bidirectionalClass) {
		BIDI_NSM => {
			pending.bidirectionalClass = pending.bidirectional1;
		},
		BIDI_L => {
			pending.flags &= ~(BREAK_STATE_FLAG_SAW_R_AFTER_L | BREAK_STATE_FLAG_SAW_AL_AFTER_LR);
		},
		BIDI_R => {
			pending.flags |= BREAK_STATE_FLAG_SAW_R_AFTER_L;
			pending.flags &= ~BREAK_STATE_FLAG_SAW_AL_AFTER_LR;
		},
		BIDI_AL => {
			pending.flags |= BREAK_STATE_FLAG_SAW_AL_AFTER_LR | BREAK_STATE_FLAG_SAW_R_AFTER_L;
			pending.bidirectionalClass = BIDI_R;
		},
		BIDI_EN => {
			if ((pending.flags & BREAK_STATE_FLAG_SAW_AL_AFTER_LR) != 0) {
				pending.bidirectionalClass = BIDI_AN;
				treatAsAn = true;
			} else {
				state.resolveNumber(pending);
			}
		},
		BIDI_AN => {
			treatAsAn = true;
		},
		BIDI_ET => {
			if (pending.bidirectional1 == BIDI_EN) {
				pending.bidirectionalClass = BIDI_EN;
			}
		},
		_ => {
		},
	};
	return treatAsAn;
}

function neutralBetween(this state: KbBreakState, next: uint8): uint8 {
	const previous = state.bidirectionalClass2;
	if (
		(previous == BIDI_R || next == BIDI_R) &&
		inSet(previous, SET_R_AN_EN) &&
		inSet(next, SET_R_AN_EN)
	) {
		return BIDI_R;
	}
	if (previous == BIDI_L && next == BIDI_L) {
		return BIDI_L;
	}
	return match (state.paragraphDirection) {
		KB_DIRECTION_LTR => BIDI_L,
		KB_DIRECTION_RTL => BIDI_R,
		_ => BIDI_NI,
	};
}

export function directionStage(
	this ref state: KbBreakState,
	ref pending: Pending,
	positionIncrement: uint32,
): void {
	if (pending.endOfText) {
		pending.bidirectionalClass = BIDI_NI;
	}
	let skipDirection = pending.bidirectionalClass == BIDI_BN;
	if (!skipDirection) {
		const treatAsAn = state.resolveClass(pending);
		if (
			treatAsAn &&
			state.bidirectionalClass2 == BIDI_AN &&
			pending.bidirectional1 == BIDI_CS
		) {
			pending.bidirectional1 = BIDI_AN;
		}
		if (inSet(pending.bidirectional1, SET_ET_ES_CS)) {
			pending.bidirectional1 = BIDI_NI;
		}
		if (pending.bidirectional1 == BIDI_NI) {
			if (!pending.hardLineBreak && inSet(pending.bidirectionalClass, SET_NI_ET_ES_CS)) {
				skipDirection = true;
			} else {
				pending.bidirectional1 = state.neutralBetween(pending.bidirectionalClass);
			}
		}
	}

	if (skipDirection) {
		state.bidirectional1PositionOffset = wrapInt16(
			state.bidirectional1PositionOffset - int16Of(positionIncrement),
		);
	} else {
		pending.flushDirections = true;
	}
}

export function startNextParagraph(this ref state: KbBreakState, ref pending: Pending): void {
	pending.bidirectional1 = BIDI_NI;
	state.lastDirection = 0;
	state.paragraphStartPosition = state.currentPosition + 1;
	state.startParagraph();
	if (state.userParagraphDirection == KB_DIRECTION_DONT_KNOW) {
		state.doBreak(
			1,
			KB_BREAK_FLAG_PARAGRAPH_DIRECTION,
			0,
			KB_DIRECTION_DONT_KNOW,
			0,
		);
	}
}
