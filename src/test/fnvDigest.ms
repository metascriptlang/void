// A running 32-bit FNV-1a over little-endian ints, as the C recorded its digests.

const FNV_OFFSET: uint32 = 2166136261;
const FNV_PRIME: uint32 = 16777619;

export class Digest {
	h: uint32 = FNV_OFFSET;
}

export function mix(d: Digest, byte: int32): void {
	d.h = (d.h ^ ((byte & 255) as uint32)) * FNV_PRIME;
}

export function mixInt(d: Digest, value: int32): void {
	for (let i: int32 = 0; i < 4; i++) { mix(d, (value >> (8 * i)) & 255); }
}
