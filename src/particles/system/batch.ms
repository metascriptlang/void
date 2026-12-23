import { BATCH } from "../curve";

// What the motion of a step leaves for the passes after it, a column each: the velocity set anew each
// step, the speed modifier, the noise's spin and size, and the age fraction the step began its modules at.
export const KEPT_X: int32 = 0;
export const KEPT_Y: int32 = 1;
export const KEPT_Z: int32 = 2;
export const KEPT_SCALE: int32 = 3;
export const KEPT_SPIN: int32 = 4;
export const KEPT_SIZE: int32 = 5;
export const KEPT_LIFE: int32 = 6;
export const KEPT_COLUMNS: int32 = 7;

@inline export function batchSize(live: int32, at: int32): int32 { return live - at < BATCH ? live - at : BATCH; }
