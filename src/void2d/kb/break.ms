import { KB_LINE_BREAK_CLASS_SOT } from "./breakTables";
import { KB_BREAK_FLAG_PARAGRAPH_DIRECTION, KB_DIRECTION_COUNT } from "./shapeTables";
import {
	kbBidirectionalClass,
	kbGraphemeBreakClass,
	kbLineBreakClass,
	kbUnicodeFlags,
	kbWordBreakClass,
} from "./unicode";
import {
	BREAK_STATE_FLAG_END,
	BREAK_STATE_FLAG_STARTED,
	KbBreak,
	KbBreakState,
	Pending,
	doBreak,
	int16Of,
	int32Of,
	wrapInt16,
} from "./break/state";
import {
	directionStage,
	flushDirection,
	startNextParagraph,
	startParagraph,
} from "./break/directions";
import { graphemeStage } from "./break/graphemes";
import { lineBreakStage } from "./break/lineBreaks";
import { bracketStage, codepointScripts, flushScript, scriptStage } from "./break/scripts";
import { wordStage } from "./break/words";
export { KbBreak, KbBracket, KbBreakState } from "./break/state";
export { KB_JAPANESE_LINE_BREAK_STYLE_NORMAL } from "./break/lineBreaks";

const OUT_OF_RANGE_OFFSET: int32 = -100;

function emptyBreak(): KbBreak {
	return {
		position: 0,
		flags: 0,
		direction: 0,
		paragraphDirection: 0,
		script: 0,
	};
}

function flushFlagState(this ref state: KbBreakState, pending: Pending, increment: uint32): void {
	const flagState = pending.flagState;
	state.doBreak(pending.positionOffset3, (flagState >> 24) & 0xFF, 0, 0, 0);
	if (pending.endOfText) {
		state.doBreak(pending.positionOffset2, (flagState >> 16) & 0xFF, 0, 0, 0);
		state.doBreak(0, (flagState >> 8) & 0xFF, 0, 0, 0);
		state.doBreak(int32Of(increment), flagState & 0xFF, 0, 0, 0);
	}
	state.flagState = flagState;
}

function addCodepoint(
	this ref state: KbBreakState,
	codepoint: uint32,
	positionIncrement: uint32,
	maybeEndOfText: boolean,
): void {
	const increment = int16Of(positionIncrement);
	const breakScript = state.scriptSet[0] as uint32;
	const bidirectional1PositionOffset = state.bidirectional1PositionOffset;
	let scripts = codepointScripts(codepoint);
	let pending: Pending = {
		endOfText: codepoint == 3 && maybeEndOfText,
		startOfText: (state.flags & BREAK_STATE_FLAG_STARTED) == 0,
		flags: state.flags,
		flagState: state.flagState << 8,
		flushScript: false,
		flushDirections: false,
		hardLineBreak: false,
		scriptCount: state.scriptCount,
		bidirectionalClass: kbBidirectionalClass(codepoint),
		bidirectional1: state.bidirectionalClass1,
		positionOffset2: state.positionOffset2,
		positionOffset3: state.positionOffset3,
		lineBreak2PositionOffset: state.lineBreak2PositionOffset,
		lineBreak3PositionOffset: state.lineBreak3PositionOffset,
	};

	state.bracketStage(pending, scripts, codepoint, kbUnicodeFlags(codepoint));
	state.lineBreakStage(
		pending,
		kbLineBreakClass(codepoint),
		pending.startOfText ? KB_LINE_BREAK_CLASS_SOT : state.lastLineBreakClass,
	);
	state.scriptStage(pending, scripts);
	state.directionStage(pending, positionIncrement);
	state.graphemeStage(pending, kbGraphemeBreakClass(codepoint));
	state.wordStage(pending, kbWordBreakClass(codepoint));

	if (pending.flushScript) {
		state.flushScript(pending, breakScript, positionIncrement);
	}
	if (pending.flushDirections) {
		state.flushDirection(pending.bidirectional1, bidirectional1PositionOffset);
	}
	if (pending.hardLineBreak) {
		state.startNextParagraph(pending);
	}
	state.scriptPositionOffset = wrapInt16(state.scriptPositionOffset - increment);
	state.scriptCount = pending.scriptCount;

	state.flushFlagState(pending, positionIncrement);
	state.flags = pending.flags | BREAK_STATE_FLAG_STARTED;
	if (pending.endOfText) {
		state.flags |= BREAK_STATE_FLAG_END;
	}
	state.positionOffset2 = wrapInt16(0 - increment);
	state.positionOffset3 = wrapInt16(pending.positionOffset2 - increment);
	state.currentPosition += positionIncrement;
	if (pending.flushDirections) {
		state.bidirectionalClass2 = pending.bidirectional1;
		state.bidirectionalClass1 = pending.bidirectionalClass;
		state.bidirectional1PositionOffset = wrapInt16(0 - increment);
	}
}

export function kbBreakBegin(
	paragraphDirection: uint32,
	japaneseLineBreakStyle: uint8,
	configFlags: uint32,
): KbBreakState {
	let state: KbBreakState = {
		breaks: [],
		breakCount: 0,
		paragraphDirection: paragraphDirection & 0xFF,
		userParagraphDirection: paragraphDirection & 0xFF,
		currentPosition: 0,
		paragraphStartPosition: 0,
		lastScriptBreakPosition: 0,
		lastDirectionBreakPosition: 0,
		lastScriptBreakScript: 0,
		lastDirectionBreakDirection: 0,
		scriptPositionOffset: 0,
		scriptCount: 0,
		scriptSet: [],
		brackets: [],
		bracketCount: 0,
		flags: 0,
		flagState: 0,
		positionOffset2: OUT_OF_RANGE_OFFSET,
		positionOffset3: OUT_OF_RANGE_OFFSET,
		wordBreakHistory: 0,
		wordBreaks: 0,
		wordUnbreaks: 0,
		wordBreak2PositionOffset: OUT_OF_RANGE_OFFSET,
		lineBreaks: 0,
		lineUnbreaksAsync: 0,
		lineUnbreaks: 0,
		lineBreakHistory: 0,
		lineBreak2PositionOffset: OUT_OF_RANGE_OFFSET,
		lineBreak3PositionOffset: OUT_OF_RANGE_OFFSET,
		lastDirection: KB_DIRECTION_COUNT as uint8,
		bidirectionalClass2: 0,
		bidirectionalClass1: 0,
		bidirectional1PositionOffset: OUT_OF_RANGE_OFFSET,
		bidirectional2PositionOffset: 0,
		japaneseLineBreakStyle: japaneseLineBreakStyle,
		configFlags: configFlags,
		graphemeBreakState: 0,
		lastLineBreakClass: 0,
		lastWordBreakClass: 0,
		lastWordBreakClassIncludingIgnored: 0,
	};
	state.startParagraph();
	if (paragraphDirection != 0) {
		state.doBreak(
			0,
			KB_BREAK_FLAG_PARAGRAPH_DIRECTION,
			0,
			paragraphDirection,
			0,
		);
	}
	return state;
}

export function kbBreakEnd(this ref state: KbBreakState): void {
	state.addCodepoint(3, 0, true);
}

export function kbBreakAddCodepoint(
	this ref state: KbBreakState,
	codepoint: int32,
	positionIncrement: int32,
	endOfText: boolean,
): void {
	state.addCodepoint(codepoint as uint32, positionIncrement as uint32, false);
	if (endOfText) {
		state.kbBreakEnd();
	}
}

export function kbBreakNext(
	this ref state: KbBreakState,
	out found: KbBreak,
): boolean {
	if (state.breakCount == 0) {
		found = emptyBreak();
		return false;
	}
	state.breakCount -= 1;
	found = state.breaks[state.breakCount as int32];
	return true;
}
