when (c && (macos || ios)) {
	import { void2dPlatformShape } from "../platformFace.h";
	import { ShapeDirection, ShapedGlyph } from "./types";

	export enum CoreTextFault { Overflow, Substituted, Failed }

	function faultOf(status: int32): CoreTextFault {
		return match (status) {
			-1 => CoreTextFault.Overflow,
			-2 => CoreTextFault.Substituted,
			_ => CoreTextFault.Failed,
		};
	}

	function shapeSegment(
		platform: Ptr<void>,
		input: int32[],
		from: int32,
		to: int32,
		direction: ShapeDirection,
		run: int32,
		shaped: ShapedGlyph[],
	): Result<void, CoreTextFault> {
		const n: int32 = to - from;
		const capacity: int32 = 2 * n + 8;
		let cps: int32[] = input.slice(from, to);
		let glyphs: int32[] = new Array<int32>(capacity);
		let advances: int32[] = new Array<int32>(capacity);
		let offsetsX: int32[] = new Array<int32>(capacity);
		let offsetsY: int32[] = new Array<int32>(capacity);
		let indices: int32[] = new Array<int32>(capacity);
		const total: int32 = void2dPlatformShape(
			platform, cps[0], n, capacity, (glyphs as Span<int32>) as Ptr<int32>,
			(advances as Span<int32>) as Ptr<int32>, (offsetsX as Span<int32>) as Ptr<int32>,
			(offsetsY as Span<int32>) as Ptr<int32>, (indices as Span<int32>) as Ptr<int32>,
		);
		if (total < 0) { return Result.err(faultOf(total)); }
		for (let j: int32 = 0; j < total; j++) {
			const at: int32 = direction == ShapeDirection.Rtl ? total - 1 - j : j;
			const origin: int32 = from + indices[at];
			shaped.push({
				glyph: glyphs[at],
				advanceX: advances[at],
				advanceY: 0,
				offsetX: offsetsX[at],
				offsetY: offsetsY[at],
				index: origin,
				codepoint: input[origin],
				direction,
				run,
			});
		}
		return Result.ok(null);
	}

	export function shapeWithCoreText(
		platform: Ptr<void>,
		input: int32[],
		breaks: boolean[],
		direction: ShapeDirection,
		shaped: ShapedGlyph[],
	): Result<void, CoreTextFault> {
		const count = input.length as int32;
		let from: int32 = 0;
		for (let run: int32 = 0; from < count; run++) {
			let to: int32 = from + 1;
			while (to < count && !breaks[to]) { to++; }
			try shapeSegment(platform, input, from, to, direction, run, shaped);
			from = to;
		}
		return Result.ok(null);
	}
}
