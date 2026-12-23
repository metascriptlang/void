import {
	KB_WORD_BREAK_CLASS_ALEP,
	KB_WORD_BREAK_CLASS_CR,
	KB_WORD_BREAK_CLASS_EX,
	KB_WORD_BREAK_CLASS_FO,
	KB_WORD_BREAK_CLASS_LF,
	KB_WORD_BREAK_CLASS_NL,
	KB_WORD_BREAK_CLASS_OEP,
	KB_WORD_BREAK_CLASS_SOT,
	KB_WORD_BREAK_CLASS_ZWJ,
	KbWordRules,
	kbWordBits,
	kbWordRules2,
	kbWordRules3,
} from "../breakTables";
import { KB_BREAK_FLAG_WORD } from "../shapeTables";
import { KbBreakState, Pending, doBreak, wrapInt16 } from "./state";

function ignoredAfter(wordBreakClass: uint8, lastWordBreakClass: uint8): boolean {
	const ignorable =
		wordBreakClass == KB_WORD_BREAK_CLASS_EX ||
		wordBreakClass == KB_WORD_BREAK_CLASS_FO ||
		wordBreakClass == KB_WORD_BREAK_CLASS_ZWJ;
	const afterBreak =
		lastWordBreakClass == KB_WORD_BREAK_CLASS_SOT ||
		lastWordBreakClass == KB_WORD_BREAK_CLASS_CR ||
		lastWordBreakClass == KB_WORD_BREAK_CLASS_LF ||
		lastWordBreakClass == KB_WORD_BREAK_CLASS_NL;
	return ignorable && !afterBreak;
}

function updateWordBreaks(
	this ref state: KbBreakState,
	ref pending: Pending,
	wordBreakClass: uint8,
): void {
	const lastHistory = pending.startOfText
		? (KB_WORD_BREAK_CLASS_SOT as uint32)
		: state.wordBreakHistory;
	let wordBreaks: uint32 = (state.wordBreaks as uint32) << 4;
	let rules: KbWordRules = {
		unbreaks: (state.wordUnbreaks as uint32) << 4,
		history: (lastHistory << 8) | (wordBreakClass as uint32),
	};

	wordBreaks |= kbWordBits(0, 1) | kbWordBits(0, 0);
	if (pending.startOfText) {
		wordBreaks |= kbWordBits(2, 1);
	}
	match (wordBreakClass) {
		KB_WORD_BREAK_CLASS_CR | KB_WORD_BREAK_CLASS_LF | KB_WORD_BREAK_CLASS_NL => {
			wordBreaks |= kbWordBits(1, 1) | kbWordBits(1, 0);
		},
		KB_WORD_BREAK_CLASS_OEP | KB_WORD_BREAK_CLASS_ALEP => {
			if (state.lastWordBreakClassIncludingIgnored == KB_WORD_BREAK_CLASS_ZWJ) {
				rules.unbreaks |= kbWordBits(0, 1);
			}
		},
		_ => {
		},
	};
	kbWordRules2(rules, state.wordBreak2PositionOffset);
	kbWordRules3(rules);

	if ((wordBreaks & ~rules.unbreaks & kbWordBits(2, 2)) != 0) {
		state.doBreak(
			pending.positionOffset2 + state.wordBreak2PositionOffset,
			KB_BREAK_FLAG_WORD,
			0,
			0,
			0,
		);
	}
	if (pending.endOfText) {
		pending.flagState |= KB_BREAK_FLAG_WORD << 8;
	}
	state.wordBreaks = wordBreaks as uint16;
	state.wordUnbreaks = rules.unbreaks as uint16;
	state.wordBreakHistory = rules.history;
	state.lastWordBreakClass = wordBreakClass;
	state.wordBreak2PositionOffset = 0;
}

export function wordStage(
	this ref state: KbBreakState,
	ref pending: Pending,
	wordBreakClass: uint8,
): void {
	const lastWordBreakClass = pending.startOfText
		? KB_WORD_BREAK_CLASS_SOT
		: state.lastWordBreakClass;
	if (ignoredAfter(wordBreakClass, lastWordBreakClass)) {
		state.wordBreak2PositionOffset = wrapInt16(
			state.wordBreak2PositionOffset + pending.positionOffset2,
		);
	} else {
		state.updateWordBreaks(pending, wordBreakClass);
	}
	state.lastWordBreakClassIncludingIgnored = wordBreakClass;
}
