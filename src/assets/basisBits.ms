// Void Asset — the 128 bits of a GPU block, read and written from the lowest, and the texels of one.

export const BLOCK_BYTES: int32 = 16;
export const BLOCK_TEXELS: int32 = 16;

export class BlockBits {
	low: uint64 = 0;
	high: uint64 = 0;
	at: int32 = 0;

	load(bytes: Readonly<Span<uint8>>, from: int32): void {
		this.low = 0;
		this.high = 0;
		for (let i: int32 = 7; i >= 0; i--) {
			this.low = (this.low << (8 as uint64)) | (bytes[from + i] as uint64);
			this.high = (this.high << (8 as uint64)) | (bytes[from + 8 + i] as uint64);
		}
		this.at = 0;
	}

	clear(): void {
		this.low = 0;
		this.high = 0;
		this.at = 0;
	}

	// At most 24 bits, all of them inside the block.
	take(count: int32): int32 {
		if (count == 0) { return 0; }
		const from = this.at;
		this.at += count;
		let value: uint64 = from >= 64 ? this.high >> ((from - 64) as uint64) : this.low >> (from as uint64);
		if (from < 64 && from + count > 64) { value = value | (this.high << ((64 - from) as uint64)); }
		return (value & (((1 as uint64) << (count as uint64)) - 1)) as int32;
	}

	// `value` has no bit at or above `count`, which is 32 at most.
	put(value: uint32, count: int32): void {
		const bits = value as uint64;
		const to = this.at;
		this.at += count;
		if (to >= 64) {
			this.high = this.high | (bits << ((to - 64) as uint64));
			return;
		}
		this.low = this.low | (bits << (to as uint64));
		if (to + count > 64) { this.high = this.high | (bits >> ((64 - to) as uint64)); }
	}

	set(at: int32): void {
		if (at >= 64) {
			this.high = this.high | ((1 as uint64) << ((at - 64) as uint64));
		} else {
			this.low = this.low | ((1 as uint64) << (at as uint64));
		}
	}

	store(bytes: Span<uint8>, to: int32): void {
		for (let i: int32 = 0; i < 8; i++) {
			bytes[to + i] = ((this.low >> ((8 * i) as uint64)) & 0xFF) as uint8;
			bytes[to + 8 + i] = ((this.high >> ((8 * i) as uint64)) & 0xFF) as uint8;
		}
	}
}

// Writes the texels of block (`blockX`, `blockY`), RGBA from its top left, into a picture of `width` by
// `height` that starts at `start`; those past its edge are left out.
export function putTexels(
	texels: Readonly<Span<uint8>>, picture: Span<uint8>, start: int32, width: int32, height: int32,
	blockX: int32, blockY: int32,
): void {
	const across = Math.min(4, width - blockX * 4);
	const down = Math.min(4, height - blockY * 4);
	for (let y: int32 = 0; y < down; y++) {
		const row = start + ((blockY * 4 + y) * width + blockX * 4) * 4;
		for (let i: int32 = 0; i < across * 4; i++) { picture[row + i] = texels[y * 16 + i]; }
	}
}
