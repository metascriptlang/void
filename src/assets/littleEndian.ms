@inline
export function uint16At(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	return (bytes[at] as int32) | ((bytes[at + 1] as int32) << 8);
}

@inline
export function uint24At(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	return uint16At(bytes, at) | ((bytes[at + 2] as int32) << 16);
}

@inline
export function uint32At(bytes: Readonly<Span<uint8>>, at: int32): uint32 {
	return (uint16At(bytes, at) as uint32) | ((uint16At(bytes, at + 2) as uint32) << 16);
}

export function int32At(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	const high: int32 = uint16At(bytes, at + 2);
	return ((high ^ 0x8000) - 0x8000) * 65536 + uint16At(bytes, at);
}

// An unsigned number that has to fit an index, or -1.
export function lengthAt(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	const value: uint32 = uint32At(bytes, at);
	return value > 2147483647 ? -1 : value as int32;
}

export function longLengthAt(bytes: Readonly<Span<uint8>>, at: int32): int32 {
	return uint32At(bytes, at + 4) == 0 ? lengthAt(bytes, at) : -1;
}

export function spells(bytes: Readonly<Span<uint8>>, at: int64, text: string): boolean {
	if (at + (text.length as int64) > (bytes.length as int64)) { return false; }
	for (let i: int32 = 0; i < text.length; i++) {
		if ((bytes[(at as int32) + i] as int32) != text.charCodeAt(i)) { return false; }
	}
	return true;
}
