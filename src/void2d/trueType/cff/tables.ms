import { Buf, FontInfo, asInt32, newBuf } from "../fontInfo";
import { get8, peek8, seekTo, skip, getBytes, get16, range } from "./buffer";

export function readIndex(this ref b: Buf): Buf {
	const start = b.cursor;
	const count = b.get16();
	if (count != 0) {
		const offsetSize = b.get8();
		b.skip(offsetSize * count);
		b.skip(asInt32(b.getBytes(offsetSize) - 1));
	}
	return b.range(start, b.cursor - start);
}

export function readInt(this ref b: Buf): int32 {
	const b0 = b.get8();
	if (b0 >= 32 && b0 <= 246) {
		return b0 - 139;
	}
	if (b0 >= 247 && b0 <= 250) {
		return (b0 - 247) * 256 + b.get8() + 108;
	}
	if (b0 >= 251 && b0 <= 254) {
		return -(b0 - 251) * 256 - b.get8() - 108;
	}
	if (b0 == 28) {
		return b.get16();
	}
	if (b0 == 29) {
		return asInt32(b.getBytes(4));
	}
	return 0;
}

function skipOperand(this ref b: Buf): void {
	const b0 = b.peek8();
	if (b0 == 30) {
		b.skip(1);
		while (b.cursor < b.size) {
			const v = b.get8();
			if ((v & 0xF) == 0xF || v >> 4 == 0xF) {
				break;
			}
		}
	} else {
		b.readInt();
	}
}

function dictGet(this ref b: Buf, key: int32): Buf {
	b.seekTo(0);
	while (b.cursor < b.size) {
		const start = b.cursor;
		while (b.peek8() >= 28) {
			b.skipOperand();
		}
		const end = b.cursor;
		let op = b.get8();
		if (op == 12) {
			op = b.get8() | 0x100;
		}
		if (op == key) {
			return b.range(start, end - start);
		}
	}
	return b.range(0, 0);
}

// Fills out[0..] with the operands of `key`, leaving the entries the dict lacks untouched.
export function dictGetInts(this ref b: Buf, key: int32, out: int32[]): void {
	let operands = b.dictGet(key);
	const count = out.length as int32;
	for (let i: int32 = 0; i < count && operands.cursor < operands.size; i++) {
		out[i] = operands.readInt();
	}
}

function indexCount(this ref b: Buf): int32 {
	b.seekTo(0);
	return b.get16();
}

export function indexGet(index: Buf, i: int32): Buf {
	let b = index;
	b.seekTo(0);
	const count = b.get16();
	const offsetSize = b.get8();
	b.skip(i * offsetSize);
	const start = asInt32(b.getBytes(offsetSize));
	const end = asInt32(b.getBytes(offsetSize));
	return b.range(
		asInt32(
			2 + ((count + 1) as int64) * (offsetSize as int64) + (start as int64),
		),
		asInt32((end as int64) - (start as int64)),
	);
}

export function getSubrs(cff: Buf, fontdict: Buf): Buf {
	let dict = fontdict;
	let privateLoc: int32[] = [0, 0];
	dict.dictGetInts(18, privateLoc);
	if (privateLoc[1] == 0 || privateLoc[0] == 0) {
		return newBuf(cff.data);
	}
	let privateDict = cff.range(privateLoc[1], privateLoc[0]);
	let subrsOffset: int32[] = [0];
	privateDict.dictGetInts(19, subrsOffset);
	if (subrsOffset[0] == 0) {
		return newBuf(cff.data);
	}
	let source = cff;
	source.seekTo(
		asInt32((privateLoc[1] as int64) + (subrsOffset[0] as int64)) as int64,
	);
	return source.readIndex();
}

export function getSubr(index: Buf, n: int32): Buf {
	let b = index;
	const count = b.indexCount();
	let bias: int64 = 107;
	if (count >= 33900) {
		bias = 32768;
	} else if (count >= 1240) {
		bias = 1131;
	}
	const biased: int64 = (n as int64) + bias;
	if (biased < 0 || biased >= (count as int64)) {
		return newBuf(index.data);
	}
	return indexGet(index, biased as int32);
}

export function cidGetGlyphSubrs(info: FontInfo, glyphIndex: int32): Buf {
	let fdselect = info.fdselect;
	let fdselector: int32 = -1;
	fdselect.seekTo(0);
	const format = fdselect.get8();
	match (format) {
		0 => {
			fdselect.skip(glyphIndex);
			fdselector = fdselect.get8();
		},
		3 => {
			const ranges = fdselect.get16();
			let start = fdselect.get16();
			for (let i: int32 = 0; i < ranges; i++) {
				const v = fdselect.get8();
				const end = fdselect.get16();
				if (glyphIndex >= start && glyphIndex < end) {
					fdselector = v;
					break;
				}
				start = end;
			}
		},
		_ => {
		},
	};
	return getSubrs(info.cff, indexGet(info.fontdicts, fdselector));
}
