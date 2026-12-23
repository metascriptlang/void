// Void Asset — what stb_image.h's decoders share: its reads of a file in memory, zeroed arrays
// and the size-overflow checks.

export const INT_MAX: int64 = 2147483647;

export function zeros8(count: int32): uint8[] {
	const out: uint8[] = new Array<uint8>(count);
	for (let i: int32 = 0; i < count; i++) { out[i] = 0; }
	return out;
}

export function zeros16(count: int32): uint16[] {
	const out: uint16[] = new Array<uint16>(count);
	for (let i: int32 = 0; i < count; i++) { out[i] = 0; }
	return out;
}

export function zeros32(count: int32): int32[] {
	const out: int32[] = new Array<int32>(count);
	for (let i: int32 = 0; i < count; i++) { out[i] = 0; }
	return out;
}

export function zerosU32(count: int32): uint32[] {
	const out: uint32[] = new Array<uint32>(count);
	for (let i: int32 = 0; i < count; i++) { out[i] = 0; }
	return out;
}

export function mulValid(a: int64, b: int64): boolean {
	return a >= 0 && b >= 0 && (b == 0 || a <= INT_MAX / b);
}

export function mad3Valid(a: int64, b: int64, c: int64, add: int64): boolean {
	return mulValid(a, b) && mulValid(a * b, c) && a * b * c <= INT_MAX - add;
}

export function mad2Valid(a: int64, b: int64, add: int64): boolean {
	return mulValid(a, b) && a * b <= INT_MAX - add;
}

// stbi__context of a file in memory. A read past the end gives 0.
export class StbContext {
	bytes: uint8[];
	pos: int64 = 0;

	constructor(bytes: Readonly<Span<uint8>>) {
		this.bytes = bytes.slice();
	}
}

@inline
export function get8(this s: StbContext): int32 {
	if (s.pos < (s.bytes.length as int64)) {
		const value = s.bytes[s.pos as int32] as int32;
		s.pos++;
		return value;
	}
	return 0;
}

export function get16be(this s: StbContext): int32 {
	const z = s.get8();
	return (z << 8) + s.get8();
}

export function get16le(this s: StbContext): int32 {
	const z = s.get8();
	return z + (s.get8() << 8);
}

export function get32be(this s: StbContext): uint32 {
	const z = s.get16be() as uint32;
	return (z << 16) + (s.get16be() as uint32);
}

export function atEof(this s: StbContext): boolean {
	return s.pos >= (s.bytes.length as int64);
}

// A count no int holds, which stb reads as below 0, goes to the end.
export function skip(this s: StbContext, count: int64): void {
	s.pos = count < 0 || count > INT_MAX ? s.bytes.length as int64 : s.pos + count;
}

@inline
export function computeY(r: int32, g: int32, b: int32): int32 {
	return ((r * 77) + (g * 150) + (29 * b)) >> 8;
}
