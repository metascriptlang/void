import { floatOfBits } from "../void2d/floatBits";

export function float32At(bytes: Readonly<Span<uint8>>, at: int32): float32 {
	if (at < 0 || (at as int64) + 4 > (bytes.length as int64)) { return 0.0; }
	let bits: uint32 = 0;
	for (let i = 0; i < 4; i++) { bits |= (bytes[at + i] as uint32) << ((8 * i) as uint32); }
	return floatOfBits(bits);
}
