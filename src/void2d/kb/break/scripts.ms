import {
	KB_BREAK_FLAG_SCRIPT,
	KB_DIRECTION_DONT_KNOW,
	KB_UNICODE_FLAG_CLOSE_BRACKET,
	KB_UNICODE_FLAG_MIRRORED,
	KB_UNICODE_FLAG_OPEN_BRACKET,
} from "../shapeTables";
import { KB_SCRIPT_DEFAULT, KB_SCRIPT_DEFAULT2, KB_SCRIPT_DONT_KNOW } from "../breakTables";
import { KB_SCRIPT_EXTENSIONS } from "../unicodeTables";
import {
	kbMirrorCodepoint,
	kbScriptExtension,
	kbScriptExtensionCount,
	kbScriptExtensionOffset,
} from "../unicode";
import {
	BRACKET_CAPACITY,
	BREAK_STATE_FLAG_LAST_WAS_BRACKET,
	KbBreakState,
	Pending,
	doBreak,
	int16Of,
} from "./state";

// Two or more scripts sit at `offset` of KB_SCRIPT_EXTENSIONS; a single one is `offset` itself.
export struct KbCodepointScripts {
	count: uint32;
	offset: uint32;
}

export function codepointScripts(codepoint: uint32): KbCodepointScripts {
	const extension = kbScriptExtension(codepoint);
	return {
		count: kbScriptExtensionCount(extension),
		offset: kbScriptExtensionOffset(extension),
	};
}

function openBracket(this ref state: KbBreakState, codepoint: uint32): void {
	if (state.bracketCount >= BRACKET_CAPACITY) {
		return;
	}
	state.brackets[state.bracketCount as int32] = {
		codepoint,
		position: state.currentPosition,
		direction: KB_DIRECTION_DONT_KNOW as uint8,
		script: state.scriptCount != 0 ? state.scriptSet[0] : (KB_SCRIPT_DONT_KNOW as uint8),
	};
	state.bracketCount += 1;
	state.flags |= BREAK_STATE_FLAG_LAST_WAS_BRACKET;
}

function closeBracket(
	this ref state: KbBreakState,
	ref pending: Pending,
	ref scripts: KbCodepointScripts,
	matchingBracket: uint32,
): void {
	let at = (state.bracketCount as int32) - 1;
	while (at >= 0 && state.brackets[at].codepoint != matchingBracket) {
		at--;
	}
	if (at < 0) {
		return;
	}
	let bracketScript = state.brackets[at].script;
	if (bracketScript == 0 && state.scriptCount != 0) {
		bracketScript = state.scriptSet[0];
	}
	pending.bidirectionalClass = state.brackets[at].direction;
	scripts = { count: 1, offset: bracketScript as uint32 };
	state.bracketCount = at as uint32;
}

export function bracketStage(
	this ref state: KbBreakState,
	ref pending: Pending,
	ref scripts: KbCodepointScripts,
	codepoint: uint32,
	unicodeFlags: uint8,
): void {
	match (unicodeFlags & KB_UNICODE_FLAG_MIRRORED) {
		KB_UNICODE_FLAG_OPEN_BRACKET => {
			state.openBracket(codepoint);
		},
		KB_UNICODE_FLAG_CLOSE_BRACKET => {
			state.closeBracket(pending, scripts, kbMirrorCodepoint(codepoint));
		},
		_ => {
		},
	};
}

function holdScript(this ref state: KbBreakState, ref pending: Pending, script: uint8): void {
	let scriptSetMatch = false;
	for (let i: int32 = 0; i < (pending.scriptCount as int32); i++) {
		if (state.scriptSet[i] == script) {
			scriptSetMatch = true;
		}
	}
	if (!scriptSetMatch) {
		pending.flushScript = true;
	}
	pending.scriptCount = 1;
	state.scriptSet[0] = script;
}

function intersectScripts(
	this ref state: KbBreakState,
	ref pending: Pending,
	scripts: KbCodepointScripts,
): void {
	const extensionOffset = scripts.offset as int32;
	const extensionCount = scripts.count as int32;

	let newScriptCount: int32 = 0;
	let extensionIndex: int32 = 0;
	let scriptIndex: int32 = 0;
	while (scriptIndex < (pending.scriptCount as int32) && extensionIndex < extensionCount) {
		const codepointScript = KB_SCRIPT_EXTENSIONS[extensionOffset + extensionIndex];
		const script = state.scriptSet[scriptIndex];
		if (codepointScript < script) {
			extensionIndex += 1;
		} else if (script < codepointScript) {
			scriptIndex += 1;
		} else {
			state.scriptSet[newScriptCount] = script;
			newScriptCount += 1;
			extensionIndex += 1;
			scriptIndex += 1;
		}
	}
	if (newScriptCount != 0) {
		pending.scriptCount = newScriptCount as uint32;
		return;
	}

	pending.flushScript = true;
	for (let i: int32 = 0; i < extensionCount; i++) {
		state.scriptSet[i] = KB_SCRIPT_EXTENSIONS[extensionOffset + i];
	}
	pending.scriptCount = scripts.count;
}

export function scriptStage(
	this ref state: KbBreakState,
	ref pending: Pending,
	scripts: KbCodepointScripts,
): void {
	if (pending.endOfText) {
		pending.flushScript = true;
	}
	if (scripts.count >= 2) {
		state.intersectScripts(pending, scripts);
		return;
	}
	const script = scripts.offset as uint8;
	const known =
		(script as uint32) != KB_SCRIPT_DONT_KNOW &&
		(script as uint32) != KB_SCRIPT_DEFAULT &&
		(script as uint32) != KB_SCRIPT_DEFAULT2;
	if (known) {
		state.holdScript(pending, script);
	}
}

export function flushScript(
	this ref state: KbBreakState,
	pending: Pending,
	breakScript: uint32,
	positionIncrement: uint32,
): void {
	if (state.scriptCount != 0) {
		state.doBreak(state.scriptPositionOffset, KB_BREAK_FLAG_SCRIPT, 0, 0, breakScript);
		state.scriptPositionOffset = 0;
	}
	if (pending.hardLineBreak) {
		state.scriptPositionOffset = int16Of(positionIncrement);
	}
}
