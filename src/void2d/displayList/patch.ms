import { copyFloats, copyWords } from "../wordCopy";
import { UI_WORDS, REC_SPRITE_FLOATS } from "../instanceLayout";
import { VERTEX_FLOATS } from "./rowFields";
import { PaintIndex } from "./records";
import { NO_WATCHED_ROW, activeContext } from "./context";
import { growTo, growWords } from "./grow";

export function limitWrites(end: PaintIndex): void {
	activeContext.limited = true;
	activeContext.writesRefused = false;
	activeContext.limit = end;
	activeContext.spill = activeContext.paintEnd;
}

export function unlimitWrites(): void { activeContext.limited = false; }

export function writesLimited(): boolean { return activeContext.limited; }

export function refuseWrites(): void { activeContext.writesRefused = true; }

export function writesRefused(): boolean { return activeContext.writesRefused; }

export function uiWritesSpilled(): boolean {
	return activeContext.limited && activeContext.uiInstanceTotal > activeContext.limit.uiInstances;
}

export function uploaded(): void {
	activeContext.uploadAll = false;
	activeContext.dirtyVertices = false;
	activeContext.dirtySprites = false;
	activeContext.dirtyUiTotal = 0;
}

export function saveRange(a: PaintIndex, b: PaintIndex): void {
	const ui: int32 = (b.uiInstances - a.uiInstances) * UI_WORDS;
	const sprites: int32 = (b.spriteInstances - a.spriteInstances) * REC_SPRITE_FLOATS;
	const points: int32 = (b.points - a.points) * VERTEX_FLOATS;
	const indices: int32 = b.vertices - a.vertices;
	growWords(activeContext.savedUi, ui + indices);
	growTo(activeContext.saved, sprites + points);
	if (ui > 0) {
		copyWords(activeContext.savedUi, 0, activeContext.uiInstances, a.uiInstances * UI_WORDS,
			ui);
	}
	if (sprites > 0) {
		copyFloats(activeContext.saved, 0, activeContext.spriteInstances,
			a.spriteInstances * REC_SPRITE_FLOATS, sprites);
	}
	if (points > 0) {
		copyFloats(activeContext.saved, sprites, activeContext.points, a.points * VERTEX_FLOATS,
			points);
	}
	if (indices > 0) {
		copyWords(activeContext.savedUi, ui, activeContext.indices, a.vertices, indices);
	}
}

function recordDiffers<T>(
	a: Readonly<Span<T>>, aAt: int32, b: Readonly<Span<T>>, bAt: int32, stride: int32,
): boolean {
	for (let f: int32 = 0; f < stride; f++) {
		if (a[aAt + f] != b[bAt + f]) { return true; }
	}
	return false;
}

function firstDiff<T>(
	a: Readonly<Span<T>>, aAt: int32, b: Readonly<Span<T>>, bAt: int32, records: int32,
	stride: int32,
): int32 | null {
	for (let r: int32 = 0; r < records; r++) {
		if (recordDiffers(a, aAt + r * stride, b, bAt + r * stride, stride)) { return r; }
	}
	return null;
}

function lastDiff<T>(
	a: Readonly<Span<T>>, aAt: int32, b: Readonly<Span<T>>, bAt: int32, records: int32,
	stride: int32,
): int32 {
	for (let r: int32 = records - 1; r >= 0; r--) {
		if (recordDiffers(a, aAt + r * stride, b, bAt + r * stride, stride)) { return r; }
	}
	console.log("void2d: lastDiff found no differing record after firstDiff found one");
	unreachable;
}

export function addDirtyUi(from: int32, to: int32): void {
	const pairs: int32 = activeContext.dirtyUiTotal;
	if (pairs > 0 && activeContext.dirtyUi[pairs * 2 - 1] == from) {
		activeContext.dirtyUi[pairs * 2 - 1] = to;
		return;
	}
	while ((activeContext.dirtyUi.length as int32) < (pairs + 1) * 2) {
		activeContext.dirtyUi.push(0);
	}
	activeContext.dirtyUi[pairs * 2] = from;
	activeContext.dirtyUi[pairs * 2 + 1] = to;
	activeContext.dirtyUiTotal = pairs + 1;
}

const NOTE_WORD_INDEX_MAX: int64 = 2147483647;

export function beginSegments(a: PaintIndex): void {
	activeContext.segmented = true;
	activeContext.segmentStart = a.uiInstances;
}

export function endSegments(a: PaintIndex, b: PaintIndex): void {
	activeContext.segmented = false;
	const written: int32 = Math.min(activeContext.uiInstanceTotal, b.uiInstances);
	if (written > activeContext.segmentStart) {
		addDirtyUi(activeContext.segmentStart, written);
	}
	if (b.spriteInstances > a.spriteInstances) { activeContext.dirtySprites = true; }
	if (b.vertices > a.vertices) { activeContext.dirtyVertices = true; }
}

export function noteRange(a: PaintIndex, b: PaintIndex): void {
	if (b.uiInstances > a.uiInstances) {
		const uiEnd: int64 = (b.uiInstances as int64) * UI_WORDS;
		const savedUiEnd: int64 =
			((b.uiInstances as int64) - (a.uiInstances as int64)) * UI_WORDS;
		if (a.uiInstances < 0 || uiEnd > NOTE_WORD_INDEX_MAX ||
			savedUiEnd > NOTE_WORD_INDEX_MAX || uiEnd > activeContext.uiInstances.length ||
			savedUiEnd > activeContext.savedUi.length) {
			console.log("void2d: incomplete or unaddressable UI span in noteRange");
			unreachable;
		}
	}
	const ui: int32 = b.uiInstances - a.uiInstances;
	if (ui > 0) {
		const live: int32 = a.uiInstances * UI_WORDS;
		const first: int32 | null =
			firstDiff(activeContext.savedUi, 0, activeContext.uiInstances, live, ui, UI_WORDS);
		if (first !== null) {
			const last: int32 =
				lastDiff(activeContext.savedUi, 0, activeContext.uiInstances, live, ui, UI_WORDS);
			addDirtyUi(a.uiInstances + first, a.uiInstances + last + 1);
		}
	}
	const sprites: int32 = (b.spriteInstances - a.spriteInstances) * REC_SPRITE_FLOATS;
	if (sprites > 0 && firstDiff(activeContext.saved, 0, activeContext.spriteInstances,
		a.spriteInstances * REC_SPRITE_FLOATS, sprites, 1) !== null) {
		activeContext.dirtySprites = true;
	}
	const points: int32 = (b.points - a.points) * VERTEX_FLOATS;
	if (points > 0 && firstDiff(activeContext.saved, sprites, activeContext.points,
		a.points * VERTEX_FLOATS, points, 1) !== null) {
		activeContext.dirtyVertices = true;
	}
	const indices: int32 = b.vertices - a.vertices;
	if (indices > 0 && firstDiff(activeContext.savedUi, ui * UI_WORDS, activeContext.indices,
		a.vertices, indices, 1) !== null) {
		activeContext.dirtyVertices = true;
	}
}

export function skipUiInstances(count: int32): void {
	const to: int32 = activeContext.uiInstanceTotal + count;
	if (!activeContext.limited || to > activeContext.limit.uiInstances) {
		console.log("void2d: UI records skipped outside a node's own range");
		unreachable;
	}
	if (activeContext.segmented && activeContext.uiInstanceTotal > activeContext.segmentStart) {
		addDirtyUi(activeContext.segmentStart, activeContext.uiInstanceTotal);
	}
	activeContext.uiInstanceTotal = to;
	activeContext.uiSkipped = activeContext.uiSkipped + count;
	activeContext.segmentStart = to;
}

// A draw that keeps the row an earlier draw pushed, because its value is equal
// (draw.ms setEffect, setShader), reads that row past the node that wrote it.
export function shareEffectRow(row: int32): void {
	shareRow(activeContext.sharedEffects, row);
}

export function shareBlockRow(row: int32): void {
	shareRow(activeContext.sharedBlocks, row);
}

function shareRow(ref shared: Vec<boolean>, row: int32): void {
	while ((shared.length as int32) <= row) { shared.push(false); }
	shared[row] = true;
}

// A recording starts a row unshared. A node repainted in place may rewrite a
// shared row only with the floats it held, because the later nodes that read
// it are not repainted; a new value refuses the patch and the frame records
// again (settleRow).
export function openRow(
	rows: Readonly<Span<float32>>, ref shared: Vec<boolean>, row: int32,
	limit: int32, floats: int32,
): void {
	const marked: boolean = row < (shared.length as int32) && shared[row];
	if (!activeContext.limited) {
		if (marked) { shared[row] = false; }
		return;
	}
	if (!marked || row >= limit) { return; }
	growTo(activeContext.watchedFloats, floats);
	copyFloats(activeContext.watchedFloats, 0, rows, row * floats, floats);
	activeContext.watchedRow = row;
}

export function settleRow(rows: Readonly<Span<float32>>, floats: int32): void {
	const row: int32 = activeContext.watchedRow;
	if (row == NO_WATCHED_ROW) { return; }
	activeContext.watchedRow = NO_WATCHED_ROW;
	if (recordDiffers(rows, row * floats, activeContext.watchedFloats, 0, floats)) {
		activeContext.writesRefused = true;
	}
}
