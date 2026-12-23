export enum ShapeDirection {
	Unknown,
	Ltr,
	Rtl,
}

export struct ShapedGlyph {
	glyph: int32;
	advanceX: int32;
	advanceY: int32;
	offsetX: int32;
	offsetY: int32;
	index: int32;
	codepoint: int32;
	direction: ShapeDirection;
	run: int32;
}
