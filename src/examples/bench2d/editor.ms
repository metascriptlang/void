// The editor scene's label: a source buffer in three colours with a selection and a caret, and the
// text and runs it holds after one typed letter.

import { DEFAULT_FONT } from "../../void2d/font";
import { NodeRef, Scene2D } from "../../void2d/node";
import { Color, rgba } from "../../void2d/types";
import { TextRun } from "../../void2d/textLayout";

const EDITOR_LINES: int32 = 200;
const EDITOR_COLUMNS: int32 = 80;
const EDITOR_SELECTION_FIRST_LINE: int32 = 10;
const EDITOR_SELECTION_LINES: int32 = 12;
const EDITOR_KEYWORD: string = "let ";
const EDITOR_BODY: string = "total = compute(alpha, beta) + table[index] * 3; ";
const EDITOR_COMMENT: string = "// line of an editor buffer";
export const EDITOR_CARET: Color = rgba(1.0, 0.85, 0.3, 1.0);
const EDITOR_LINE_UNITS: int32 = EDITOR_COLUMNS + 1;
export const EDITOR_CARET_INDEX: int32 = EDITOR_SELECTION_FIRST_LINE * EDITOR_LINE_UNITS + 6 +
	EDITOR_SELECTION_LINES * EDITOR_LINE_UNITS;
export const TYPING_LINE: int32 = EDITOR_LINES / 2;
export const TYPING_INDEX: int32 = TYPING_LINE * EDITOR_LINE_UNITS + 20;

function editorRun(len: int32, color: Color): TextRun {
	const clear: Color = rgba(0.0, 0.0, 0.0, 0.0);
	return {
		len: len, font: DEFAULT_FONT, color: color, background: clear, underline: clear,
		strikethrough: clear,
	};
}

export function editorText(): string {
	let text: string = "";
	for (let line: int32 = 0; line < EDITOR_LINES; line++) {
		let row: string = EDITOR_KEYWORD + EDITOR_BODY + EDITOR_COMMENT;
		while ((row.length as int32) < EDITOR_COLUMNS) { row += "."; }
		text += row + (line + 1 < EDITOR_LINES ? "\n" : "");
	}
	return text;
}

export function editorRuns(typedLine: int32): TextRun[] {
	const runs: TextRun[] = [];
	const keyword: Color = rgba(0.78, 0.55, 0.95, 1.0);
	const plain: Color = rgba(0.86, 0.90, 0.98, 1.0);
	const comment: Color = rgba(0.50, 0.56, 0.62, 1.0);
	for (let line: int32 = 0; line < EDITOR_LINES; line++) {
		const newline: int32 = line + 1 < EDITOR_LINES ? 1 : 0;
		const typed: int32 = line == typedLine ? 1 : 0;
		runs.push(editorRun(EDITOR_KEYWORD.length as int32, keyword));
		runs.push(editorRun((EDITOR_BODY.length as int32) + typed, plain));
		const rest: int32 = EDITOR_COLUMNS - (EDITOR_KEYWORD.length as int32) -
			(EDITOR_BODY.length as int32) + newline;
		runs.push(editorRun(rest, comment));
	}
	return runs;
}

// 200 lines of 80 columns, three syntax colours per line, a selection over 12 rows and a
// caret at its end: the editor scene P4 closes on and P5's scroll is measured against.
export function editorLabel(s: Scene2D): NodeRef {
	const start: int32 = EDITOR_SELECTION_FIRST_LINE * EDITOR_LINE_UNITS + 6;
	const length: int32 = EDITOR_SELECTION_LINES * EDITOR_LINE_UNITS;
	const editor = s.label(editorText(), 13.0, rgba(1.0, 1.0, 1.0, 1.0)).at(8.0, 8.0);
	editor.setTextRuns(editorRuns(-1));
	editor.setSelectionRange({ start: start, length: length }, rgba(0.30, 0.50, 0.90, 0.45));
	editor.setCursorBlinkTime(0.0);
	editor.setCursorIndex(EDITOR_CARET_INDEX, EDITOR_CARET);
	return editor;
}
