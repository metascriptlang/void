import {
	KB_BREAK_FLAG_DIRECTION,
	KB_BREAK_FLAG_GRAPHEME,
	KB_BREAK_FLAG_PARAGRAPH_DIRECTION,
	KB_BREAK_FLAG_SCRIPT,
} from "../shapeTables";

export const BREAK_STATE_FLAG_STARTED: uint32 = 1;
export const BREAK_STATE_FLAG_END: uint32 = 2;
export const BREAK_STATE_FLAG_SAW_R_AFTER_L: uint32 = 8;
export const BREAK_STATE_FLAG_SAW_AL_AFTER_LR: uint32 = 0x10;
export const BREAK_STATE_FLAG_LAST_WAS_BRACKET: uint32 = 0x20;

export const FLUSH_SCRIPT: uint32 = 1;
export const FLUSH_DIRECTION_2: uint32 = 2;
export const FLUSH_DIRECTION_1: uint32 = 4;
export const FLUSH_DIRECTION_PARAGRAPH: uint32 = 8;

const BREAK_CAPACITY: uint32 = 8;
export const BRACKET_CAPACITY: uint32 = 64;

export struct KbBreak {
	position: int32;
	flags: uint32;
	direction: uint32;
	paragraphDirection: uint32;
	script: uint32;
}

export struct KbBracket {
	codepoint: uint32;
	position: uint32;
	direction: uint8;
	script: uint8;
}

export struct KbBreakState {
	breaks: KbBreak[8];
	breakCount: uint32;
	paragraphDirection: uint32;
	userParagraphDirection: uint32;
	currentPosition: uint32;
	paragraphStartPosition: uint32;
	lastScriptBreakPosition: uint32;
	lastDirectionBreakPosition: uint32;
	lastScriptBreakScript: uint8;
	lastDirectionBreakDirection: uint8;
	scriptPositionOffset: int32;
	scriptCount: uint32;
	scriptSet: uint8[23];
	brackets: KbBracket[64];
	bracketCount: uint32;
	flags: uint32;
	flagState: uint32;
	positionOffset2: int32;
	positionOffset3: int32;
	wordBreakHistory: uint32;
	wordBreaks: uint16;
	wordUnbreaks: uint16;
	wordBreak2PositionOffset: int32;
	lineBreaks: uint64;
	lineUnbreaksAsync: uint64;
	lineUnbreaks: uint64;
	lineBreakHistory: uint32;
	lineBreak2PositionOffset: int32;
	lineBreak3PositionOffset: int32;
	lastDirection: uint8;
	bidirectionalClass2: uint8;
	bidirectionalClass1: uint8;
	bidirectional1PositionOffset: int32;
	bidirectional2PositionOffset: int32;
	japaneseLineBreakStyle: uint8;
	configFlags: uint32;
	graphemeBreakState: uint8;
	lastLineBreakClass: uint8;
	lastWordBreakClass: uint8;
	lastWordBreakClassIncludingIgnored: uint8;
}

export struct Pending {
	flagState: uint32;
	flushFlags: uint32;
	hardLineBreak: boolean;
	scriptCount: uint32;
	positionOffset2: int32;
	positionOffset3: int32;
	lineBreak2PositionOffset: int32;
	lineBreak3PositionOffset: int32;
	endOfText: boolean;
	startOfText: boolean;
}

export function wrapInt16(value: int32): int32 {
	return ((value + 32768) & 0xFFFF) - 32768;
}

export function int16Of(value: uint32): int32 {
	return wrapInt16((value & 0xFFFF) as int32);
}

export function int32Of(value: uint32): int32 {
	return ((value as int64) - (((value >> 31) as int64) << 32)) as int32;
}

export function graphemeFlags(position: uint32): uint32 {
	return KB_BREAK_FLAG_GRAPHEME << (8 * position);
}

export function doBreak(
	this ref state: KbBreakState,
	position: int32,
	flags: uint32,
	direction: uint32,
	paragraphDirection: uint32,
	script: uint32,
): void {
	const breakPosition: uint32 = state.currentPosition + (position as uint32);
	if (flags == 0 || breakPosition > state.currentPosition) {
		return;
	}
	let found: KbBreak = {
		position: int32Of(breakPosition),
		flags: flags,
		direction: direction,
		paragraphDirection: paragraphDirection,
		script: script,
	};
	if ((flags & KB_BREAK_FLAG_SCRIPT) != 0 && state.lastScriptBreakScript != 0) {
		const lastPosition = state.lastScriptBreakPosition;
		const lastScript = state.lastScriptBreakScript;
		let index = state.bracketCount as int32;
		while (index != 0) {
			if (state.brackets[index - 1].position >= breakPosition) {
				state.brackets[index - 1].script = script as uint8;
			} else if (state.brackets[index - 1].position >= lastPosition) {
				state.brackets[index - 1].script = lastScript;
			} else {
				break;
			}
			index--;
		}
		state.lastScriptBreakPosition = breakPosition;
		state.lastScriptBreakScript = script as uint8;
	}
	if (
		(flags & KB_BREAK_FLAG_DIRECTION) != 0 &&
		state.lastDirectionBreakDirection != 0
	) {
		const lastPosition = state.lastDirectionBreakPosition;
		const lastDirection = state.lastDirectionBreakDirection;
		let index = state.bracketCount as int32;
		while (index != 0) {
			if (state.brackets[index - 1].position >= breakPosition) {
				state.brackets[index - 1].direction = direction as uint8;
			} else if (state.brackets[index - 1].position >= lastPosition) {
				state.brackets[index - 1].direction = lastDirection;
			} else {
				break;
			}
			index--;
		}
		state.lastDirectionBreakPosition = breakPosition;
		state.lastDirectionBreakDirection = direction as uint8;
	}
	let matched = false;
	for (let i: int32 = 0; i < (state.breakCount as int32); i++) {
		if (state.breaks[i].position == found.position) {
			state.breaks[i].flags |= found.flags;
			if ((found.flags & KB_BREAK_FLAG_DIRECTION) != 0) {
				state.breaks[i].direction = found.direction;
			}
			if ((found.flags & KB_BREAK_FLAG_PARAGRAPH_DIRECTION) != 0) {
				state.breaks[i].paragraphDirection = found.paragraphDirection;
			}
			if ((found.flags & KB_BREAK_FLAG_SCRIPT) != 0) {
				state.breaks[i].script = found.script;
			}
			matched = true;
			break;
		} else if (state.breaks[i].position < found.position) {
			const swap = state.breaks[i];
			state.breaks[i] = found;
			found = swap;
		} else if (
			(found.flags & KB_BREAK_FLAG_PARAGRAPH_DIRECTION) != 0 &&
			(state.breaks[i].flags & KB_BREAK_FLAG_DIRECTION) != 0 &&
			state.breaks[i].direction == 0
		) {
			state.breaks[i].direction = found.paragraphDirection;
		}
	}
	if (state.breakCount >= BREAK_CAPACITY) {
		throw new Error(
			"kb break buffer is full: the caller must drain kbBreakNext after each codepoint",
		);
	}
	state.breaks[state.breakCount as int32] = found;
	if (!matched) {
		state.breakCount += 1;
	}
}
