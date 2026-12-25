import { copyFloats, copyWords } from "../wordCopy";
import { UI_WORDS, REC_SPRITE_FLOATS } from "../instanceLayout";
import { VERTEX_FLOATS } from "./rowFields";
import { PaintState, PaintIndex, NO_PAINT } from "./records";
import { DrawContext2D, activeContext } from "./context";
import { growTo, growWords, reserveFloats, reserveWords } from "./grow";

export const NO_REPAINT: int32 = -1;

function growPaint(row: int32): void {
	while ((activeContext.paintStates.length as int32) <= row) {
		activeContext.paintStarts.push(NO_PAINT);
		activeContext.paintEnds.push(NO_PAINT);
		activeContext.paintStates.push(PaintState.Unpainted);
		activeContext.paintSerials.push(0);
	}
}

export function recordPaint(row: int32, start: PaintIndex, end: PaintIndex): void {
	growPaint(row);
	activeContext.paintStarts[row] = start;
	activeContext.paintEnds[row] = end;
	activeContext.paintStates[row] = PaintState.Painted;
	activeContext.paintSerials[row] = activeContext.resetSerial;
}

export function markPaintState(row: int32, state: PaintState): void {
	growPaint(row);
	activeContext.paintStates[row] = state;
	activeContext.paintSerials[row] = activeContext.resetSerial;
}

export function paintStateIn(l: DrawContext2D, row: int32): PaintState {
	if (row >= (l.paintStates.length as int32) || l.paintSerials[row] != l.resetSerial) {
		return PaintState.Unpainted;
	}
	return l.paintStates[row];
}

export function paintStateOf(row: int32): PaintState { return paintStateIn(activeContext, row); }

export function paintStartOf(row: int32): PaintIndex { return activeContext.paintStarts[row]; }

export function paintEndOf(row: int32): PaintIndex { return activeContext.paintEnds[row]; }

// Grown in place and never shrunk, so a frame that peaked once does not reallocate again.
let spliceSource: DrawContext2D | null = null;

export function setSpliceSource(old: DrawContext2D | null): void { spliceSource = old; }

export function currentSpliceSource(): DrawContext2D | null { return spliceSource; }

// A splice writes about what the list before it holds.
export function reserveAsIn(old: DrawContext2D): void {
	reserveWords(activeContext.uiInstances, old.uiInstanceTotal * UI_WORDS);
	reserveFloats(activeContext.spriteInstances, old.spriteInstanceTotal * REC_SPRITE_FLOATS);
	reserveFloats(activeContext.points, old.pointTotal * VERTEX_FLOATS);
	reserveWords(activeContext.indices, old.vertexTotal);
}

export function copyUiInstances(old: DrawContext2D, first: int32, count: int32): void {
	if (count <= 0) { return; }
	const to: int32 = activeContext.uiInstanceTotal * UI_WORDS;
	growWords(activeContext.uiInstances, to + count * UI_WORDS);
	copyWords(activeContext.uiInstances, to, old.uiInstances, first * UI_WORDS, count * UI_WORDS);
	activeContext.uiInstanceTotal = activeContext.uiInstanceTotal + count;
	activeContext.uiCopied = activeContext.uiCopied + count;
}

export function copyPainted(old: DrawContext2D, a: PaintIndex, b: PaintIndex): void {
	copyUiInstances(old, a.uiInstances, b.uiInstances - a.uiInstances);
	const sprites: int32 = b.spriteInstances - a.spriteInstances;
	if (sprites > 0) {
		const to: int32 = activeContext.spriteInstanceTotal * REC_SPRITE_FLOATS;
		const from: int32 = a.spriteInstances * REC_SPRITE_FLOATS;
		growTo(activeContext.spriteInstances, to + sprites * REC_SPRITE_FLOATS);
		copyFloats(activeContext.spriteInstances, to, old.spriteInstances, from,
			sprites * REC_SPRITE_FLOATS);
		activeContext.spriteInstanceTotal = activeContext.spriteInstanceTotal + sprites;
	}
	const vertices: int32 = b.vertices - a.vertices;
	if (vertices > 0) {
		const shift: int32 = activeContext.pointTotal - a.points;
		const points: int32 = b.points - a.points;
		const to: int32 = activeContext.pointTotal * VERTEX_FLOATS;
		growTo(activeContext.points, to + points * VERTEX_FLOATS);
		copyFloats(activeContext.points, to, old.points, a.points * VERTEX_FLOATS,
			points * VERTEX_FLOATS);
		activeContext.pointTotal = activeContext.pointTotal + points;
		const at: int32 = activeContext.vertexTotal;
		growWords(activeContext.indices, at + vertices);
		for (let k: int32 = 0; k < vertices; k++) {
			activeContext.indices[at + k] =
				((old.indices[a.vertices + k] as int32) + shift) as uint32;
		}
		activeContext.vertexTotal = at + vertices;
	}
}
