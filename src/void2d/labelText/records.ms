import { GlyphPage, NO_GLYPH_PAGE } from "../glyphAtlas";
import { Clip, NO_CLIP } from "../displayList";
import { TextDirection } from "../textDirection";
import {
	LineOptions,
	LineShapes,
	LineWrap,
	TextError,
	TextLayout,
	TextRun,
	TextStyle,
	WrapAffinity,
} from "../textLayout";
import { Color, Transform2D } from "../types";

export const NO_LABEL_TEXT: int32 = -1;

export enum TextRegime {
	PixelExact,
	Sdf,
	Bitmap,
}

export struct PlacedGlyph {
	tile: int32;
	page: GlyphPage;
	x: float32;
	y: float32;
	w: float32;
	h: float32;
	u0: float32;
	v0: float32;
	u1: float32;
	v1: float32;
	run: int32;
}

export struct PlacedLine {
	wrap: LineWrap;
	stamp: float64;
	top: float32;
	x: float32;
	first: int32;
	count: int32;
	colour: int32;
	emitAt: int32;
	emitCount: int32;
	emitPage: GlyphPage;
}

export const NOT_EMITTED: int32 = -1;

export struct LineEmitKey {
	world: Transform2D;
	col: Color;
	scale: float32;
	shiftX: float32;
	shiftY: float32;
	context: int32;
	serial: int32;
	clip: Clip;
}

export const NO_LINE_EMIT_KEY: LineEmitKey = {
	world: { a: 0.0, b: 0.0, c: 0.0, d: 0.0, tx: 0.0, ty: 0.0 },
	col: { r: 0.0, g: 0.0, b: 0.0, a: 0.0 },
	scale: 0.0,
	shiftX: 0.0,
	shiftY: 0.0,
	context: -1,
	serial: -1,
	clip: NO_CLIP,
};

export struct PlacementKey {
	a: float32;
	b: float32;
	c: float32;
	d: float32;
	scale: float32;
	fracX: float32;
	fracY: float32;
	outline: float32;
}

export const NO_PLACEMENT_KEY: PlacementKey = {
	a: 0.0, b: 0.0, c: 0.0, d: 0.0, scale: 0.0, fracX: 0.0, fracY: 0.0, outline: 0.0,
};

export enum DecorationKind {
	Background,
	Underline,
	WavyUnderline,
	Strikethrough,
	DoubleUnderline,
	DottedUnderline,
	DashedUnderline,
	Overline,
}

export struct Decoration {
	kind: DecorationKind;
	x: float32;
	y: float32;
	w: float32;
	h: float32;
	color: Color;
	cell: float32;
}

export struct TextHighlight {
	start: int32;
	length: int32;
	color: Color;
}

// What one row shows of a highlight; `highlight` past the last one is the selection. Kept in
// highlight order, then row order.
export struct HighlightSpan {
	highlight: int32;
	row: int32;
	x0: float32;
	x1: float32;
}

export const NO_CURSOR: int32 = -1;
export const CURSOR_WIDTH: float32 = 2.0;
export const CURSOR_BLINK_TIME: float32 = 0.5;

export interface LabelText {
	text: string;
	stale: boolean;
	layout: TextLayout;
	style: TextStyle;
	placed: Vec<PlacedGlyph>;
	placedValid: boolean;
	placementRetryable: boolean;
	coverageInSdf: boolean;
	colourGlyphs: int32;
	regime: TextRegime;
	key: PlacementKey;
	refused: int32;
	runs: Vec<TextRun>;
	decorations: Vec<Decoration>;
	lineShapes: LineShapes;
	shapedText: string;
	shapedWithShaping: boolean;
	reshape: boolean;
	direction: TextDirection;
	textRefused: boolean;
	textRefusal: TextError;
	options: LineOptions;
	shapingBreaks: Vec<int32>;
	cellWidths: Vec<uint8>;
	constraintWidths: Vec<uint8>;
	highlights: Vec<TextHighlight>;
	selection: TextHighlight;
	cursorIndex: int32;
	cursorAffinity: WrapAffinity;
	cursorColor: Color;
	cursorBlinkTime: float32;
	blinkClock: float32;
	rowsXMax: float32;
	selectionStale: boolean;
	highlightSpans: Vec<HighlightSpan>;
	cursorX: float32;
	outlineWidth: float32;
	outlineColor: Color;
	placedOutline: Vec<PlacedGlyph>;
	placedLines: Vec<PlacedLine>;
	emitKey: LineEmitKey;
	linesEmitted: boolean;
	emitRunColours: Vec<Color>;
}
