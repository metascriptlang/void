import { stop } from "../types.ms";

// The screen's quarter turn as the backend applies it, ANGLE's pre-rotation (ContextVk.cpp:5353-5380,
// DriverUniforms.h:152-215 @dd43f14): programs, viewports and scissors stay upright, `width` x `height`.
export struct ScreenTurn {
	degrees: int32;
	width: int32;
	height: int32;
}

export struct TurnedRect {
	x: float32;
	y: float32;
	width: float32;
	height: float32;
}

export const UPRIGHT: ScreenTurn = { degrees: 0, width: 0, height: 0 };
export const TURN_WORDS: int32 = 6;

export function quarterTurn(degrees: int32): boolean { return degrees == 90 || degrees == 270; }

// The rows of the 2x2 printSpirv's screenTurn takes a swapchain pixel to an upright one with, then its origin.
export function turnWords(turn: ScreenTurn): Vec<float32> {
	const w = turn.width as float32;
	const h = turn.height as float32;
	return match (turn.degrees) {
		0 => [1.0, 0.0, 0.0, 1.0, 0.0, 0.0],
		90 => [0.0, 1.0, -1.0, 0.0, 0.0, h],
		180 => [-1.0, 0.0, 0.0, -1.0, w, h],
		270 => [0.0, -1.0, 1.0, 0.0, w, 0.0],
		_ => { stop(`vulkan: the swapchain is turned ${turn.degrees} degrees, which is no quarter turn`); },
	};
}

export function turned(this turn: ScreenTurn, x: float32, y: float32, width: float32, height: float32): TurnedRect {
	const w = turn.width as float32;
	const h = turn.height as float32;
	if (turn.degrees == 90) { return { x: h - y - height, y: x, width: height, height: width }; }
	if (turn.degrees == 180) { return { x: w - x - width, y: h - y - height, width: width, height: height }; }
	if (turn.degrees == 270) { return { x: y, y: w - x - width, width: height, height: width }; }
	return { x: x, y: y, width: width, height: height };
}
