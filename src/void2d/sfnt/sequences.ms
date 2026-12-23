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

function sequenceInDefault(s: Summary, table: int64, codepoint: int64): boolean {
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

function recordStarting(
	s: Summary, records: int64, count: int64, stride: int64, value: int64,
): int64 | null {
	if (!s.fits(records, count * stride)) { return null; }
	let low: int64 = 0;
	let high: int64 = count;
	while (low < high) {
		const mid = low + ((high - low) >> 1);
		const record = records + mid * stride;
		const found = s.u24(record);
		if (value < found) {
			high = mid;
		} else if (value > found) {
			low = mid + 1;
		} else {
			return record;
		}
	}
	return null;
}

function sequenceInSpecific(s: Summary, table: int64, codepoint: int64): boolean {
	const record = recordStarting(s, table + 4, s.u32(table), 5, codepoint);
	return record != null && s.u16(record + 3) != 0;
}

export function sequenceIn(s: Summary, codepoint: int64, selector: int64): SfntSequence {
	const table = s.sequences;
	if (table == 0) { return SfntSequence.None; }
	const record = recordStarting(s, table + 10, s.u32(table + 6), 11, selector);
	if (record == null) { return SfntSequence.None; }
	const defaults = s.u32(record + 3);
	const specifics = s.u32(record + 7);
	if (specifics != 0 && sequenceInSpecific(s, table + specifics, codepoint)) {
		return SfntSequence.Specific;
	}
	if (defaults != 0 && sequenceInDefault(s, table + defaults, codepoint)) {
		return SfntSequence.Default;
	}
	return SfntSequence.None;
}
