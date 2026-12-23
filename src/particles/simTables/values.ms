// The value a curve of a module gives a particle, by its place in the update kernel's value array.
// A constant is written there by the CPU; only a value that varies is asked for in a loop of the
// kernel, so a system pays for the curves it has and the kernel holds one copy of the evaluation.
export const V_INFLUENCE: int32 = 0;
export const V_FORCE: int32 = 1;
export const V_VELOCITY: int32 = 4;
export const V_ORBITAL: int32 = 7;
export const V_OFFSET: int32 = 10;
export const V_RADIAL: int32 = 13;
export const V_SPEED_SCALE: int32 = 14;
export const V_LIMIT: int32 = 15;
export const V_DRAG: int32 = 18;
export const V_NOISE_STRENGTH: int32 = 19;
export const V_NOISE_POSITION: int32 = 22;
export const V_NOISE_SPIN: int32 = 23;
export const V_NOISE_SIZE: int32 = 24;
export const V_SPIN: int32 = 25;
export const V_FRAME: int32 = 28;
export const V_START_FRAME: int32 = 29;
export const V_SIZE: int32 = 30;
export const V_REMAP: int32 = 33;
// The first of the rows whose constants hold it and V_SPEED_SIZE.
export const SPEED_VALUE_ROW: int32 = 9;
export const V_SPEED_SPIN: int32 = 36;
export const V_SPEED_SIZE: int32 = 39;
export const V_GRAVITY: int32 = 42;
export const V_INHERIT: int32 = 43;
export const V_EXTERNAL: int32 = 44;
export const V_ACCELERATION: int32 = 45;
export const V_BOUNCE: int32 = 48;
export const V_DAMPEN: int32 = 49;
export const V_LOSS: int32 = 50;
export const SIM_VALUES: int32 = 52;
export const SIM_VALUE_ROWS: int32 = 13;

// The same for init's start values.
export const V_LIFETIME: int32 = 0;
export const V_START_SPEED: int32 = 1;
export const V_START_SIZE: int32 = 2;
export const V_START_ROTATION: int32 = 5;
export const V_ARC_SPEED: int32 = 8;
export const V_RADIUS_SPEED: int32 = 9;
export const V_START_INHERIT: int32 = 10;
export const V_LIFETIME_BY_SPEED: int32 = 11;
export const START_VALUES: int32 = 12;
export const START_VALUE_ROWS: int32 = 3;

// The table of a Birth sub-emitter's rates, over time then over distance, read at the parent's age.
export const V_RATE: int32 = 0;
export const V_RATE_BY_DISTANCE: int32 = 1;
export const RATE_VALUES: int32 = 4;
