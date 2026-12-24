import { levelBytes, BlockFormat, LEVEL_INDEX } from "../../src/assets/ktx2";

const IDENTIFIER: uint8[] = [0xAB, 0x4B, 0x54, 0x58, 0x20, 0x32, 0x30, 0xBB, 0x0D, 0x0A, 0x1A, 0x0A];
const BC1_RGB_UNORM: int32 = 131;
const LEVEL_ENTRY: int32 = 24;
const BLOCK_BYTES: int32 = 8;

function putNumber(ref file: uint8[], at: int32, value: int32): void {
	for (let i: int32 = 0; i < 4; i++) { file[at + i] = ((value >> (i * 8)) & 0xFF) as uint8; }
}

// A square KTX2 file in BC1 whose level `i` is all `colours[i]`, in RGB565.
export function levelKtx2(side: int32, colours: readonly uint16[]): uint8[] {
	const levels: int32 = colours.length as int32;
	const from: int32 = LEVEL_INDEX + levels * LEVEL_ENTRY;
	let length: int32 = from;
	for (let level: int32 = 0; level < levels; level++) { length += levelBytes(BlockFormat.Bc1, side, side, level); }
	let file: uint8[] = new Array<uint8>(length);
	for (let i = 0; i < IDENTIFIER.length; i++) { file[i] = IDENTIFIER[i]; }
	const header: int32[] = [BC1_RGB_UNORM, 1, side, side, 0, 0, 1, levels, 0];
	for (let i: int32 = 0; i < (header.length as int32); i++) { putNumber(file, 12 + i * 4, header[i]); }
	let at: int32 = from;
	for (let level: int32 = 0; level < levels; level++) {
		const bytes: int32 = levelBytes(BlockFormat.Bc1, side, side, level);
		const entry: int32 = LEVEL_INDEX + level * LEVEL_ENTRY;
		putNumber(file, entry, at);
		putNumber(file, entry + 8, bytes);
		putNumber(file, entry + 16, bytes);
		for (let block: int32 = at; block < at + bytes; block += BLOCK_BYTES) {
			file[block] = (colours[level] & 0xFF) as uint8;
			file[block + 1] = (colours[level] >> 8) as uint8;
		}
		at += bytes;
	}
	return file;
}
