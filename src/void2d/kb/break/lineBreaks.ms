import {
	KB_LINE_BREAK_CLASS_ALNEA,
	KB_LINE_BREAK_CLASS_BAEA,
	KB_LINE_BREAK_CLASS_BANEA,
	KB_LINE_BREAK_CLASS_BB,
	KB_LINE_BREAK_CLASS_BK,
	KB_LINE_BREAK_CLASS_CB,
	KB_LINE_BREAK_CLASS_CJ,
	KB_LINE_BREAK_CLASS_CLEA,
	KB_LINE_BREAK_CLASS_CLNEA,
	KB_LINE_BREAK_CLASS_CM,
	KB_LINE_BREAK_CLASS_COUNT,
	KB_LINE_BREAK_CLASS_CPEA,
	KB_LINE_BREAK_CLASS_CPNEA,
	KB_LINE_BREAK_CLASS_CR,
	KB_LINE_BREAK_CLASS_EXEA,
	KB_LINE_BREAK_CLASS_EXNEA,
	KB_LINE_BREAK_CLASS_GLEA,
	KB_LINE_BREAK_CLASS_GLNEA,
	KB_LINE_BREAK_CLASS_HY,
	KB_LINE_BREAK_CLASS_HYPHEN,
	KB_LINE_BREAK_CLASS_IDEA,
	KB_LINE_BREAK_CLASS_INEA,
	KB_LINE_BREAK_CLASS_INNEA,
	KB_LINE_BREAK_CLASS_IS,
	KB_LINE_BREAK_CLASS_LF,
	KB_LINE_BREAK_CLASS_NL,
	KB_LINE_BREAK_CLASS_NSEA,
	KB_LINE_BREAK_CLASS_NSNEA,
	KB_LINE_BREAK_CLASS_ONEA,
	KB_LINE_BREAK_CLASS_OPEA,
	KB_LINE_BREAK_CLASS_OPNEA,
	KB_LINE_BREAK_CLASS_QU,
	KB_LINE_BREAK_CLASS_QUPF,
	KB_LINE_BREAK_CLASS_QUPI,
	KB_LINE_BREAK_CLASS_SOT,
	KB_LINE_BREAK_CLASS_SP,
	KB_LINE_BREAK_CLASS_SY,
	KB_LINE_BREAK_CLASS_WJ,
	KB_LINE_BREAK_CLASS_ZW,
	KB_LINE_BREAK_CLASS_ZWJ,
	KbLineRules,
	kbLineAllowed,
	kbLineRequired,
	kbLineRules2,
	kbLineRules3,
	kbLineRules4,
} from "../breakTables";
import { KB_BREAK_FLAG_LINE_HARD, KB_BREAK_FLAG_LINE_SOFT } from "../shapeTables";
import {
	FLUSH_SCRIPT,
	FLUSH_DIRECTION_2,
	FLUSH_DIRECTION_1,
	FLUSH_DIRECTION_PARAGRAPH,
	KbBreakState,
	Pending,
	wrapInt16,
	graphemeFlags,
	doBreak,
} from "./state";

const KB_JAPANESE_LINE_BREAK_STYLE_STRICT: uint8 = 0;

const KB_BREAK_CONFIG_FLAG_END_OF_TEXT_GENERATES_HARD_LINE_BREAK: uint32 = 1;

const LINE_BREAK_ALLOWED_MASK: uint64 = 0x3F;
const LINE_BREAK_REQUIRED_MASK: uint64 = 0xFC0;
const LINE_BREAK_MASK: uint64 = 0xFFF;

function lineBreakFlags(effective: uint64): uint32 {
	let flags: uint32 = 0;
	if ((effective & LINE_BREAK_ALLOWED_MASK) != 0) {
		flags |= KB_BREAK_FLAG_LINE_SOFT;
	}
	if ((effective & LINE_BREAK_REQUIRED_MASK) != 0) {
		flags |= KB_BREAK_FLAG_LINE_HARD;
	}
	return flags;
}

function doLineBreak(
	this ref state: KbBreakState,
	position: int32,
	effective: uint64,
): void {
	if ((effective & LINE_BREAK_MASK) == 0) {
		return;
	}
	state.doBreak(position, lineBreakFlags(effective), 0, 0, 0);
}

export function lineBreakStage(
	this ref state: KbBreakState,
	ref pending: Pending,
	lineBreakClassIn: uint8,
	lastLineBreakClass: uint8,
): void {
	let lineBreakClass = lineBreakClassIn;
	let lineBreaks: uint64 = state.lineBreaks << 16;
	let lineUnbreaks: uint64 = state.lineUnbreaks << 16;
	let lineUnbreaksAsync: uint64 = state.lineUnbreaksAsync << 16;
	let history = state.lineBreakHistory;
	if (pending.startOfText) {
		history = KB_LINE_BREAK_CLASS_SOT as uint32;
	}
	let absorb = false;
	if (pending.endOfText) {
		lineBreakClass = KB_LINE_BREAK_CLASS_ONEA;
	} else if (lineBreakClass > KB_LINE_BREAK_CLASS_COUNT) {
		match (lineBreakClass) {
			KB_LINE_BREAK_CLASS_CM | KB_LINE_BREAK_CLASS_ZWJ => {
				if (lineBreakClass == KB_LINE_BREAK_CLASS_ZWJ) {
					lineUnbreaksAsync |= kbLineRequired(3, 0);
				}
				match (lastLineBreakClass) {
					KB_LINE_BREAK_CLASS_SOT | KB_LINE_BREAK_CLASS_BK | KB_LINE_BREAK_CLASS_CR | KB_LINE_BREAK_CLASS_LF | KB_LINE_BREAK_CLASS_NL | KB_LINE_BREAK_CLASS_SP | KB_LINE_BREAK_CLASS_ZW => {
						lineBreakClass = KB_LINE_BREAK_CLASS_ALNEA;
					},
					_ => {
						absorb = true;
					},
				};
			},
			KB_LINE_BREAK_CLASS_CJ => {
				lineBreakClass =
					state.japaneseLineBreakStyle == KB_JAPANESE_LINE_BREAK_STYLE_STRICT
						? KB_LINE_BREAK_CLASS_NSEA
						: KB_LINE_BREAK_CLASS_IDEA;
			},
			_ => {
			},
		};
	}
	if (
		!absorb &&
		lastLineBreakClass == lineBreakClass &&
		lineBreakClass == KB_LINE_BREAK_CLASS_SP
	) {
		absorb = true;
	}
	if (absorb) {
		state.lineBreak2PositionOffset = wrapInt16(
			state.lineBreak2PositionOffset + pending.positionOffset2,
		);
		state.lineBreak3PositionOffset = wrapInt16(
			state.lineBreak3PositionOffset +
				wrapInt16(pending.positionOffset3 - pending.positionOffset2),
		);
		state.lineUnbreaksAsync = lineUnbreaksAsync;
		return;
	}
	history = (history << 8) | (lineBreakClass as uint32);
	if (
		pending.endOfText &&
		(state.configFlags &
			KB_BREAK_CONFIG_FLAG_END_OF_TEXT_GENERATES_HARD_LINE_BREAK) !=
			0
	) {
		lineBreaks |= kbLineRequired(5, 1);
		if ((history & 0xFF00) == (KB_LINE_BREAK_CLASS_QUPF as uint32) << 8) {
			lineUnbreaks |= kbLineRequired(3, 2);
		}
	}
	lineBreaks |= kbLineAllowed(0, 0);
	lineBreaks |= kbLineAllowed(0, 1);
	match (lineBreakClass) {
		KB_LINE_BREAK_CLASS_BK | KB_LINE_BREAK_CLASS_CR | KB_LINE_BREAK_CLASS_LF | KB_LINE_BREAK_CLASS_NL => {
			lineUnbreaks |= kbLineRequired(4, 1);
			pending.flushFlags |=
				FLUSH_SCRIPT |
				FLUSH_DIRECTION_2 |
				FLUSH_DIRECTION_1 |
				FLUSH_DIRECTION_PARAGRAPH;
			pending.scriptCount = 0;
			pending.hardLineBreak = true;
			lineBreaks |= kbLineRequired(5, 0);
		},
		KB_LINE_BREAK_CLASS_ZW => {
			lineBreaks |= kbLineAllowed(4, 0);
			lineUnbreaks |= kbLineRequired(4, 1);
		},
		KB_LINE_BREAK_CLASS_BB => {
			lineUnbreaks |= kbLineRequired(0, 0);
		},
		KB_LINE_BREAK_CLASS_GLEA | KB_LINE_BREAK_CLASS_GLNEA | KB_LINE_BREAK_CLASS_OPEA | KB_LINE_BREAK_CLASS_OPNEA => {
			lineUnbreaks |= kbLineRequired(3, 0);
		},
		KB_LINE_BREAK_CLASS_WJ => {
			lineUnbreaks |= kbLineRequired(3, 0);
			lineUnbreaks |= kbLineRequired(3, 1);
		},
		KB_LINE_BREAK_CLASS_CLEA | KB_LINE_BREAK_CLASS_CLNEA | KB_LINE_BREAK_CLASS_CPEA | KB_LINE_BREAK_CLASS_CPNEA | KB_LINE_BREAK_CLASS_EXEA | KB_LINE_BREAK_CLASS_EXNEA | KB_LINE_BREAK_CLASS_SY => {
			lineUnbreaks |= kbLineRequired(3, 1);
		},
		KB_LINE_BREAK_CLASS_IS => {
			lineUnbreaks |= kbLineRequired(2, 1);
		},
		KB_LINE_BREAK_CLASS_SP => {
			lineUnbreaks |= kbLineRequired(4, 1);
			lineBreaks |= kbLineAllowed(2, 0);
		},
		KB_LINE_BREAK_CLASS_QU => {
			lineUnbreaks |= kbLineRequired(1, 1);
			lineUnbreaks |= kbLineRequired(1, 0);
		},
		KB_LINE_BREAK_CLASS_QUPI => {
			lineUnbreaks |= kbLineRequired(1, 0);
		},
		KB_LINE_BREAK_CLASS_QUPF => {
			lineUnbreaks |= kbLineRequired(1, 1);
		},
		KB_LINE_BREAK_CLASS_CB => {
			lineBreaks |= kbLineAllowed(1, 0);
			lineBreaks |= kbLineAllowed(1, 1);
		},
		KB_LINE_BREAK_CLASS_BANEA | KB_LINE_BREAK_CLASS_BAEA | KB_LINE_BREAK_CLASS_HYPHEN | KB_LINE_BREAK_CLASS_HY | KB_LINE_BREAK_CLASS_NSNEA | KB_LINE_BREAK_CLASS_NSEA | KB_LINE_BREAK_CLASS_INNEA | KB_LINE_BREAK_CLASS_INEA => {
			lineUnbreaks |= kbLineRequired(0, 1);
		},
		_ => {
		},
	};
	let rules: KbLineRules = {
		breaks: lineBreaks,
		unbreaks: lineUnbreaks,
		history: history,
	};
	kbLineRules2(rules);
	kbLineRules3(rules);
	kbLineRules4(rules);
	lineBreaks = rules.breaks;
	lineUnbreaks = rules.unbreaks;
	history = rules.history;
	if (pending.startOfText) {
		lineUnbreaks |= kbLineRequired(5, 1);
		pending.flagState |= graphemeFlags(1);
	}
	const effective: uint64 = lineBreaks & ~(lineUnbreaks | lineUnbreaksAsync);
	state.doLineBreak(
		pending.positionOffset3 + pending.lineBreak3PositionOffset,
		effective >> 48,
	);
	if (pending.endOfText) {
		state.doLineBreak(
			pending.positionOffset2 + pending.lineBreak2PositionOffset,
			effective >> 32,
		);
		pending.flagState |= lineBreakFlags(effective >> 16) << 8;
	}
	state.lineBreaks = lineBreaks;
	state.lineUnbreaks = lineUnbreaks;
	state.lineBreak2PositionOffset = 0;
	state.lineBreak3PositionOffset = pending.lineBreak2PositionOffset;
	state.lastLineBreakClass = lineBreakClass;
	state.lineBreakHistory = history;
	state.lineUnbreaksAsync = lineUnbreaksAsync;
}
