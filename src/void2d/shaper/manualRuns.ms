import { KbBreak, KB_JAPANESE_LINE_BREAK_STYLE_NORMAL, kbBreakBegin } from "../kb/break";
import {
	KbShapeContext,
	kbShapeBeginManualRuns,
	kbShapeCodepointWithUserId,
	kbShapeEndManualRuns,
	kbShapeNextManualRun,
} from "../kb/context";
import { KB_BREAK_FLAG_SCRIPT } from "../kb/shapeTables";

struct ScriptStarts {
	starts: boolean[];
	scripts: uint32[];
}

function scriptStarts(input: int32[], direction: uint32): ScriptStarts {
	const count = input.length as int32;
	const starts: boolean[] = new Array<boolean>(count);
	const scripts: uint32[] = new Array<uint32>(count);
	let state = kbBreakBegin(direction, KB_JAPANESE_LINE_BREAK_STYLE_NORMAL, 0);
	let found: KbBreak = {
		position: 0,
		flags: 0,
		direction: 0,
		paragraphDirection: 0,
		script: 0,
	};
	for (let i: int32 = 0; i < count; i++) {
		state.kbBreakAddCodepoint(input[i], 1, i == count - 1);
		while (state.kbBreakNext(out found)) {
			if ((found.flags & KB_BREAK_FLAG_SCRIPT) != 0 && found.position >= 0 &&
				found.position < count) {
				starts[found.position] = true;
				scripts[found.position] = found.script;
			}
		}
	}
	return { starts, scripts };
}

export function shapeManualRuns(
	context: KbShapeContext, input: int32[], breaks: boolean[], direction: uint32,
): void {
	const { starts, scripts } = scriptStarts(input, direction);
	let script: uint32 = 0;
	kbShapeBeginManualRuns(context);
	for (let i: int32 = 0; i < (input.length as int32); i++) {
		if (starts[i]) { script = scripts[i]; }
		if (i == 0 || starts[i] || breaks[i]) { kbShapeNextManualRun(context, direction, script); }
		kbShapeCodepointWithUserId(context, input[i], i);
	}
	kbShapeEndManualRuns(context);
}
