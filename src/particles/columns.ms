// The particle columns T0 and both executors share: column c of slot i is data[c * stride + i].

// In T0 the first `count` slots are live, oldest first.
export const POS_X: int32 = 0;
export const POS_Y: int32 = 1;
export const POS_Z: int32 = 2;
export const VEL_X: int32 = 3;
export const VEL_Y: int32 = 4;
export const VEL_Z: int32 = 5;
// Unity's totalVelocity: stored plus animated, before speedModifier scales the displacement.
export const MOVE_X: int32 = 6;
export const MOVE_Y: int32 = 7;
export const MOVE_Z: int32 = 8;
export const AGE: int32 = 9;
export const LIFETIME: int32 = 10;
export const START_SIZE_X: int32 = 11;
export const START_SIZE_Y: int32 = 12;
export const START_SIZE_Z: int32 = 13;
export const SIZE_X: int32 = 14;
export const SIZE_Y: int32 = 15;
export const SIZE_Z: int32 = 16;
// Radians, integrated from the start rotation by the angular velocity of each step.
export const ROT_X: int32 = 17;
export const ROT_Y: int32 = 18;
export const ROT_Z: int32 = 19;
export const START_R: int32 = 20;
export const START_G: int32 = 21;
export const START_B: int32 = 22;
export const START_A: int32 = 23;
export const COLOR_R: int32 = 24;
export const COLOR_G: int32 = 25;
export const COLOR_B: int32 = 26;
export const COLOR_A: int32 = 27;
// The texture sheet frame index, a whole number stored as float.
export const FRAME: int32 = 28;
export const CUSTOM1_X: int32 = 29;
export const CUSTOM2_X: int32 = 33;
// The seconds a particle born this step still has to simulate; -1 once it has, and on the GPU
// target NO_PARTICLE in a slot that holds none.
export const PENDING: int32 = 37;
export const NO_PARTICLE: float32 = -2.0;
// Each Birth sub-emitter's emission carry for this parent particle (Unity's m_EmitAccumulator0/1).
export const BIRTH_CARRY: int32 = 38;
export const MAX_BIRTH_LINKS: int32 = 2;
// Which Ribbon trail the particle joins: its emission number modulo the ribbon count.
export const RIBBON: int32 = 40;
export const PARTICLE_COLUMNS: int32 = 41;
export const COLUMN_PAD: int32 = 32;
// An event's rows, T0's ParticleEvent: (from, seconds left in the step), (position, age fraction),
// (velocity, kind), colour, (size, slot), (rotation, seed's low half), (normal, seed's high half).
export const EVENT_ROWS: int32 = 7;

// A capacity rounded to a 64-byte line, moved off a multiple of 256 floats: 41 columns that each
// start at one 4 KiB page offset ran the update 3x slower on Zen2 (capacity 110592, measured
// 2026-10-29).
export function columnStride(capacity: int32): int32 {
	const lined: int32 = (capacity + 15) & ~15;
	return lined % 256 == 0 ? lined + 16 : lined;
}
