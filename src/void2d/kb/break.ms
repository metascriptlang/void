import {
	KB_GRAPHEME_BREAK_TRANSITION,
	KB_LINE_BREAK_CLASS_SOT,
	KB_SCRIPT_DEFAULT,
	KB_SCRIPT_DEFAULT2,
	KB_SCRIPT_DONT_KNOW,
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
} from "./breakTables";
import { KB_SCRIPT_EXTENSIONS } from "./unicodeTables";
import {
	kbBidirectionalClass,
	kbGraphemeBreakClass,
	kbLineBreakClass,
	kbMirrorCodepoint,
	kbScriptExtension,
	kbScriptExtensionCount,
	kbScriptExtensionOffset,
	kbUnicodeFlags,
	kbWordBreakClass,
} from "./unicode";
import {
	KB_BREAK_FLAG_PARAGRAPH_DIRECTION,
	KB_BREAK_FLAG_SCRIPT,
	KB_BREAK_FLAG_WORD,
	KB_DIRECTION_COUNT,
	KB_DIRECTION_DONT_KNOW,
	KB_DIRECTION_LTR,
	KB_DIRECTION_RTL,
	KB_UNICODE_FLAG_CLOSE_BRACKET,
	KB_UNICODE_FLAG_MIRRORED,
	KB_UNICODE_FLAG_OPEN_BRACKET,
} from "./shapeTables";
import {
	BREAK_STATE_FLAG_STARTED,
	BREAK_STATE_FLAG_END,
	BREAK_STATE_FLAG_SAW_R_AFTER_L,
	BREAK_STATE_FLAG_SAW_AL_AFTER_LR,
	BREAK_STATE_FLAG_LAST_WAS_BRACKET,
	FLUSH_SCRIPT,
	FLUSH_DIRECTION_2,
	FLUSH_DIRECTION_1,
	FLUSH_DIRECTION_PARAGRAPH,
	BRACKET_CAPACITY,
	KbBreak,
	KbBreakState,
	Pending,
	wrapInt16,
	int16Of,
	int32Of,
	graphemeFlags,
	doBreak,
} from "./break/state";
import { lineBreakStage } from "./break/lineBreaks";
import {
	BIDI_NI,
	BIDI_BN,
	BIDI_L,
	BIDI_R,
	BIDI_NSM,
	BIDI_AL,
	BIDI_AN,
	BIDI_EN,
	BIDI_ES,
	BIDI_ET,
	BIDI_CS,
	SET_ET_ES_CS,
	SET_NI_ET_ES_CS,
	SET_R_AN_EN,
	inSet,
	startParagraph,
	flushDirection,
} from "./break/directions";
export { KbBreak, KbBracket, KbBreakState } from "./break/state";

export const KB_JAPANESE_LINE_BREAK_STYLE_NORMAL: uint8 = 1;

const GRAPHEME_STATE_COUNT: int32 = 13;
const GRAPHEME_STATE_B0: uint8 = 14;
const GRAPHEME_STATE_B01: uint8 = 15;
const GRAPHEME_STATE_B1: uint8 = 16;
const GRAPHEME_STATE_LAST: uint8 = 28;
const MAXIMUM_CODEPOINT_SCRIPTS: int32 = 23;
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

function addCodepoint(
	this ref state: KbBreakState,
	codepoint: uint32,
	positionIncrement: uint32,
	maybeEndOfText: boolean,
): void {
	let bidirectionalClass = kbBidirectionalClass(codepoint);
	const unicodeFlags = kbUnicodeFlags(codepoint);
	const matchingBracket = kbMirrorCodepoint(codepoint);
	const graphemeBreakClass = kbGraphemeBreakClass(codepoint);
	const lineBreakClass = kbLineBreakClass(codepoint);
	const wordBreakClass = kbWordBreakClass(codepoint);
	const scriptExtension = kbScriptExtension(codepoint);
	let codepointScriptCount = kbScriptExtensionCount(scriptExtension);
	let codepointScriptOffset = kbScriptExtensionOffset(scriptExtension);
	const endOfText = codepoint == 3 && maybeEndOfText;
	const startOfText = (state.flags & BREAK_STATE_FLAG_STARTED) == 0;
	let lastLineBreakClass = state.lastLineBreakClass;
	let wordBreakHistory = state.wordBreakHistory;
	let lastWordBreakClass = state.lastWordBreakClass;
	let wordBreak2PositionOffset = state.wordBreak2PositionOffset;
	const lastWordBreakClassIncludingIgnored =
		state.lastWordBreakClassIncludingIgnored;
	const positionOffset2 = state.positionOffset2;
	const positionOffset3 = state.positionOffset3;
	let flags = state.flags;
	let lastDirection = state.lastDirection;
	let scriptPositionOffset = state.scriptPositionOffset;
	let scriptCount = state.scriptCount;
	const scriptCountAtBeginningOfUpdate = scriptCount;
	const breakScript = state.scriptSet[0] as uint32;
	const bidirectional1PositionOffset = state.bidirectional1PositionOffset;
	const bidirectional2 = state.bidirectionalClass2;
	let bidirectional1 = state.bidirectionalClass1;
	let pending: Pending = {
		flagState: state.flagState << 8,
		flushFlags: 0,
		hardLineBreak: false,
		scriptCount: scriptCount,
		positionOffset2: positionOffset2,
		positionOffset3: positionOffset3,
		lineBreak2PositionOffset: state.lineBreak2PositionOffset,
		lineBreak3PositionOffset: state.lineBreak3PositionOffset,
		endOfText: endOfText,
		startOfText: startOfText,
	};
	if (startOfText) {
		lastLineBreakClass = KB_LINE_BREAK_CLASS_SOT;
		wordBreakHistory = KB_WORD_BREAK_CLASS_SOT as uint32;
		lastWordBreakClass = KB_WORD_BREAK_CLASS_SOT;
	}
	match (unicodeFlags & KB_UNICODE_FLAG_MIRRORED) {
		KB_UNICODE_FLAG_OPEN_BRACKET => {
			if (state.bracketCount < BRACKET_CAPACITY) {
				const slot = state.bracketCount as int32;
				state.bracketCount += 1;
				state.brackets[slot].codepoint = codepoint;
				state.brackets[slot].position = state.currentPosition;
				state.brackets[slot].direction = KB_DIRECTION_DONT_KNOW as uint8;
				state.brackets[slot].script = KB_SCRIPT_DONT_KNOW as uint8;
				if (scriptCount != 0) {
					state.brackets[slot].script = state.scriptSet[0];
				}
				state.flags |= BREAK_STATE_FLAG_LAST_WAS_BRACKET;
			}
		},
		KB_UNICODE_FLAG_CLOSE_BRACKET => {
			if (state.bracketCount != 0) {
				let found = -1;
				for (let i: int32 = 0; i < (state.bracketCount as int32); i++) {
					const at = (state.bracketCount as int32) - 1 - i;
					if (state.brackets[at].codepoint == matchingBracket) {
						found = at;
						break;
					}
				}
				if (found >= 0) {
					let bracketScript = state.brackets[found].script;
					if (bracketScript == 0 && scriptCount != 0) {
						bracketScript = state.scriptSet[0];
					}
					bidirectionalClass = state.brackets[found].direction;
					codepointScriptCount = 1;
					codepointScriptOffset = bracketScript as uint32;
					state.bracketCount = found as uint32;
				}
			}
		},
		_ => {
		},
	};

	state.lineBreakStage(pending, lineBreakClass, lastLineBreakClass);
	scriptCount = pending.scriptCount;

	if (endOfText) {
		pending.flushFlags |= FLUSH_SCRIPT;
	}
	if (codepointScriptCount < 2) {
		const codepointScript = codepointScriptOffset as uint8;
		const known =
			(codepointScript as uint32) != KB_SCRIPT_DONT_KNOW &&
			(codepointScript as uint32) != KB_SCRIPT_DEFAULT &&
			(codepointScript as uint32) != KB_SCRIPT_DEFAULT2;
		if (known) {
			let scriptSetMatch = false;
			for (let i: int32 = 0; i < (scriptCount as int32); i++) {
				if (state.scriptSet[i] == codepointScript) {
					scriptSetMatch = true;
				}
			}
			if (!scriptSetMatch) {
				pending.flushFlags |= FLUSH_SCRIPT;
			}
			scriptCount = 1;
			state.scriptSet[0] = codepointScript;
		}
	} else {
		let newScriptCount: int32 = 0;
		let codepointScriptIndex: int32 = 0;
		let scriptIndex: int32 = 0;
		while (
			scriptIndex < (scriptCount as int32) &&
			codepointScriptIndex < (codepointScriptCount as int32)
		) {
			const codepointScript =
				KB_SCRIPT_EXTENSIONS[(codepointScriptOffset as int32) +
					codepointScriptIndex];
			const script = state.scriptSet[scriptIndex];
			if (codepointScript < script) {
				codepointScriptIndex += 1;
			} else if (script < codepointScript) {
				scriptIndex += 1;
			} else {
				state.scriptSet[newScriptCount] = script;
				newScriptCount += 1;
				codepointScriptIndex += 1;
				scriptIndex += 1;
			}
		}
		if (newScriptCount == 0) {
			pending.flushFlags |= FLUSH_SCRIPT;
			for (let i: int32 = 0; i < (codepointScriptCount as int32); i++) {
				state.scriptSet[i] =
					KB_SCRIPT_EXTENSIONS[(codepointScriptOffset as int32) + i];
			}
			scriptCount = codepointScriptCount;
		} else {
			scriptCount = newScriptCount as uint32;
		}
	}

	if (endOfText) {
		bidirectionalClass = BIDI_NI;
	}
	let skipDirection = bidirectionalClass == BIDI_BN;
	if (!skipDirection) {
		let treatAsAn = false;
		match (bidirectionalClass) {
			BIDI_NSM => {
				bidirectionalClass = bidirectional1;
			},
			BIDI_L => {
				flags &=
					0xFFFFFFFF ^
					(BREAK_STATE_FLAG_SAW_R_AFTER_L | BREAK_STATE_FLAG_SAW_AL_AFTER_LR);
			},
			BIDI_R => {
				flags |= BREAK_STATE_FLAG_SAW_R_AFTER_L;
				flags &= 0xFFFFFFFF ^ BREAK_STATE_FLAG_SAW_AL_AFTER_LR;
			},
			BIDI_AL => {
				flags |=
					BREAK_STATE_FLAG_SAW_AL_AFTER_LR | BREAK_STATE_FLAG_SAW_R_AFTER_L;
				bidirectionalClass = BIDI_R;
			},
			BIDI_EN => {
				if ((flags & BREAK_STATE_FLAG_SAW_AL_AFTER_LR) != 0) {
					bidirectionalClass = BIDI_AN;
					treatAsAn = true;
				} else {
					if (
						bidirectional2 == BIDI_EN &&
						(bidirectional1 == BIDI_ES || bidirectional1 == BIDI_CS)
					) {
						bidirectional1 = BIDI_EN;
					}
					if (
						state.paragraphDirection != 0 &&
						(flags & BREAK_STATE_FLAG_SAW_R_AFTER_L) == 0
					) {
						bidirectionalClass = BIDI_L;
					}
				}
			},
			BIDI_AN => {
				treatAsAn = true;
			},
			BIDI_ET => {
				if (bidirectional1 == BIDI_EN) {
					bidirectionalClass = BIDI_EN;
				}
			},
			_ => {
			},
		};
		if (treatAsAn && bidirectional2 == BIDI_AN && bidirectional1 == BIDI_CS) {
			bidirectional1 = BIDI_AN;
		}
		if (inSet(bidirectional1, SET_ET_ES_CS)) {
			bidirectional1 = BIDI_NI;
		}
		if (bidirectional1 == BIDI_NI) {
			if (
				!pending.hardLineBreak && inSet(bidirectionalClass, SET_NI_ET_ES_CS)
			) {
				skipDirection = true;
			} else if (
				(bidirectional2 == BIDI_R || bidirectionalClass == BIDI_R) &&
				inSet(bidirectional2, SET_R_AN_EN) &&
				inSet(bidirectionalClass, SET_R_AN_EN)
			) {
				bidirectional1 = BIDI_R;
			} else if (bidirectional2 == BIDI_L && bidirectionalClass == BIDI_L) {
				bidirectional1 = BIDI_L;
			} else if (state.paragraphDirection == KB_DIRECTION_LTR) {
				bidirectional1 = BIDI_L;
			} else if (state.paragraphDirection == KB_DIRECTION_RTL) {
				bidirectional1 = BIDI_R;
			}
		}
		if (!skipDirection) {
			pending.flushFlags |= FLUSH_DIRECTION_2 | FLUSH_DIRECTION_1;
			if (endOfText) {
				pending.flushFlags |= FLUSH_DIRECTION_1;
			}
		}
	}
	if (skipDirection) {
		state.bidirectional1PositionOffset = wrapInt16(
			state.bidirectional1PositionOffset - int16Of(positionIncrement),
		);
	}

	if (endOfText && !startOfText) {
		pending.flagState |= graphemeFlags(1);
		state.graphemeBreakState = 0;
	} else {
		let next =
			KB_GRAPHEME_BREAK_TRANSITION[(graphemeBreakClass as int32) *
				GRAPHEME_STATE_COUNT +
				(state.graphemeBreakState as int32)];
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

	if (
		(wordBreakClass == KB_WORD_BREAK_CLASS_EX ||
			wordBreakClass == KB_WORD_BREAK_CLASS_FO ||
			wordBreakClass == KB_WORD_BREAK_CLASS_ZWJ) &&
		!(
			lastWordBreakClass == KB_WORD_BREAK_CLASS_SOT ||
			lastWordBreakClass == KB_WORD_BREAK_CLASS_CR ||
			lastWordBreakClass == KB_WORD_BREAK_CLASS_LF ||
			lastWordBreakClass == KB_WORD_BREAK_CLASS_NL
		)
	) {
		wordBreak2PositionOffset = wrapInt16(
			wordBreak2PositionOffset + positionOffset2,
		);
		state.wordBreak2PositionOffset = wordBreak2PositionOffset;
	} else {
		let wordBreaks: uint32 = (state.wordBreaks as uint32) << 4;
		wordBreakHistory = (wordBreakHistory << 8) | (wordBreakClass as uint32);
		wordBreaks |= kbWordBits(0, 1) | kbWordBits(0, 0);
		if (startOfText) {
			wordBreaks |= kbWordBits(2, 1);
		}
		let rules: KbWordRules = {
			unbreaks: (state.wordUnbreaks as uint32) << 4,
			history: wordBreakHistory,
		};
		match (wordBreakClass) {
			KB_WORD_BREAK_CLASS_CR | KB_WORD_BREAK_CLASS_LF | KB_WORD_BREAK_CLASS_NL => {
				wordBreaks |= kbWordBits(1, 1) | kbWordBits(1, 0);
			},
			KB_WORD_BREAK_CLASS_OEP | KB_WORD_BREAK_CLASS_ALEP => {
				if (lastWordBreakClassIncludingIgnored == KB_WORD_BREAK_CLASS_ZWJ) {
					rules.unbreaks |= kbWordBits(0, 1);
				}
			},
			_ => {
			},
		};
		kbWordRules2(rules, wordBreak2PositionOffset);
		kbWordRules3(rules);
		wordBreakHistory = rules.history;
		const effective = wordBreaks & (0xFFFFFFFF ^ rules.unbreaks);
		if ((effective & kbWordBits(2, 2)) != 0) {
			state.doBreak(
				positionOffset2 + wordBreak2PositionOffset,
				KB_BREAK_FLAG_WORD,
				0,
				0,
				0,
			);
		}
		if (endOfText) {
			pending.flagState |= KB_BREAK_FLAG_WORD << 8;
		}
		state.wordBreaks = wordBreaks as uint16;
		state.wordUnbreaks = rules.unbreaks as uint16;
		state.lastWordBreakClass = wordBreakClass;
		state.wordBreak2PositionOffset = 0;
		state.wordBreakHistory = wordBreakHistory;
	}
	state.lastWordBreakClassIncludingIgnored = wordBreakClass;

	if ((pending.flushFlags & FLUSH_SCRIPT) != 0) {
		if (scriptCountAtBeginningOfUpdate != 0) {
			state.doBreak(
				scriptPositionOffset,
				KB_BREAK_FLAG_SCRIPT,
				0,
				0,
				breakScript,
			);
			scriptPositionOffset = 0;
		}
		if (pending.hardLineBreak) {
			scriptPositionOffset = int16Of(positionIncrement);
		}
	}
	if ((pending.flushFlags & FLUSH_DIRECTION_1) != 0) {
		let direction = lastDirection;
		state.flushDirection(
			direction,
			bidirectional1,
			bidirectional1PositionOffset,
		);
		lastDirection = direction;
	}
	if ((pending.flushFlags & FLUSH_DIRECTION_PARAGRAPH) != 0) {
		bidirectional1 = 0;
		lastDirection = 0;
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

	scriptPositionOffset = wrapInt16(
		scriptPositionOffset - int16Of(positionIncrement),
	);

	const flagState = pending.flagState;
	state.doBreak(positionOffset3, (flagState >> 24) & 0xFF, 0, 0, 0);
	if (endOfText) {
		state.doBreak(positionOffset2, (flagState >> 16) & 0xFF, 0, 0, 0);
		state.doBreak(0, (flagState >> 8) & 0xFF, 0, 0, 0);
		state.doBreak(int32Of(positionIncrement), flagState & 0xFF, 0, 0, 0);
	}
	state.flagState = flagState;
	flags |= BREAK_STATE_FLAG_STARTED;
	if (endOfText) {
		flags |= BREAK_STATE_FLAG_END;
	}
	state.flags = flags;
	state.positionOffset2 = wrapInt16(0 - int16Of(positionIncrement));
	state.positionOffset3 = wrapInt16(
		positionOffset2 - int16Of(positionIncrement),
	);
	state.currentPosition += positionIncrement;
	if ((pending.flushFlags & FLUSH_DIRECTION_2) != 0) {
		state.bidirectionalClass2 = bidirectional1;
		state.bidirectionalClass1 = bidirectionalClass;
		state.bidirectional1PositionOffset = wrapInt16(
			0 - int16Of(positionIncrement),
		);
	}
	state.lastDirection = lastDirection;
	state.scriptPositionOffset = scriptPositionOffset;
	state.scriptCount = scriptCount;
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
