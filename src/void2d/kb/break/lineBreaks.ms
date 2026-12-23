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
	KbBreakState,
	Pending,
	wrapInt16,
	graphemeFlags,
	doBreak,
} from "./state";

const KB_JAPANESE_LINE_BREAK_STYLE_STRICT: uint8 = 0;
export const KB_JAPANESE_LINE_BREAK_STYLE_NORMAL: uint8 = 1;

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

function marksStandAloneAfter(lastLineBreakClass: uint8): boolean {
	return match (lastLineBreakClass) {
		KB_LINE_BREAK_CLASS_SOT |
			KB_LINE_BREAK_CLASS_BK |
			KB_LINE_BREAK_CLASS_CR |
			KB_LINE_BREAK_CLASS_LF |
			KB_LINE_BREAK_CLASS_NL |
			KB_LINE_BREAK_CLASS_SP |
			KB_LINE_BREAK_CLASS_ZW => true,
		_ => false,
	};
}

function resolveLineBreakClass(this state: KbBreakState, lineBreakClass: uint8): uint8 {
	return match (lineBreakClass) {
		KB_LINE_BREAK_CLASS_CM | KB_LINE_BREAK_CLASS_ZWJ => KB_LINE_BREAK_CLASS_ALNEA,
		KB_LINE_BREAK_CLASS_CJ =>
			state.japaneseLineBreakStyle == KB_JAPANESE_LINE_BREAK_STYLE_STRICT
				? KB_LINE_BREAK_CLASS_NSEA
				: KB_LINE_BREAK_CLASS_IDEA,
		_ => lineBreakClass,
	};
}

function absorbIntoLast(this ref state: KbBreakState, pending: Pending): void {
	state.lineBreak2PositionOffset = wrapInt16(
		state.lineBreak2PositionOffset + pending.positionOffset2,
	);
	state.lineBreak3PositionOffset = wrapInt16(
		state.lineBreak3PositionOffset +
			wrapInt16(pending.positionOffset3 - pending.positionOffset2),
	);
}

function kbLineRules1(
	ref rules: KbLineRules,
	ref pending: Pending,
	lineBreakClass: uint8,
): void {
	rules.breaks |= kbLineAllowed(0, 0);
	rules.breaks |= kbLineAllowed(0, 1);
	match (lineBreakClass) {
		KB_LINE_BREAK_CLASS_BK |
			KB_LINE_BREAK_CLASS_CR |
			KB_LINE_BREAK_CLASS_LF |
			KB_LINE_BREAK_CLASS_NL => {
			rules.unbreaks |= kbLineRequired(4, 1);
			pending.flushScript = true;
			pending.flushDirections = true;
			pending.scriptCount = 0;
			pending.hardLineBreak = true;
			rules.breaks |= kbLineRequired(5, 0);
		},
		KB_LINE_BREAK_CLASS_ZW => {
			rules.breaks |= kbLineAllowed(4, 0);
			rules.unbreaks |= kbLineRequired(4, 1);
		},
		KB_LINE_BREAK_CLASS_BB => {
			rules.unbreaks |= kbLineRequired(0, 0);
		},
		KB_LINE_BREAK_CLASS_GLEA |
			KB_LINE_BREAK_CLASS_GLNEA |
			KB_LINE_BREAK_CLASS_OPEA |
			KB_LINE_BREAK_CLASS_OPNEA => {
			rules.unbreaks |= kbLineRequired(3, 0);
		},
		KB_LINE_BREAK_CLASS_WJ => {
			rules.unbreaks |= kbLineRequired(3, 0);
			rules.unbreaks |= kbLineRequired(3, 1);
		},
		KB_LINE_BREAK_CLASS_CLEA |
			KB_LINE_BREAK_CLASS_CLNEA |
			KB_LINE_BREAK_CLASS_CPEA |
			KB_LINE_BREAK_CLASS_CPNEA |
			KB_LINE_BREAK_CLASS_EXEA |
			KB_LINE_BREAK_CLASS_EXNEA |
			KB_LINE_BREAK_CLASS_SY => {
			rules.unbreaks |= kbLineRequired(3, 1);
		},
		KB_LINE_BREAK_CLASS_IS => {
			rules.unbreaks |= kbLineRequired(2, 1);
		},
		KB_LINE_BREAK_CLASS_SP => {
			rules.unbreaks |= kbLineRequired(4, 1);
			rules.breaks |= kbLineAllowed(2, 0);
		},
		KB_LINE_BREAK_CLASS_QU => {
			rules.unbreaks |= kbLineRequired(1, 1);
			rules.unbreaks |= kbLineRequired(1, 0);
		},
		KB_LINE_BREAK_CLASS_QUPI => {
			rules.unbreaks |= kbLineRequired(1, 0);
		},
		KB_LINE_BREAK_CLASS_QUPF => {
			rules.unbreaks |= kbLineRequired(1, 1);
		},
		KB_LINE_BREAK_CLASS_CB => {
			rules.breaks |= kbLineAllowed(1, 0);
			rules.breaks |= kbLineAllowed(1, 1);
		},
		KB_LINE_BREAK_CLASS_BANEA |
			KB_LINE_BREAK_CLASS_BAEA |
			KB_LINE_BREAK_CLASS_HYPHEN |
			KB_LINE_BREAK_CLASS_HY |
			KB_LINE_BREAK_CLASS_NSNEA |
			KB_LINE_BREAK_CLASS_NSEA |
			KB_LINE_BREAK_CLASS_INNEA |
			KB_LINE_BREAK_CLASS_INEA => {
			rules.unbreaks |= kbLineRequired(0, 1);
		},
		_ => {
		},
	};
}

function flushLineBreaks(
	this ref state: KbBreakState,
	ref pending: Pending,
	effective: uint64,
): void {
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
}

export function lineBreakStage(
	this ref state: KbBreakState,
	ref pending: Pending,
	codepointClass: uint8,
	lastLineBreakClass: uint8,
): void {
	const rawClass = pending.endOfText ? KB_LINE_BREAK_CLASS_ONEA : codepointClass;
	const isMark = rawClass == KB_LINE_BREAK_CLASS_CM || rawClass == KB_LINE_BREAK_CLASS_ZWJ;

	state.lineUnbreaksAsync = state.lineUnbreaksAsync << 16;
	if (rawClass == KB_LINE_BREAK_CLASS_ZWJ) {
		state.lineUnbreaksAsync |= kbLineRequired(3, 0);
	}
	if (
		(isMark && !marksStandAloneAfter(lastLineBreakClass)) ||
		(rawClass == KB_LINE_BREAK_CLASS_SP && lastLineBreakClass == KB_LINE_BREAK_CLASS_SP)
	) {
		state.absorbIntoLast(pending);
		return;
	}

	const lineBreakClass = state.resolveLineBreakClass(rawClass);
	const lastHistory = pending.startOfText
		? (KB_LINE_BREAK_CLASS_SOT as uint32)
		: state.lineBreakHistory;
	let rules: KbLineRules = {
		breaks: state.lineBreaks << 16,
		unbreaks: state.lineUnbreaks << 16,
		history: (lastHistory << 8) | (lineBreakClass as uint32),
	};
	if (
		pending.endOfText &&
		(state.configFlags & KB_BREAK_CONFIG_FLAG_END_OF_TEXT_GENERATES_HARD_LINE_BREAK) != 0
	) {
		rules.breaks |= kbLineRequired(5, 1);
		if ((rules.history & 0xFF00) == (KB_LINE_BREAK_CLASS_QUPF as uint32) << 8) {
			rules.unbreaks |= kbLineRequired(3, 2);
		}
	}
	kbLineRules1(rules, pending, lineBreakClass);
	kbLineRules2(rules);
	kbLineRules3(rules);
	kbLineRules4(rules);
	if (pending.startOfText) {
		rules.unbreaks |= kbLineRequired(5, 1);
		pending.flagState |= graphemeFlags(1);
	}

	state.flushLineBreaks(pending, rules.breaks & ~(rules.unbreaks | state.lineUnbreaksAsync));
	state.lineBreaks = rules.breaks;
	state.lineUnbreaks = rules.unbreaks;
	state.lineBreakHistory = rules.history;
	state.lineBreak2PositionOffset = 0;
	state.lineBreak3PositionOffset = pending.lineBreak2PositionOffset;
	state.lastLineBreakClass = lineBreakClass;
}
