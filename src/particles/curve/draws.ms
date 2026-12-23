// PCG's output hash (O'Neill; hanabi's `pcg_hash`, Godot's `idhash` serves the same role).
export function pcgHash(input: uint32): uint32 {
	const state: uint32 = input * 747796405 + 2891336453;
	const word: uint32 = ((state >> ((state >> 28) + 4)) ^ state) * 277803737;
	return (word >> 22) ^ word;
}

// The seed of draw `b` of the stream seeded `a`.
export function mix(a: uint32, b: uint32): uint32 {
	return pcgHash(a ^ (b * 0x9E3779B9 + 0x7F4A7C15));
}

// 2^-24, exact in float32.
const UNIT_24: float32 = 0.000000059604644775390625;

// The particle's k-th stable draw in [0, 1), read as 24 bits so it is exact in float32.
export function unitDraw(seed: uint32, stream: uint32): float32 {
	const h: uint32 = pcgHash(seed ^ (stream * 0x9E3779B9));
	return ((h >> 8) as float32) * UNIT_24;
}
