// A lit material's own block (binding=3). The core reads the saturation it applies to the
// material's colour before lighting (0 leaves it alone, -1 is grey) and, at 1 in
// MATERIAL_DOUBLE_SIDED, lights a back face through its reversed normal, and discards a pixel
// whose alpha is below MATERIAL_ALPHA_KILL (material.ms MaterialKind.AlphaKill); a preset may
// give the other floats a meaning of its own (pixelArtRenderer.ms RAMP_LEVELS). At
// MATERIAL_COLOR the colour (gamma-encoded rgba) the surface is multiplied by, Heaps' BaseMesh
// `color` and Bevy's `base_color`: white leaves it alone, and a block of zeros draws black.
export const MATERIAL_UNIFORM_SLOT: int32 = 3;
export const MATERIAL_UNIFORM_LENGTH: int32 = 8;
// A parallax key's amount (Heaps' Parallax.amount), in UV units at full depth.
export const MATERIAL_PARALLAX: int32 = 0;
export const MATERIAL_SATURATION: int32 = 1;
export const MATERIAL_DOUBLE_SIDED: int32 = 2;
// Added to the value at MATERIAL_DOUBLE_SIDED by a surface that writes alpha 1 (glTF OPAQUE, and
// MASK once its cut is made).
export const MATERIAL_SOLID: float32 = 2.0;
// Added there by a surface the renderer's distance fog leaves alone.
export const MATERIAL_UNFOGGED: float32 = 4.0;
export const MATERIAL_ALPHA_KILL: int32 = 3;
export const MATERIAL_COLOR: int32 = 4;
export const UNLIT_MATERIAL_UNIFORM_LENGTH: int32 = 8;
export const UNLIT_MATERIAL_COLOR: int32 = 4;

// A billboard material's block (binding=2): its colour, then at BILLBOARD_LIGHT 0 to leave the
// lights out (Heaps' `particles3D` material has `light: true`). A preset may give the other
// floats a meaning of its own (pixelArtRenderer.ms BILLBOARD_RAMP_LEVELS).
export const BILLBOARD_UNIFORM_SLOT: int32 = 2;
export const BILLBOARD_UNIFORM_LENGTH: int32 = 8;
export const BILLBOARD_COLOR: int32 = 0;
export const BILLBOARD_LIGHT: int32 = 5;
// Program.SoftParticle's fade in that block: where it starts behind the particle, and 1 over its
// length (softParticle.ms).
export const SOFT_PARTICLE_NEAR: int32 = 6;
export const SOFT_PARTICLE_INVERSE_LENGTH: int32 = 7;
