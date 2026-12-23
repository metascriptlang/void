// The salts of the per-particle draws: one stream per property, so adding a module never moves
// another module's values.
export const DRAW_CUSTOM: uint32 = 26;
export const DRAW_START_DELAY: uint32 = 40;
export const DRAW_RATE: uint32 = 41;
export const DRAW_BURST: uint32 = 42;
export const DRAW_NOISE_OFFSET: uint32 = 44;
// Whether a particle carries a light, when the Lights module draws them at random.
export const DRAW_LIGHT: uint32 = 33;
// Which of a Mesh-mode renderer's meshes a particle draws, and its flip along z.
export const DRAW_PHASE: uint32 = 48;
