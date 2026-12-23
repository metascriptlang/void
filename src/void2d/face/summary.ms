import { fontBytesAdd } from "../fontBytes";
import {
	SfntError,
	SfntSequence,
	sfntCovers,
	sfntFlags,
	sfntPeek,
	sfntPeekBytes,
	sfntSequence,
	sfntSummariesRead,
} from "../sfnt";

export struct FaceSummary {
	id: int32;
	drawable: boolean;
	colourBitmap: boolean;
	colourLayers: boolean;
	osOutlines: boolean;
}

export enum FaceBytesError {
	Empty,
	NameHeld,
	OutOfMemory,
}

// Holds a face's bytes under `name`, which peekFace and loadFace then read in place of a file.
// The same bytes again are accepted; other bytes under a held name are refused.
export function holdFaceBytes(name: string, bytes: uint8[]): Result<void, FaceBytesError> {
	if (bytes.length == 0) { return Result.err(FaceBytesError.Empty); }
	if (!fontBytesAdd(name, bytes)) { return Result.err(FaceBytesError.NameHeld); }
	return Result.ok(null);
}

function summaryOf(id: int32): FaceSummary {
	const flags: int32 = sfntFlags(id);
	return {
		id: id,
		drawable: (flags & 1) != 0,
		colourBitmap: (flags & 2) != 0,
		colourLayers: (flags & 4) != 0,
		osOutlines: (flags & 8) != 0,
	};
}

export function peekFace(path: string, index: int32 = 0): Result<FaceSummary, SfntError> {
	const id = sfntPeek(path, index);
	if (!id.ok) { return Result.err(id.error); }
	return Result.ok(summaryOf(id.value));
}

// The same peek over a face's bytes, for a target that has no font file to open.
export function peekFaceBytes(bytes: uint8[], index: int32 = 0): Result<FaceSummary, SfntError> {
	const id = sfntPeekBytes(bytes, index);
	if (!id.ok) { return Result.err(id.error); }
	return Result.ok(summaryOf(id.value));
}

export function summaryCovers(summary: FaceSummary, codepoint: int32): boolean {
	return sfntCovers(summary.id, codepoint);
}

export function summarySequence(
	summary: FaceSummary, codepoint: int32, selector: int32,
): SfntSequence {
	return sfntSequence(summary.id, codepoint, selector);
}

export function faceSummariesRead(): int32 {
	return sfntSummariesRead();
}
