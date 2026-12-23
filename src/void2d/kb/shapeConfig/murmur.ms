import { KB_BLOB_TABLE_ID_NAME, kbBlobTableData, kbU16, kbU32, kbU8 } from "../blob";
import { KbFont } from "../font";

export class KbMurmur {
	state: int64 = 0;
	bytesHashed: int64 = 0;
}

function mul32(a: int64, b: int64): int64 {
	return (a * (b & 0xFFFF) + (((a * (b >> 16)) & 0xFFFF) << 16)) & 0xFFFFFFFF;
}

function rotl32(x: int64, n: int64): int64 {
	return ((x << n) | (x >> (32 - n))) & 0xFFFFFFFF;
}

export function murmurBegin(murmur: KbMurmur, seed: int64): void {
	murmur.state = seed & 0xFFFFFFFF;
	murmur.bytesHashed = 0;
}

export function kbMurmurAbsorb(murmur: KbMurmur, value: int64): void {
	const k = mul32(rotl32(mul32(value, 0xCC9E2D51), 15), 0x1B873593);
	murmur.state =
		(mul32(rotl32(murmur.state ^ k, 13), 5) + 0xE6546B64) & 0xFFFFFFFF;
	murmur.bytesHashed = (murmur.bytesHashed + 4) & 0xFFFFFFFF;
}

export function murmurFinalize(murmur: KbMurmur): uint32 {
	const hxl = murmur.state ^ murmur.bytesHashed;
	let result = mul32(hxl ^ (hxl >> 16), 0x85EBCA6B);
	result = mul32(result ^ (result >> 13), 0xC2B2AE35);
	result ^= result >> 16;
	return result as uint32;
}

export function hashFontName(font: KbFont, murmur: KbMurmur): void {
	const m: Span<uint8> = font.blob[0 .. font.blob.length];
	const name = m.kbBlobTableData(KB_BLOB_TABLE_ID_NAME);
	if (name == 0) {
		return;
	}

	const stringBase = name + m.kbU16(name + 4);
	let offset: int64 = 0;
	let length: int64 = 0;
	const recordCount = m.kbU16(name + 2);
	for (let recordIndex = 0; recordIndex < recordCount; recordIndex++) {
		const record = name + 6 + (recordIndex as int64) * 12;
		if (m.kbU16(record) == 3) {
			const nameId = m.kbU16(record + 6);
			if (nameId == 3 || nameId == 4) {
				length = m.kbU16(record + 8);
				offset = m.kbU16(record + 10);
				break;
			}
		}
	}

	if (length != 0) {
		let at = stringBase + offset;
		let left = length;
		while (left >= 4) {
			kbMurmurAbsorb(murmur, m.kbU32(at));
			at += 4;
			left -= 4;
		}
		if (left != 0) {
			let lastBytes: int64 = 0;
			for (let byteIndex: int64 = 0; byteIndex < left; byteIndex++) {
				lastBytes |= (m.kbU8(at + byteIndex) as int64) << (byteIndex * 8);
			}
			kbMurmurAbsorb(murmur, lastBytes);
		}
	}
}
