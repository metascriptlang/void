import { Color, Transform2D } from "../types";
import { floatBits } from "../floatBits";

export const FNV_OFFSET: uint64 = 14695981039346656037;
const FNV_PRIME: uint64 = 1099511628211;

export function mix(h: uint64, word: uint32): uint64 {
	return (h ^ (word as uint64)) * FNV_PRIME;
}

export function mixColor(h: uint64, c: Color): uint64 {
	return mix(mix(mix(mix(h, floatBits(c.r)), floatBits(c.g)), floatBits(c.b)), floatBits(c.a));
}

export function mixMatrix(h: uint64, m: Transform2D): uint64 {
	return mix(
		mix(
			mix(mix(mix(mix(h, floatBits(m.a)), floatBits(m.b)), floatBits(m.c)), floatBits(m.d)),
			floatBits(m.tx),
		),
		floatBits(m.ty),
	);
}
