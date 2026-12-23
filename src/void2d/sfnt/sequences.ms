import { Summary, fits, u8, u16, u24, u32 } from "./summary";

export enum SfntSequence {
	None,
	Default,
	Specific,
}

export function chooseSequences(s: Summary): int64 {
	const records = s.u16(2);
	for (let i: int64 = 0; i < records; i++) {
		const record = 4 + 8 * i;
		if (!s.fits(record, 8)) { break; }
		if (s.u16(record) == 0 && s.u16(record + 2) == 5) {
			const offset = s.u32(record + 4);
			if (s.fits(offset, 10) && s.u16(offset) == 14) { return offset; }
		}
	}
	return 0;
}

export function sequenceInDefault(s: Summary, table: int64, codepoint: int64): boolean {
	let low: int64 = 0;
	let high = s.u32(table);
	if (!s.fits(table, 4 + high * 4)) { return false; }
	while (low < high) {
		const mid = low + ((high - low) >> 1);
		const start = s.u24(table + 4 + mid * 4);
		const last = start + s.u8(table + 4 + mid * 4 + 3);
		if (codepoint < start) {
			high = mid;
		} else if (codepoint > last) {
			low = mid + 1;
		} else {
			return true;
		}
	}
	return false;
}

export function sequenceInSpecific(s: Summary, table: int64, codepoint: int64): boolean {
	let low: int64 = 0;
	let high = s.u32(table);
	if (!s.fits(table, 4 + high * 5)) { return false; }
	while (low < high) {
		const mid = low + ((high - low) >> 1);
		const value = s.u24(table + 4 + mid * 5);
		if (codepoint < value) {
			high = mid;
		} else if (codepoint > value) {
			low = mid + 1;
		} else {
			return s.u16(table + 4 + mid * 5 + 3) != 0;
		}
	}
	return false;
}
