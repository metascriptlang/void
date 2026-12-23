import { sfntSourceSize } from "./sfntSource";
import { Summary, fits, u24, u32 } from "./sfnt/summary";
import { stbCompatibleGlyph, chooseIndex } from "./sfnt/glyphs";
import {
	SfntSequence,
	chooseSequences,
	sequenceInDefault,
	sequenceInSpecific,
} from "./sfnt/sequences";
import { fileU32, Source, readRange, findTable, has } from "./sfnt/directory";
export { SfntSequence } from "./sfnt/sequences";

const MAX_TABLES: int64 = 512;
const MAX_CMAP: int64 = 0x4000000;

const TAG_TTCF: int64 = 0x74746366;
const TAG_OTTO: int64 = 0x4F54544F;
const TAG_TRUE: int64 = 0x74727565;
const TAG_CMAP: int64 = 0x636D6170;
const TAG_HEAD: int64 = 0x68656164;
const TAG_HHEA: int64 = 0x68686561;
const TAG_HMTX: int64 = 0x686D7478;
const TAG_GLYF: int64 = 0x676C7966;
const TAG_LOCA: int64 = 0x6C6F6361;
const TAG_CFF: int64 = 0x43464620;
const TAG_MAXP: int64 = 0x6D617870;
const TAG_HVGL: int64 = 0x6876676C;
const TAG_CFF2: int64 = 0x43464632;
const TAG_CBDT: int64 = 0x43424454;
const TAG_CBLC: int64 = 0x43424C43;
const TAG_SBIX: int64 = 0x73626978;
const TAG_COLR: int64 = 0x434F4C52;
const TAG_CPAL: int64 = 0x4350414C;

const FLAG_DRAWABLE: int32 = 1;
const FLAG_COLOUR_BITMAP: int32 = 2;
const FLAG_COLOUR_LAYERS: int32 = 4;
const FLAG_OS_OUTLINES: int32 = 8;

export enum SfntError {
	Unreadable,
	NotAnSfnt,
	OutOfMemory,
}

let summaries: Summary[] = [];

function validSummary(summary: int32): boolean {
	return summary >= 0 && summary < (summaries.length as int32);
}

function peekSource(src: Source, index: int32): Result<int32, SfntError> {
	const fileSize = src.size;
	let fontStart: int64 = 0;
	if (fileSize < 12) { return Result.err(SfntError.NotAnSfnt); }
	let head = src.readRange(0, 12);
	if (head == null) { return Result.err(SfntError.NotAnSfnt); }
	if (fileU32(head, 0) == TAG_TTCF) {
		if (index < 0 || (index as int64) >= fileU32(head, 8)) {
			return Result.err(SfntError.NotAnSfnt);
		}
		const offset = src.readRange(12 + 4 * (index as int64), 4);
		if (offset == null) { return Result.err(SfntError.NotAnSfnt); }
		fontStart = fileU32(offset, 0);
		if (fontStart > fileSize || 12 > fileSize - fontStart) {
			return Result.err(SfntError.NotAnSfnt);
		}
		head = src.readRange(fontStart, 12);
		if (head == null) { return Result.err(SfntError.NotAnSfnt); }
	} else if (index != 0) {
		return Result.err(SfntError.NotAnSfnt);
	}
	const version = fileU32(head, 0);
	if (!(version == 0x00010000 || version == TAG_OTTO || version == TAG_TRUE)) {
		return Result.err(SfntError.NotAnSfnt);
	}
	const tables: int32 = ((head[4] as int32) << 8) | (head[5] as int32);
	if (tables == 0 || (tables as int64) > MAX_TABLES) { return Result.err(SfntError.NotAnSfnt); }
	if (fontStart + 12 > fileSize || 16 * (tables as int64) > fileSize - fontStart - 12) {
		return Result.err(SfntError.NotAnSfnt);
	}
	const directory = src.readRange(fontStart + 12, 16 * (tables as int64));
	if (directory == null) { return Result.err(SfntError.NotAnSfnt); }
	const cmapSpan = findTable(directory, tables, fileSize, TAG_CMAP);
	const headFound = has(directory, tables, fileSize, TAG_HEAD);
	const hheaFound = has(directory, tables, fileSize, TAG_HHEA);
	const hmtxFound = has(directory, tables, fileSize, TAG_HMTX);
	const glyfFound = has(directory, tables, fileSize, TAG_GLYF);
	const locaFound = has(directory, tables, fileSize, TAG_LOCA);
	const cffFound = has(directory, tables, fileSize, TAG_CFF);
	if (!cmapSpan.found || cmapSpan.length > MAX_CMAP) { return Result.err(SfntError.NotAnSfnt); }
	const cmap = src.readRange(cmapSpan.offset, cmapSpan.length);
	if (cmap == null) { return Result.err(SfntError.NotAnSfnt); }
	let summary: Summary = {
		cmap: cmap, length: cmapSpan.length, index: 0, sequences: 0, flags: 0,
	};
	summary.index = chooseIndex(summary);
	summary.sequences = chooseSequences(summary);
	if (summary.index != 0 && headFound && hheaFound && hmtxFound &&
		(glyfFound ? locaFound : cffFound)) {
		summary.flags |= FLAG_DRAWABLE;
	}
	if (summary.index != 0 && headFound && hheaFound && hmtxFound &&
		has(directory, tables, fileSize, TAG_MAXP) &&
		(has(directory, tables, fileSize, TAG_HVGL) || has(directory, tables, fileSize, TAG_CFF2))) {
		summary.flags |= FLAG_OS_OUTLINES;
	}
	if ((has(directory, tables, fileSize, TAG_CBDT) && has(directory, tables, fileSize, TAG_CBLC)) ||
		has(directory, tables, fileSize, TAG_SBIX)) {
		summary.flags |= FLAG_COLOUR_BITMAP;
	}
	if (has(directory, tables, fileSize, TAG_COLR) && has(directory, tables, fileSize, TAG_CPAL)) {
		summary.flags |= FLAG_COLOUR_LAYERS;
	}
	summaries.push(summary);
	return Result.ok((summaries.length as int32) - 1);
}

// Reads the font at `path` (held bytes of that name, else the file) and returns its summary id.
export function sfntPeek(path: string, index: int32): Result<int32, SfntError> {
	const size = sfntSourceSize(path);
	if (size < 0) { return Result.err(SfntError.Unreadable); }
	return peekSource({ path: path, bytes: [], direct: false, size: size }, index);
}

export function sfntPeekBytes(bytes: uint8[], index: int32): Result<int32, SfntError> {
	return peekSource(
		{ path: "", bytes: bytes, direct: true, size: bytes.length as int64 }, index,
	);
}

export function sfntCovers(summary: int32, codepoint: int32): boolean {
	if (!validSummary(summary)) { return false; }
	return stbCompatibleGlyph(summaries[summary], codepoint as int64) != 0;
}

export function sfntSequence(summary: int32, codepoint: int32, selector: int32): SfntSequence {
	if (!validSummary(summary) || codepoint < 0 || selector < 0) { return SfntSequence.None; }
	const s = summaries[summary];
	const table = s.sequences;
	if (table == 0) { return SfntSequence.None; }
	let low: int64 = 0;
	let high = s.u32(table + 6);
	if (!s.fits(table, 10 + high * 11)) { return SfntSequence.None; }
	while (low < high) {
		const mid = low + ((high - low) >> 1);
		const record = table + 10 + mid * 11;
		const found = s.u24(record);
		if ((selector as int64) < found) {
			high = mid;
		} else if ((selector as int64) > found) {
			low = mid + 1;
		} else {
			const defaults = s.u32(record + 3);
			const specifics = s.u32(record + 7);
			if (specifics != 0 && sequenceInSpecific(s, table + specifics, codepoint as int64)) {
				return SfntSequence.Specific;
			}
			if (defaults != 0 && sequenceInDefault(s, table + defaults, codepoint as int64)) {
				return SfntSequence.Default;
			}
			return SfntSequence.None;
		}
	}
	return SfntSequence.None;
}

export function sfntFlags(summary: int32): int32 {
	return validSummary(summary) ? summaries[summary].flags : 0;
}

export function sfntSummariesRead(): int32 {
	return summaries.length as int32;
}
