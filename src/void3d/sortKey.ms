import { floatBits } from "../void2d/floatBits";

// The bits of `f`, flipped so that unsigned order is float order: negatives reversed under
// the positives. -0 sorts just below +0.
export function sortKeyOf(f: float32): uint32 {
	const u: uint32 = floatBits(f);
	return (u & 0x80000000) != 0 ? ~u : (u | 0x80000000);
}
