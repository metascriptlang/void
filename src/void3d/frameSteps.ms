// Off until a bench calls timeFrameSteps(true): prepareFrame runs these every frame, so off they
// must read no clock.

export const STEP_PICK_LODS: int32 = 0;
export const STEP_CHECK_ITEMS: int32 = 1;
export const STEP_FRAME_BLOCKS: int32 = 2;
export const STEP_COLLECT: int32 = 3;
export const STEP_SORT_OPAQUE: int32 = 4;
export const STEP_SORT_OTHERS: int32 = 5;
export const STEP_STAGE_CUT: int32 = 6;
export const STEP_STAGE_ROWS: int32 = 7;
export const STEP_APPEND_ROWS: int32 = 8;
export const STEP_DRAW_LOOP: int32 = 9;
export const STEP_SHADOW_PASS: int32 = 10;
export const STEP_SHADOW_SETUP: int32 = 11;
export const STEP_SHADOW_CASTERS: int32 = 12;
export const STEP_BEGIN_FRAME: int32 = 13;
export const STEP_SHADOW_CULL: int32 = 14;
export const STEP_SKIN_MOVED: int32 = 15;
export const STEP_SKIN_POSE: int32 = 16;
export const STEP_SKIN_BOUNDS: int32 = 17;
export const STEP_COUNT: int32 = 18;

let timing: boolean = false;
let spent: Vec<float64> = [];

export function timeFrameSteps(on: boolean): void {
	timing = on;
	while ((spent.length as int32) < STEP_COUNT) { spent.push(0.0); }
}

export function stepClock(): float64 {
	return timing ? performance.now() : 0.0;
}

export function endStep(step: int32, start: float64): float64 {
	if (!timing) { return 0.0; }
	const now: float64 = performance.now();
	spent[step] = spent[step] + (now - start);
	return now;
}

export function stepSpent(step: int32): float64 {
	return spent[step];
}

export function clearFrameSteps(): void {
	for (let i = 0; i < (spent.length as int32); i++) { spent[i] = 0.0; }
}
