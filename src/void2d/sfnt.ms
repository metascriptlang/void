import { sfntSourceSize } from "./sfntSource";
import { Summary } from "./sfnt/summary";
import { stbCompatibleGlyph, chooseIndex } from "./sfnt/glyphs";
import { SfntSequence, chooseSequences, sequenceIn } from "./sfnt/sequences";
import { Directory, Source, holds, readDirectory, readRange, table } from "./sfnt/directory";
export { SfntSequence } from "./sfnt/sequences";

const MAX_CMAP: int64 = 0x4000000;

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

function flagsOf(d: Directory, mapped: boolean): int32 {
	const measured = mapped && d.holds(TAG_HEAD) && d.holds(TAG_HHEA) && d.holds(TAG_HMTX);
	const outlines = d.holds(TAG_GLYF) ? d.holds(TAG_LOCA) : d.holds(TAG_CFF);
	const osOutlines = d.holds(TAG_MAXP) && (d.holds(TAG_HVGL) || d.holds(TAG_CFF2));
	const bitmap = (d.holds(TAG_CBDT) && d.holds(TAG_CBLC)) || d.holds(TAG_SBIX);
	const layers = d.holds(TAG_COLR) && d.holds(TAG_CPAL);
	return (measured && outlines ? FLAG_DRAWABLE : 0) |
		(measured && osOutlines ? FLAG_OS_OUTLINES : 0) |
		(bitmap ? FLAG_COLOUR_BITMAP : 0) |
		(layers ? FLAG_COLOUR_LAYERS : 0);
}

function peekSource(src: Source, index: int32): Result<int32, SfntError> {
	const directory = readDirectory(src, index);
	if (directory == null) { return Result.err(SfntError.NotAnSfnt); }
	const span = directory.table(TAG_CMAP);
	if (span == null || span.length > MAX_CMAP) { return Result.err(SfntError.NotAnSfnt); }
	const cmap = src.readRange(span.offset, span.length);
	if (cmap == null) { return Result.err(SfntError.NotAnSfnt); }
	let summary: Summary = { cmap, length: span.length, index: 0, sequences: 0, flags: 0 };
	summary.index = chooseIndex(summary);
	summary.sequences = chooseSequences(summary);
	summary.flags = flagsOf(directory, summary.index != 0);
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
	return sequenceIn(summaries[summary], codepoint as int64, selector as int64);
}

export function sfntFlags(summary: int32): int32 {
	return validSummary(summary) ? summaries[summary].flags : 0;
}

export function sfntSummariesRead(): int32 {
	return summaries.length as int32;
}
