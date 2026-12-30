export {
	NO_LABEL_TEXT,
	TextRegime,
	PlacedGlyph,
	PlacedLine,
	NOT_EMITTED,
	LineEmitKey,
	NO_LINE_EMIT_KEY,
	DecorationKind,
	Decoration,
	TextHighlight,
	HighlightSpan,
	LabelText,
	NO_CURSOR,
	CURSOR_WIDTH,
	CURSOR_BLINK_TIME,
} from "./labelText/records";
export {
	glyphAtlas,
	firstGlyphPageHandle,
	glyphPageHandle,
	glyphPageKind,
	beginGlyphFrame,
	markGlyphPageDrawn,
	glyphRasterizations,
	glyphRefusals,
	glyphRefusalReports,
} from "./labelText/atlas";
export {
	labelTexts,
	allocateLabelText,
	releaseLabelGlyphs,
	releaseLabelText,
} from "./labelText/table";
export { baselineOn } from "./labelText/gridBaseline";
export { fontsChanged, shapeLabel } from "./labelText/shaping";
export {
	setLabelRuns,
	setLabelShapingBreaks,
	setLabelCellWidths,
	setLabelConstraintWidths,
	setLabelDirection,
	labelDirection,
	labelRefusal,
	setLabelOutline,
	setLabelLines,
	labelLines,
} from "./labelText/settings";
export {
	setLabelSelection,
	setLabelHighlights,
	highlighted,
	highlightColor,
	EMPTY_ROW_WIDTH,
	rowEnd,
	refreshSelection,
} from "./labelText/highlights";
export {
	setLabelCursor,
	setLabelBlinkTime,
	advanceBlink,
	cursorShown,
	blinkDueSeconds,
} from "./labelText/caret";
export { uvRect } from "./labelText/glyphs";
export {
	fraction,
	isPixelExact,
	setSdfRegime,
	translationOnly,
	regimeOf,
	placeLabel,
} from "./labelText/placement";
