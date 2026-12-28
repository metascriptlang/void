import { TextStyle } from "../textStyle";
import { TextDirection, possiblyRtl } from "../textDirection";
import { glyphIndex, glyphAdvance, glyphKern } from "../face";
import { fontFace, fontKerns } from "../font";
import { joiningLetter, mirroredValue, resolveText } from "../bidiLayout";
import {
	SPACE,
	NEWLINE,
	TAB,
	Codepoint,
	decodeUtf8,
	isControl,
	isJoiner,
	unitEnd,
	assignRuns,
	markShapingBreaks,
	hasTab,
} from "./codepoints";
import { assignFaces } from "./graphemeFaces";
import { NO_GLYPH, LaidGlyph, BidiRuns, ShapedText, emptyBidiRuns } from "./layout";
import { TextError, refusedText } from "./refusal";
import { NO_RUN, TextRun, boxesOf } from "./runs";
import { Cell, Extra, UNSHAPED, shapeGroups } from "./shaperCells";

when (emcc || js) {
	import { cellBrowserEmoji } from "./browserEmoji";
}

export const TAB_STOP_SPACES: int32 = 8;

struct Step {
	face: int32;
	glyph: int32;
	size: float32;
	x: float32;
	advance: float32;
	next: float32;
}

function tabStop(this style: TextStyle): float32 {
	const primary: int32 = fontFace(style.font);
	const space: float32 = glyphAdvance(primary, glyphIndex(primary, SPACE), style.size);
	return (TAB_STOP_SPACES as float32) * space;
}

struct Pen {
	x: float32;
	glyph: int32;
	face: int32;
	run: int32;
}

const PARAGRAPH_PEN: Pen = { x: 0.0, glyph: NO_GLYPH, face: -1, run: NO_RUN };

function boxStep(
	this codepoint: Codepoint, pen: Pen, width: float32, style: TextStyle, spaced: boolean,
): Step {
	const spacing: float32 = spaced ? style.letterSpacing : 0.0;
	return {
		face: codepoint.face, glyph: NO_GLYPH, size: codepoint.size, x: pen.x, advance: width,
		next: pen.x + width + spacing,
	};
}

function step(
	this cell: Cell, codepoint: Codepoint, pen: Pen, style: TextStyle, spaced: boolean,
): Step {
	const last: boolean = cell.extraTo == cell.extraFrom;
	const spacing: float32 = spaced && last ? style.letterSpacing : 0.0;
	return {
		face: codepoint.face, glyph: cell.glyph, size: codepoint.size * codepoint.scale, x: pen.x,
		advance: cell.advance, next: pen.x + cell.advance + spacing,
	};
}

function step(
	this codepoint: Codepoint, pen: Pen, style: TextStyle, stop: float32, spaced: boolean,
): Step {
	const spacing: float32 = spaced ? style.letterSpacing : 0.0;
	if (isControl(codepoint.value)) {
		let next: float32 = pen.x;
		if (codepoint.value == TAB && stop > 0.0) {
			next = ((Math.floor(pen.x / stop) as float32) + 1.0) * stop;
		}
		return {
			face: codepoint.face, glyph: NO_GLYPH, size: codepoint.size, x: pen.x,
			advance: next - pen.x, next: next,
		};
	}
	if (isJoiner(codepoint.value)) {
		return {
			face: codepoint.face, glyph: NO_GLYPH, size: codepoint.size, x: pen.x, advance: 0.0,
			next: pen.x + spacing,
		};
	}
	const face: int32 = codepoint.face;
	const size: float32 = codepoint.size * codepoint.scale;
	let glyph: int32 = glyphIndex(face, codepoint.shown);
	if (glyph == 0 && codepoint.shown != codepoint.value) {
		glyph = glyphIndex(face, codepoint.value);
	}
	let x: float32 = pen.x;
	const sameRun: boolean = pen.face == face && pen.run == codepoint.run &&
		!codepoint.shapingBreak;
	if (pen.glyph >= 0 && sameRun && fontKerns(codepoint.font)) {
		x = pen.x + glyphKern(face, pen.glyph, glyph, size);
	}
	const advance: float32 = glyphAdvance(face, glyph, size);
	return {
		face: face, glyph: glyph, size: size, x: x, advance: advance, next: x + advance + spacing,
	};
}

function mayBeRightToLeft(cps: Readonly<Span<Codepoint>>, direction: TextDirection): boolean {
	if (direction == TextDirection.Rtl) { return true; }
	for (const cp of cps) {
		if (possiblyRtl(cp.value)) { return true; }
	}
	return false;
}

function resolveBidi(
	cps: Span<Codepoint>, direction: TextDirection, ref bidi: BidiRuns,
): void {
	if (!mayBeRightToLeft(cps, direction)) { return; }
	let values: Vec<int32> = new Array(0);
	for (const cp of cps) { values.push(cp.value); }
	resolveText(values, direction, bidi.levels, bidi.resets, bidi.paragraphs);
	for (let i = 0; i < (cps.length as int32); i++) {
		if ((bidi.levels[i] & 1) == 1) { cps[i].shown = mirroredValue(cps[i].value); }
		cps[i].joining = joiningLetter(cps[i].value);
	}
}

function layGlyphs(
	cps: Readonly<Span<Codepoint>>,
	cells: Readonly<Span<Cell>>,
	extras: Readonly<Span<Extra>>,
	runs: Readonly<Span<TextRun>>,
	style: TextStyle,
	stop: float32,
	ref glyphs: Vec<LaidGlyph>,
	ref values: Vec<int32>,
): void {
	const count: int32 = cps.length as int32;
	let pen: Pen = PARAGRAPH_PEN;
	let paragraph: int32 = 0;
	let at: int32 = 0;
	glyphs.length = count + (extras.length as int32);
	values.length = glyphs.length;
	for (let i = 0; i < count; i++) {
		const cp: Codepoint = cps[i];
		const cell: Cell = cells.length > 0 ? cells[i] : UNSHAPED;
		const spaced: boolean = (i + 1 >= count || cps[i + 1].clusterStart) && !cp.joining;
		const s: Step = cp.box
			? cp.boxStep(pen, runs[cp.run].box.width, style, spaced)
			: cell.shaped
				? cell.step(cp, pen, style, spaced)
				: cp.step(pen, style, stop, spaced);
		const own: LaidGlyph = {
			face: s.face,
			glyph: s.glyph,
			size: s.size,
			codepoint: cp.value,
			x: s.x,
			advance: s.advance,
			line: paragraph,
			charIndex: i,
			index: cp.index,
			byteStart: cp.byteStart,
			byteEnd: cp.byteEnd,
			run: cp.run,
			clusterStart: cp.clusterStart,
			shapeStart: cell.shapeStart,
			offsetX: cell.offsetX,
			offsetY: cell.offsetY,
		};
		glyphs[at] = own;
		values[at] = cp.value;
		at++;
		if (cp.value == NEWLINE) {
			pen = PARAGRAPH_PEN;
			paragraph = paragraph + 1;
			continue;
		}
		pen = { x: s.next, glyph: s.glyph, face: s.face, run: cp.run };
		for (let e = cell.extraFrom; e < cell.extraTo; e++) {
			const extra: Extra = extras[e];
			const spacing: float32 = spaced && e + 1 == cell.extraTo ? style.letterSpacing : 0.0;
			glyphs[at] = {
				...own,
				glyph: extra.glyph,
				x: pen.x,
				advance: extra.advance,
				clusterStart: false,
				shapeStart: false,
				offsetX: extra.offsetX,
				offsetY: extra.offsetY,
			};
			values[at] = cp.value;
			at++;
			pen.x = pen.x + extra.advance + spacing;
		}
	}
	glyphs.length = at;
	values.length = at;
}

let shapeCalls: int32 = 0;

export function shapeTextCalls(): int32 {
	return shapeCalls;
}

// Shapes once: one slot per codepoint, x measured from the start of its paragraph. A width,
// alignment or truncation change wraps these again without a glyph lookup (GPUI.md:49).
export function shapeText(
	text: string,
	style: TextStyle,
	runs: Readonly<Span<TextRun>>,
	shapingBreaks: Readonly<Span<int32>>,
	direction: TextDirection = TextDirection.Auto,
): Result<ShapedText, TextError> {
	shapeCalls = shapeCalls + 1;
	let cps: Vec<Codepoint> = decodeUtf8(text, style);
	const accepted = try refusedText(cps);
	const count: int32 = cps.length as int32;
	const units: int32 = count > 0 ? cps[count - 1].unitEnd() : 0;
	if (runs.length > 0) { assignRuns(cps, runs, units); }
	markShapingBreaks(cps, shapingBreaks);
	assignFaces(cps);
	let bidi: BidiRuns = emptyBidiRuns();
	resolveBidi(cps, direction, bidi);
	const stop: float32 = hasTab(cps) ? style.tabStop() : 0.0;
	let cells: Vec<Cell> = new Array(0);
	let extras: Vec<Extra> = new Array(0);
	shapeGroups(cps, style, bidi, cells, extras);
	when (emcc || js) { cellBrowserEmoji(cps, cells); }
	let glyphs: Vec<LaidGlyph> = new Array(0);
	let values: Vec<int32> = new Array(0);
	layGlyphs(cps, cells, extras, runs, style, stop, glyphs, values);
	return Result.ok({
		glyphs: glyphs,
		boxes: boxesOf(runs),
		values: values,
		breaks: new Array(0),
		ellipsis: new Array(0),
		units: units,
		bytes: count > 0 ? cps[count - 1].byteEnd : 0,
		style: style,
		tabStop: stop,
		bidi: bidi,
	});
}
