// The noise field of turbulence and of the Noise module: Godot 4.5's ParticleProcessMaterial noise
// (scene/resources/particle_process_material.cpp at 4.5-stable: `noise` 414-445, `noise_3x`
// 449-455, `curl_3d` 457-472, `get_noise_direction` 474-481) on FastNoiseLite's integer lattice
// hash. Godot's `grad` hashes a corner by `fract` of float dot products; its error grows with the
// coordinate and `noise_3x` keeps two sheets at w = +-3547.8, so a CPU and a GPU gave directions
// 0.55 apart (unit vectors, measured on Metal; ledger
// ~/metascript/.wt/traces/void-particles/gpu-executor.md R8-R12, the person chose this 2026-12-21).
// Here a corner is hashed as FastNoiseLite does (GLSL/FastNoiseLite.glsl:341-357 @785f37a), the
// sheets differ by a salt as FastNoiseLite's fields differ by seed, and the part of the input that
// grows with time arrives as a NoiseDrift split on the CPU in float64, as FastNoiseLite meets large
// inputs with doubles (C/FastNoiseLite.h:55). The skew, quintic fade, central differences and
// Godot's axes (Y up, right handed) are Godot's.
// `get_noise_direction`'s last line (cpp:479, `mix(0.9 * n, n, strength - 9.0)`) only scales the
// direction by 0.1 * strength, and both uses normalize it again (cpp:1050, 1052), so it is dropped.
// Written in the shader vocabulary, so the CPU simulation and a GPU kernel run the same functions.

export { NoiseDrift, noiseDrift, turbulenceDrift } from "./noise/lattice";
export {
	noise4, noise3, noiseField, curlNoise, turbulenceDirection, noiseDirection, shaderNoiseScale,
} from "./noise/samples";
export { noiseFields, noiseDirections } from "./noise/batches";
