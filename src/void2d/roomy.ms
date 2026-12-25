// Room for a length that is known and a little more, to be taken in one step. An array that grows
// a half at a time instead leaves each block it outgrew in the heap, together more than the last one.
export function roomy(length: int32): int32 { return length + length / 32 + 8; }
