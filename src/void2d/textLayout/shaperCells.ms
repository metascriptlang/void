import { TextStyle } from "../textStyle";
import { Codepoint, isControl, isJoiner } from "./codepoints";
import { NO_GLYPH, BidiRuns } from "./layout";

when (voidShaper) {
	import { glyphScale, glyphEmbolden } from "../face";
	import { ShapedRun } from "../shapeCache";
	import { ShapedGlyph } from "../shaper";
	import { levelAt, shapedRunOf } from "./shapedRuns";
}

export struct Cell {
	shaped: boolean;
	glyph: int32;
	advance: float32;
	offsetX: float32;
	offsetY: float32;
	shapeStart: boolean;
	extraFrom: int32;
	extraTo: int32;
}

export struct Extra {
	glyph: int32;
	advance: float32;
	offsetX: float32;
	offsetY: float32;
}

export const UNSHAPED: Cell = {
	shaped: false, glyph: NO_GLYPH, advance: 0.0, offsetX: 0.0, offsetY: 0.0, shapeStart: true,
	extraFrom: 0, extraTo: 0,
};

let textShaping: boolean = true;

export function setTextShaping(on: boolean): void {
	when (voidShaper) {
		textShaping = on;
	} else {
		if (on) {
			console.log("void2d: text shaping was asked for without -d:voidShaper");
			unreachable;
		}
	}
}

export function textShapingOn(): boolean {
	when (voidShaper) {
		return textShaping;
	} else {
		return false;
	}
}

when (voidShaper) {
	function sameGroup(this a: Codepoint, b: Codepoint): boolean {
		return !isControl(b.value) && !b.box && a.face == b.face && a.scale == b.scale &&
			a.size == b.size &&
			(a.font as int32) == (b.font as int32);
	}

	function shapeGroup(
		cps: Readonly<Span<Codepoint>>,
		from: int32,
		to: int32,
		style: TextStyle,
		bidi: BidiRuns,
		ref cells: Vec<Cell>,
		ref extras: Vec<Extra>,
	): void {
		const run: ShapedRun | null = shapedRunOf(cps, from, to, style, bidi);
		if (run == null) { return; }
		for (let k = from; k < to; k++) {
			cells[k] = { ...UNSHAPED, shaped: true, shapeStart: false };
		}
		fillCells(cps, from, to, run.glyphs, cells, extras);
	}

	function fillCells(
		cps: Readonly<Span<Codepoint>>,
		from: int32,
		to: int32,
		glyphs: Readonly<Span<ShapedGlyph>>,
		ref cells: Vec<Cell>,
		ref extras: Vec<Extra>,
	): void {
		const total: int32 = glyphs.length as int32;
		let tail: Vec<int32> = new Array<int32>(total + 1);
		for (let j = 0; j <= total; j++) { tail[j] = 0x7fffffff; }
		for (let j = total - 1; j >= 0; j--) {
			tail[j] = Math.min(glyphs[j].index, tail[j + 1]);
		}
		const face: int32 = cps[from].face;
		const size: float32 = cps[from].size * cps[from].scale;
		const perUnit: float32 = glyphScale(face, size);
		const bold: float32 = glyphEmbolden(face, size);
		let clusterFirst: int32 = 0;
		let highest: int32 = -1;
		for (let j = 0; j < total; j++) {
			highest = Math.max(highest, glyphs[j].index);
			if (j + 1 < total && highest >= tail[j + 1]) { continue; }
			const lo: int32 = clusterFirst == 0 ? 0 : tail[clusterFirst];
			const hi: int32 = j + 1 == total ? to - from : tail[j + 1];
			fillCluster(
				cps, from, from + lo, from + hi, glyphs[clusterFirst..(j + 1)], perUnit, bold,
				cells, extras,
			);
			clusterFirst = j + 1;
		}
	}

	function inkless(
		cps: Readonly<Span<Codepoint>>, origin: int32, g: ShapedGlyph,
	): boolean {
		return g.advanceX == 0 && isJoiner(cps[origin + g.index].value);
	}

	function shareLigature(
		cps: Readonly<Span<Codepoint>>,
		first: int32,
		end: int32,
		graphemes: int32,
		ligature: ShapedGlyph,
		perUnit: float32,
		bold: float32,
		ref cells: Vec<Cell>,
	): void {
		const share: float32 = advanceOf(ligature, perUnit, bold) / (graphemes as float32);
		cells[first].glyph = ligature.glyph;
		cells[first].offsetX = (ligature.offsetX as float32) * perUnit;
		cells[first].offsetY = -(ligature.offsetY as float32) * perUnit;
		for (let k = first; k < end; k++) {
			if (cps[k].clusterStart) { cells[k].advance = share; }
		}
	}

	function fillCluster(
		cps: Readonly<Span<Codepoint>>,
		origin: int32,
		first: int32,
		end: int32,
		glyphs: Readonly<Span<ShapedGlyph>>,
		perUnit: float32,
		bold: float32,
		ref cells: Vec<Cell>,
		ref extras: Vec<Extra>,
	): void {
		const slots: int32 = end - first;
		const count: int32 = glyphs.length as int32;
		cells[first].shapeStart = true;
		let graphemes: int32 = 0;
		for (let k = first; k < end; k++) {
			if (cps[k].clusterStart) { graphemes = graphemes + 1; }
		}
		if (count == 1 && graphemes > 1) {
			shareLigature(cps, first, end, graphemes, glyphs[0], perUnit, bold, cells);
			return;
		}
		for (let j = 0; j < count; j++) {
			const g: ShapedGlyph = glyphs[j];
			const advance: float32 = advanceOf(g, perUnit, bold);
			const offsetX: float32 = (g.offsetX as float32) * perUnit;
			const offsetY: float32 = -(g.offsetY as float32) * perUnit;
			const glyph: int32 = inkless(cps, origin, g) ? NO_GLYPH : g.glyph;
			if (j < slots) {
				cells[first + j] = {
					...cells[first + j], glyph: glyph, advance: advance, offsetX: offsetX,
					offsetY: offsetY,
				};
				continue;
			}
			if (cells[end - 1].extraTo == cells[end - 1].extraFrom) {
				cells[end - 1].extraFrom = extras.length as int32;
				cells[end - 1].extraTo = extras.length as int32;
			}
			extras.push({ glyph: glyph, advance: advance, offsetX: offsetX, offsetY: offsetY });
			cells[end - 1].extraTo = cells[end - 1].extraTo + 1;
		}
	}

	function advanceOf(g: ShapedGlyph, perUnit: float32, bold: float32): float32 {
		const plain: float32 = (g.advanceX as float32) * perUnit;
		return g.advanceX != 0 ? plain + bold : plain;
	}

	@inline export function shapeGroups(
		cps: Readonly<Span<Codepoint>>,
		style: TextStyle,
		bidi: BidiRuns,
		ref cells: Vec<Cell>,
		ref extras: Vec<Extra>,
	): void {
		if (!textShaping) { return; }
		const count: int32 = cps.length as int32;
		cells = new Array<Cell>(count);
		for (let i = 0; i < count; i++) { cells[i] = UNSHAPED; }
		let from: int32 = 0;
		while (from < count) {
			if (isControl(cps[from].value) || cps[from].box) {
				from = from + 1;
				continue;
			}
			let to: int32 = from + 1;
			while (to < count && cps[from].sameGroup(cps[to]) &&
				levelAt(bidi, from) == levelAt(bidi, to)) {
				to = to + 1;
			}
			shapeGroup(cps, from, to, style, bidi, cells, extras);
			from = to;
		}
	}
} else {
	@inline export function shapeGroups(
		cps: Readonly<Span<Codepoint>>,
		style: TextStyle,
		bidi: BidiRuns,
		ref cells: Vec<Cell>,
		ref extras: Vec<Extra>,
	): void {}
}

