import { TextStyle } from "../textStyle";
import { DecorationMetrics } from "../face";
import { TextBox } from "./runs";

export const NO_GLYPH: int32 = -1;

export struct LaidGlyph {
	face: int32;
	glyph: int32;
	size: float32;
	codepoint: int32;
	x: float32;
	advance: float32;
	line: int32;
	charIndex: int32;
	index: int32;
	byteStart: int32;
	byteEnd: int32;
	run: int32;
	clusterStart: boolean;
	shapeStart: boolean;
	offsetX: float32;
	offsetY: float32;
}

export struct LineBox {
	firstGlyph: int32;
	glyphCount: int32;
	x: float32;
	top: float32;
	baseline: float32;
	height: float32;
	width: float32;
	charStart: int32;
	charEnd: int32;
	indexStart: int32;
	indexEnd: int32;
	byteStart: int32;
	byteEnd: int32;
}

export struct BidiRuns {
	levels: Vec<int32>;
	resets: Vec<int32>;
	paragraphs: Vec<int32>;
}

export struct LayoutBidi {
	levels: Vec<int32>;
	resets: Vec<int32>;
	logicalX: Vec<float32>;
	lineLevels: Vec<int32>;
}

export function emptyBidiRuns(): BidiRuns {
	return { levels: new Array(0), resets: new Array(0), paragraphs: new Array(0) };
}

export function emptyLayoutBidi(): LayoutBidi {
	return {
		levels: new Array(0), resets: new Array(0), logicalX: new Array(0),
		lineLevels: new Array(0),
	};
}

export function clear(this ref bidi: LayoutBidi): void {
	bidi.levels.length = 0;
	bidi.resets.length = 0;
	bidi.logicalX.length = 0;
	bidi.lineLevels.length = 0;
}

export struct TextLayout {
	glyphs: Vec<LaidGlyph>;
	bidi: LayoutBidi;
	lines: Vec<LineBox>;
	ascent: float32;
	descent: float32;
	lineHeight: float32;
	width: float32;
	height: float32;
	decoration: DecorationMetrics;
}

export interface ShapedText {
	glyphs: Vec<LaidGlyph>;
	boxes: Vec<TextBox>;
	values: Vec<int32>;
	breaks: Vec<boolean>;
	ellipsis: Vec<LaidGlyph>;
	units: int32;
	bytes: int32;
	style: TextStyle;
	tabStop: float32;
	bidi: BidiRuns;
}
