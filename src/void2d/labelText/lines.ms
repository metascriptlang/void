import { GlyphAtlas, NO_GLYPH_PAGE, release } from "../glyphAtlas";
import { LineShapes, LineWrap, NO_GLYPH } from "../textLayout";
import { Placing, placeGlyphs } from "./glyphs";
import { LabelText, NOT_EMITTED, PlacedGlyph, PlacedLine } from "./records";
import { releasePlacement } from "./table";
import { roomy } from "../roomy";
import { stop } from "../stop";

let previousPlaced: Vec<PlacedGlyph> = [];
let previousLines: Vec<PlacedLine> = [];
const NOT_KEPT: int32 = -1;

// The lines [from, until) are placed again; [oldStart, oldEnd) of the `held` placed glyphs were
// theirs.
export struct Replaced {
	from: int32;
	until: int32;
	oldStart: int32;
	oldEnd: int32;
	held: int32;
	keepsBelow: boolean;
}

export function replaceAll(this entry: LabelText): Replaced {
	entry.releasePlacement();
	return {
		from: 0,
		until: entry.lineShapes.glyphStarts.length as int32,
		oldStart: 0,
		oldEnd: 0,
		held: 0,
		keepsBelow: false,
	};
}

export function replaceChanged(this entry: LabelText, ref placing: Placing): Replaced {
	const lineCount: int32 = entry.lineShapes.glyphStarts.length as int32;
	const heldLines: int32 = entry.placedLines.length as int32;
	let from: int32 = 0;
	while (from < lineCount && from < heldLines && entry.sameWriting(from)) {
		placing.colourGlyphs = placing.colourGlyphs + entry.placedLines[from].colour;
		from = from + 1;
	}
	let until: int32 = lineCount;
	if (heldLines == lineCount) {
		while (until > from && (entry.sameWriting(until - 1) || entry.sameGlyphs(until - 1))) {
			until = until - 1;
			entry.placedLines[until].stamp = entry.lineShapes.written[until].stamp;
			placing.colourGlyphs = placing.colourGlyphs + entry.placedLines[until].colour;
		}
	}
	const keepsBelow: boolean = until < lineCount;
	const heldUntil: int32 = keepsBelow ? until : heldLines;
	const held: int32 = entry.placed.length as int32;
	const oldStart: int32 = from < heldLines ? entry.placedLines[from].first : held;
	const oldEnd: int32 = heldUntil < heldLines ? entry.placedLines[heldUntil].first : held;
	if (oldStart == 0 && !keepsBelow) {
		swap(previousPlaced, entry.placed);
	} else {
		previousPlaced.length = 0;
		for (let k: int32 = oldStart; k < oldEnd; k++) { previousPlaced.push(entry.placed[k]); }
	}
	previousLines.length = 0;
	for (let li: int32 = from; li < heldUntil; li++) { previousLines.push(entry.placedLines[li]); }
	if (!keepsBelow) {
		entry.placed.shrink(oldStart);
		entry.placedLines.shrink(from);
	}
	entry.placedValid = false;
	return {
		from: from,
		until: until,
		oldStart: oldStart,
		oldEnd: oldEnd,
		held: held,
		keepsBelow: keepsBelow,
	};
}

function sameWriting(this entry: LabelText, li: int32): boolean {
	return entry.placedLines[li].stamp == entry.lineShapes.written[li].stamp;
}

// A line below one that changed length is written again, its characters counted from elsewhere, and
// draws what it drew.
function sameGlyphs(this entry: LabelText, li: int32): boolean {
	const shapes: LineShapes = entry.lineShapes;
	const line: PlacedLine = entry.placedLines[li];
	const row: int32 = shapes.rowStarts[li];
	if (line.wrap !== shapes.lines[li].wrap || row >= (entry.layout.lines.length as int32) ||
		line.top != entry.layout.lines[row].top || line.x != entry.layout.lines[row].x) {
		return false;
	}
	const glyphEnd: int32 = li + 1 < (shapes.glyphStarts.length as int32)
		? shapes.glyphStarts[li + 1]
		: entry.layout.glyphs.length as int32;
	let k: int32 = line.first;
	for (let gi: int32 = shapes.glyphStarts[li]; gi < glyphEnd; gi++) {
		if (entry.layout.glyphs[gi].glyph == NO_GLYPH) { continue; }
		if (entry.placed[k].run != entry.layout.glyphs[gi].run) { return false; }
		k = k + 1;
	}
	return true;
}

export function placeLines(
	this entry: LabelText,
	atlas: GlyphAtlas,
	replaced: Replaced,
	ref placing: Placing,
): void {
	const shapes: LineShapes = entry.lineShapes;
	const lineCount: int32 = shapes.glyphStarts.length as int32;
	const ahead: int32 = replaced.keepsBelow ? replaced.held - replaced.oldStart : 0;
	when (!js) {
		if (entry.placed.length == 0) {
			entry.placed.length = roomy(entry.layout.glyphs.length as int32);
			entry.placed.length = 0;
		}
	}
	for (let li: int32 = replaced.from; li < replaced.until; li++) {
		const glyphStart: int32 = shapes.glyphStarts[li];
		const glyphEnd: int32 = li + 1 < lineCount
			? shapes.glyphStarts[li + 1]
			: entry.layout.glyphs.length as int32;
		const rowStart: int32 = shapes.rowStarts[li];
		const hasRow: boolean = rowStart < (entry.layout.lines.length as int32);
		const top: float32 = hasRow ? entry.layout.lines[rowStart].top : 0.0;
		const x: float32 = hasRow ? entry.layout.lines[rowStart].x : 0.0;
		const wrap: LineWrap = shapes.lines[li].wrap;
		const stamp: float64 = shapes.written[li].stamp;
		const first: int32 = (entry.placed.length as int32) - ahead;
		const old: int32 = li - replaced.from;
		if (old < (previousLines.length as int32) && previousLines[old].wrap === wrap &&
			previousLines[old].top == top && previousLines[old].x == x) {
			entry.carryGlyphs(old, replaced.oldStart, glyphStart, glyphEnd);
			placing.colourGlyphs = placing.colourGlyphs + previousLines[old].colour;
			entry.setPlacedLine(li, { ...previousLines[old], stamp: stamp, first: first });
			previousLines[old].first = NOT_KEPT;
			continue;
		}
		const colourBefore: int32 = placing.colourGlyphs;
		entry.placeGlyphs(atlas, glyphStart, glyphEnd, placing);
		entry.setPlacedLine(li, {
			wrap: wrap,
			stamp: stamp,
			top: top,
			x: x,
			first: first,
			count: (entry.placed.length as int32) - ahead - first,
			colour: placing.colourGlyphs - colourBefore,
			emitAt: NOT_EMITTED,
			emitCount: 0,
			emitPage: NO_GLYPH_PAGE,
		});
	}
}

function carryGlyphs(
	this entry: LabelText,
	old: int32,
	oldStart: int32,
	glyphStart: int32,
	glyphEnd: int32,
): void {
	const start: int32 = previousLines[old].first - oldStart;
	let k: int32 = start;
	for (let gi: int32 = glyphStart; gi < glyphEnd; gi++) {
		if (entry.layout.glyphs[gi].glyph == NO_GLYPH) { continue; }
		entry.placed.push({ ...previousPlaced[k], run: entry.layout.glyphs[gi].run });
		k = k + 1;
	}
	if (k - start != previousLines[old].count) {
		stop(`a kept line placed ${previousLines[old].count} glyphs and now draws ${k - start}`);
	}
}

function setPlacedLine(this entry: LabelText, li: int32, line: PlacedLine): void {
	if (li < (entry.placedLines.length as int32)) {
		entry.placedLines[li] = line;
	} else {
		entry.placedLines.push(line);
	}
}

export function settleLines(this entry: LabelText, atlas: GlyphAtlas, replaced: Replaced): void {
	for (const old of previousLines) {
		if (old.first == NOT_KEPT) { continue; }
		const start: int32 = old.first - replaced.oldStart;
		for (let k: int32 = start; k < start + old.count; k++) {
			atlas.release(previousPlaced[k].tile);
		}
	}
	previousLines.length = 0;
	if (replaced.keepsBelow) { entry.moveIntoPlace(replaced); }
}

// The glyphs placed past `held` replace [oldStart, oldEnd); the lines from `until` on keep theirs.
function moveIntoPlace(this entry: LabelText, replaced: Replaced): void {
	const oldStart: int32 = replaced.oldStart;
	const held: int32 = replaced.held;
	const added: int32 = (entry.placed.length as int32) - held;
	const moved: int32 = added - (replaced.oldEnd - oldStart);
	previousPlaced.length = 0;
	for (let k: int32 = held; k < held + added; k++) { previousPlaced.push(entry.placed[k]); }
	if (moved > 0) {
		for (let k: int32 = held - 1; k >= replaced.oldEnd; k--) {
			entry.placed[k + moved] = entry.placed[k];
		}
	} else if (moved < 0) {
		for (let k: int32 = replaced.oldEnd; k < held; k++) {
			entry.placed[k + moved] = entry.placed[k];
		}
	}
	for (let k: int32 = 0; k < added; k++) { entry.placed[oldStart + k] = previousPlaced[k]; }
	entry.placed.shrink(held + moved);
	if (moved == 0) { return; }
	for (let li: int32 = replaced.until; li < (entry.placedLines.length as int32); li++) {
		entry.placedLines[li].first = entry.placedLines[li].first + moved;
	}
}
