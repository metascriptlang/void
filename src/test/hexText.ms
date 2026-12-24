// Bytes and digests as the lower-case hex the recorded fixtures and pins are written in.

function nibble(c: int32): int32 {
	return c >= 97 ? c - 87 : c - 48;
}

export function hexBytes(hex: string): uint8[] {
	const n = hex.length / 2;
	const out: uint8[] = new Array<uint8>(n);
	for (let i: int32 = 0; i < n; i++) {
		const high = nibble(hex.charCodeAt(2 * i));
		out[i] = ((high << 4) | nibble(hex.charCodeAt(2 * i + 1))) as uint8;
	}
	return out;
}

export function hex64(value: uint64): string {
	const digits: string = "0123456789abcdef";
	let out: string = "";
	for (let shift: int32 = 60; shift >= 0; shift = shift - 4) {
		out = out + digits[((value >> (shift as uint64)) & 15) as int32];
	}
	return out;
}

export function hex32(value: uint32): string {
	const digits: string = "0123456789abcdef";
	let out: string = "";
	for (let shift: int32 = 28; shift >= 0; shift = shift - 4) {
		out = out + digits[((value >> (shift as uint32)) & 15) as int32];
	}
	return out;
}
