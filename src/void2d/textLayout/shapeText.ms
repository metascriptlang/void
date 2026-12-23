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
import { NO_GLYPH, LaidGlyph, BidiRuns, ShapedText } from "./layout";
import { TextError, refusedText } from "./refusal";
import { NO_RUN, TextRun, boxesOf } from "./runs";
import { Cell, Extra, UNSHAPED, shapeGroups } from "./shaperCells";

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

function step(
	this cell: Cell,
	codepoint: Codepoint,
	pen: float32,
	style: TextStyle,
	spaced: boolean,
): Step {
	const spacing: float32 = spaced ? style.letterSpacing : 0.0;
	return {
		face: codepoint.face, glyph: cell.glyph, size: codepoint.size * codepoint.scale, x: pen,
		advance: cell.advance, next: pen + cell.advance + spacing,
	};
}

function step(
	this codepoint: Codepoint,
	pen: float32,
	previous: int32,
	previousFace: int32,
	previousRun: int32,
	style: TextStyle,
	stop: float32,
	spaced: boolean,
): Step {
	if (isControl(codepoint.value)) {
		let next: float32 = pen;
		if (codepoint.value == TAB && stop > 0.0) {
			next = ((Math.floor(pen / stop) as float32) + 1.0) * stop;
		}
		return {
			face: codepoint.face, glyph: NO_GLYPH, size: codepoint.size, x: pen, advance: next - pen,
			next: next,
		};
	}
	if (isJoiner(codepoint.value)) {
		const gap: float32 = spaced ? style.letterSpacing : 0.0;
		return {
			face: codepoint.face, glyph: NO_GLYPH, size: codepoint.size, x: pen, advance: 0.0,
			next: pen + gap,
		};
	}
	const face: int32 = codepoint.face;
	const size: float32 = codepoint.size * codepoint.scale;
	let glyph: int32 = glyphIndex(face, codepoint.shown);
	if (glyph == 0 && codepoint.shown != codepoint.value) {
		glyph = glyphIndex(face, codepoint.value);
	}
	let x: float32 = pen;
	const sameRun: boolean = previousFace == face && previousRun == codepoint.run &&
		!codepoint.shapingBreak;
	if (previous >= 0 && sameRun && fontKerns(codepoint.font)) {
		x = pen + glyphKern(face, previous, glyph, size);
	}
	const advance: float32 = glyphAdvance(face, glyph, size);
	const spacing: float32 = spaced ? style.letterSpacing : 0.0;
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
	const accepted = try refusedText(cps, direction);
	const count: int32 = cps.length as int32;
	const units: int32 = count > 0 ? cps[count - 1].unitEnd() : 0;
	if (runs.length > 0) { assignRuns(cps, runs, units); }
	markShapingBreaks(cps, shapingBreaks);
	assignFaces(cps);
	let bidi: BidiRuns = { levels: new Array(0), resets: new Array(0), paragraphs: new Array(0) };
	resolveBidi(cps, direction, bidi);
	const stop: float32 = hasTab(cps) ? style.tabStop() : 0.0;
	let cells: Vec<Cell> = new Array(0);
	let extras: Vec<Extra> = new Array(0);
	shapeGroups(cps, style, bidi, cells, extras);
	let glyphs: Vec<LaidGlyph> = new Array(0);
	let values: Vec<int32> = new Array(0);
	let pen: float32 = 0.0;
	let previous: int32 = NO_GLYPH;
	let previousFace: int32 = -1;
	let previousRun: int32 = NO_RUN;
	let paragraph: int32 = 0;
	for (let i = 0; i < count; i++) {
		const cp: Codepoint = cps[i];
		values.push(cp.value);
		let s: Step = {
			face: cp.face, glyph: NO_GLYPH, size: cp.size, x: pen, advance: 0.0, next: pen,
		};
		let cell: Cell = UNSHAPED;
		const spaced: boolean = (i + 1 >= count || cps[i + 1].clusterStart) && !cp.joining;
		if (cp.box) {
			s.advance = runs[cp.run].box.width;
			s.next = pen + s.advance + (spaced ? style.letterSpacing : 0.0);
		} else if (cp.value != NEWLINE) {
			if (cells.length > 0 && cells[i].shaped) {
				cell = cells[i];
				const own: boolean = spaced && cell.extraTo == cell.extraFrom;
				s = cell.step(cp, pen, style, own);
			} else {
				s = cp.step(pen, previous, previousFace, previousRun, style, stop, spaced);
			}
		}
		glyphs.push({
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
		});
		if (cp.value == NEWLINE) {
			pen = 0.0;
			previous = NO_GLYPH;
			previousFace = -1;
			previousRun = NO_RUN;
			paragraph = paragraph + 1;
			continue;
		}
		pen = s.next;
		previous = s.glyph;
		previousFace = s.face;
		previousRun = cp.run;
		for (let e = cell.extraFrom; e < cell.extraTo; e++) {
			const extra: Extra = extras[e];
			const spacing: float32 = spaced && e + 1 == cell.extraTo ? style.letterSpacing : 0.0;
			values.push(cp.value);
			glyphs.push({
				face: cp.face,
				glyph: extra.glyph,
				size: s.size,
				codepoint: cp.value,
				x: pen,
				advance: extra.advance,
				line: paragraph,
				charIndex: i,
				index: cp.index,
				byteStart: cp.byteStart,
				byteEnd: cp.byteEnd,
				run: cp.run,
				clusterStart: false,
				shapeStart: false,
				offsetX: extra.offsetX,
				offsetY: extra.offsetY,
			});
			pen = pen + extra.advance + spacing;
		}
	}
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
