export type FontId = distinct int32;
@delegate export function `==`(this a: FontId, b: FontId): boolean;
export const DEFAULT_FONT: FontId = 0 as FontId;

export enum Align {
	Left,
	Right,
	Center,
	MultilineRight,
	MultilineCenter,
}

export struct TextStyle {
	font: FontId;
	size: float32;
	letterSpacing: float32;
	lineSpacing: float32;
	lineHeight: float32;
	maxWidth: float32;
	align: Align;
}
