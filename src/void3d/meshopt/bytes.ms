@inline export function uint32At(bytes: Readonly<Span<uint8>>, at: int32): uint32 {
	return (bytes[at] as uint32) | ((bytes[at + 1] as uint32) << 8)
		| ((bytes[at + 2] as uint32) << 16) | ((bytes[at + 3] as uint32) << 24);
}

@inline export function putUint32(bytes: Span<uint8>, at: int32, value: uint32): void {
	bytes[at] = (value & 255) as uint8;
	bytes[at + 1] = ((value >> 8) & 255) as uint8;
	bytes[at + 2] = ((value >> 16) & 255) as uint8;
	bytes[at + 3] = (value >> 24) as uint8;
}
