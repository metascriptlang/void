import { TextStyle } from "../textStyle";
import { Codepoint, isControl, isJoiner } from "./codepoints";
import { NO_GLYPH, BidiRuns } from "./layout";

when (voidShaper) {
	import { glyphScale, glyphEmbolden } from "../face";
	import { FontFeature, fontFeatures } from "../font";
	import {
		SHAPE_BREAK,
		ShapeKey,
		ShapedRun,
		shapeCacheGet,
		shapeCachePut,
		shapeKeyHash,
	} from "../shapeCache";
	import {
		ShapeDirection,
		ShapedGlyph,
		shaperBreak,
		shaperCodepoint,
		shaperEnd,
		shaperFeature,
		shaperGlyph,
		shaperTryBegin,
	} from "../shaper";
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
	const OPTIONAL_LIGATURES: string[] = ["liga", "clig", "dlig", "hlig", "calt"];

	function sameGroup(this a: Codepoint, b: Codepoint): boolean {
		return !isControl(b.value) && !b.box && a.face == b.face && a.scale == b.scale &&
			a.size == b.size &&
			(a.font as int32) == (b.font as int32);
	}

	function levelAt(bidi: BidiRuns, k: int32): int32 {
		return (bidi.levels.length as int32) == 0 ? -1 : bidi.levels[k];
	}

	function directionOf(level: int32): ShapeDirection {
		if (level < 0) { return ShapeDirection.Unknown; }
		return (level & 1) == 1 ? ShapeDirection.Rtl : ShapeDirection.Ltr;
	}

	function segmentStarts(cps: Readonly<Span<Codepoint>>, k: int32): boolean {
		return cps[k].run != cps[k - 1].run || cps[k].shapingBreak;
	}

	function joins(cps: Readonly<Span<Codepoint>>, from: int32, to: int32): boolean {
		for (let k = from; k < to; k++) {
			if (cps[k].joining) { return true; }
		}
		return false;
	}

	function directionName(direction: ShapeDirection): string {
		return match (direction) {
			ShapeDirection.Ltr => "left to right",
			ShapeDirection.Rtl => "right to left",
			ShapeDirection.Unknown => "in no direction",
		};
	}

	function logicalOrder(
		direction: ShapeDirection, total: int32, segmentOf: Readonly<Span<int32>>, segments: int32,
	): Vec<int32> {
		let order: Vec<int32> = new Array(0);
		if (direction != ShapeDirection.Rtl) {
			for (let j = 0; j < total; j++) { order.push(j); }
			return order;
		}
		for (let segment = 0; segment < segments; segment++) {
			for (let j = total - 1; j >= 0; j--) {
				if (segmentOf[shaperGlyph(j).index] == segment) { order.push(j); }
			}
		}
		return order;
	}

	function shapeFresh(
		cps: Readonly<Span<Codepoint>>,
		from: int32,
		key: ShapeKey,
		segmentOf: Readonly<Span<int32>>,
		segments: int32,
		bidi: BidiRuns,
	): Vec<ShapedGlyph> | null {
		const direction: ShapeDirection = key.direction;
		if (!shaperTryBegin(key.face, direction)) { return null; }
		for (const feature of key.features) { shaperFeature(feature.tag, feature.value); }
		for (const value of key.input) {
			if (value == SHAPE_BREAK) {
				shaperBreak();
			} else {
				shaperCodepoint(value);
			}
		}
		const total: int32 = shaperEnd();
		let glyphs: Vec<ShapedGlyph> = new Array(0);
		for (const j of logicalOrder(direction, total, segmentOf, segments)) {
			const g: ShapedGlyph = shaperGlyph(j);
			const expected: ShapeDirection = direction == ShapeDirection.Unknown
				? ShapeDirection.Ltr
				: direction;
			if (g.direction != expected) {
				const at: int32 = cps[from + g.index].index;
				console.log(
					`void2d: the shaper ran the text at UTF-16 index ${at} ` +
					`${directionName(g.direction)} where BiDi resolved ` +
					`level ${levelAt(bidi, from)}`,
				);
				unreachable;
			}
			glyphs.push(g);
		}
		return glyphs;
	}

	function featuresOf(
		cps: Readonly<Span<Codepoint>>, from: int32, to: int32, style: TextStyle,
	): Vec<FontFeature> {
		let features: Vec<FontFeature> = [...fontFeatures(cps[from].font)];
		if (style.letterSpacing != 0.0 && !joins(cps, from, to)) {
			for (const tag of OPTIONAL_LIGATURES) { features.push({ tag: tag, value: 0 }); }
		}
		return features;
	}

	struct GroupInput {
		values: Vec<int32>;
		segmentOf: Vec<int32>;
		segments: int32;
	}

	function inputOf(cps: Readonly<Span<Codepoint>>, from: int32, to: int32): GroupInput {
		let breaks: int32 = 0;
		for (let k = from + 1; k < to; k++) {
			if (segmentStarts(cps, k)) { breaks = breaks + 1; }
		}
		let values: Vec<int32> = new Array<int32>(to - from + breaks);
		let segmentOf: Vec<int32> = new Array<int32>(to - from);
		let segments: int32 = 1;
		let at: int32 = 0;
		for (let k = from; k < to; k++) {
			if (k > from && segmentStarts(cps, k)) {
				values[at] = SHAPE_BREAK;
				at = at + 1;
				segments = segments + 1;
			}
			segmentOf[k - from] = segments - 1;
			values[at] = cps[k].value;
			at = at + 1;
		}
		return { values: values, segmentOf: segmentOf, segments: segments };
	}

	function shapedRunOf(
		cps: Readonly<Span<Codepoint>>, from: int32, to: int32, style: TextStyle, bidi: BidiRuns,
	): ShapedRun | null {
		let input: GroupInput = inputOf(cps, from, to);
		const key: ShapeKey = {
			face: cps[from].face,
			direction: directionOf(levelAt(bidi, from)),
			features: featuresOf(cps, from, to, style),
			input: move input.values,
		};
		const hash: int64 = shapeKeyHash(key);
		const kept: ShapedRun | null = shapeCacheGet(key, hash);
		if (kept != null) { return kept; }
		const fresh: Vec<ShapedGlyph> | null =
			shapeFresh(cps, from, key, input.segmentOf, input.segments, bidi);
		if (fresh == null) { return null; }
		const made: ShapedRun = new ShapedRun();
		made.glyphs = fresh;
		shapeCachePut(key, hash, made);
		return made;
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

	export function shapeGroups(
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
	export function shapeGroups(
		cps: Readonly<Span<Codepoint>>,
		style: TextStyle,
		bidi: BidiRuns,
		ref cells: Vec<Cell>,
		ref extras: Vec<Extra>,
	): void {}
}

