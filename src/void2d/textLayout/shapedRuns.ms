import { TextStyle } from "../textStyle";
import { Codepoint } from "./codepoints";
import { BidiRuns } from "./layout";

when (voidShaper) {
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

	const OPTIONAL_LIGATURES: string[] = ["liga", "clig", "dlig", "hlig", "calt"];

	export function levelAt(bidi: BidiRuns, k: int32): int32 {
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

	@inline export function shapedRunOf(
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
}
