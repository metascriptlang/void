import { curveOf, MinMaxCurve } from "../curve";
import { Range, rising, zero } from "./values";

export enum TextureSheetMode {
	Grid,
	Sprites,
}

export enum TextureSheetAnimationType {
	WholeSheet,
	SingleRow,
}

export enum TextureSheetRowMode {
	Custom,
	Random,
}

export enum TextureSheetTimeMode {
	Lifetime,
	Speed,
	FPS,
}

// `frameOverTime` and `startFrame` are fractions of the sheet, 0 to 1, as Unity stores them.
export struct TextureSheetAnimationModule {
	enabled: boolean;
	mode: TextureSheetMode;
	numTilesX: int32;
	numTilesY: int32;
	animation: TextureSheetAnimationType;
	rowMode: TextureSheetRowMode;
	rowIndex: int32;
	timeMode: TextureSheetTimeMode;
	frameOverTime: MinMaxCurve;
	startFrame: MinMaxCurve;
	fps: float32;
	speedRange: Range;
	cycleCount: int32;
	flipU: float32;
	flipV: float32;
	spriteCount: int32;
}

export function defaults(this typeof TextureSheetAnimationModule): TextureSheetAnimationModule {
	return {
		enabled: false, mode: TextureSheetMode.Grid, numTilesX: 1, numTilesY: 1,
		animation: TextureSheetAnimationType.WholeSheet, rowMode: TextureSheetRowMode.Custom,
		rowIndex: 0, timeMode: TextureSheetTimeMode.Lifetime,
		frameOverTime: curveOf(1.0, rising()), startFrame: zero(), fps: 30.0,
		speedRange: { min: 0.0, max: 1.0 }, cycleCount: 1, flipU: 0.0, flipV: 0.0,
		spriteCount: 1,
	};
}
