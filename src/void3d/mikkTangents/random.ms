export const SORT_SEED: uint32 = 39871946;

@inline export function nextSeed(seed: uint32): uint32 {
	const t: uint32 = seed & 31;
	const rotated: uint32 = (seed << t) | (seed >> ((32 - t) & 31));
	return seed + rotated + 3;
}
