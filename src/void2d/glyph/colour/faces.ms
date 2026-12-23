import { FontInfo, u16At } from "../../trueType/fontInfo";
import {
	COLOUR_BAD_TABLE,
	COLOUR_NONE,
	COLOUR_OK,
	ColourFace,
	ColourSfnt,
	colourFaceGlyphIndex as faceGlyphIndex,
	colourFaceOpen,
	colourFaceSfnt,
} from "../../colourEmoji/colourFace";
import { GlyphFace, blankInfo } from "../state";

export class ColourOpened {
	status: int32 = COLOUR_NONE;
	face: ColourFace | null = null;
	numGlyphs: int32 = 0;
	head: int32 = 0;
	hhea: int32 = 0;
	hmtx: int32 = 0;
}

const colourTable: ColourFace[] = [];

export function colourFaceGlyphIndex(
	handle: int32,
	bytes: uint8[],
	codepoint: int32,
): int32 {
	return faceGlyphIndex(
		handle < 0 ? null : colourTable[handle],
		bytes,
		codepoint,
	);
}

export function colourRegister(face: ColourFace | null): int32 {
	if (face == null) {
		return -1;
	}
	colourTable.push(face);
	return (colourTable.length as int32) - 1;
}

export function colourOpen(bytes: uint8[], offset: int32): ColourOpened {
	const result = new ColourOpened();
	const opened = colourFaceOpen(bytes, offset as int64);
	let status = opened.status;
	const sfnt = new ColourSfnt();
	const face = opened.face;
	if (
		status == COLOUR_OK &&
		face != null &&
		colourFaceSfnt(face, bytes, sfnt) != COLOUR_OK
	) {
		status = COLOUR_BAD_TABLE;
	}
	result.status = status;
	if (status != COLOUR_OK) {
		return result;
	}
	result.face = face;
	result.numGlyphs = sfnt.numGlyphs;
	result.head = sfnt.head as int32;
	result.hhea = sfnt.hhea as int32;
	result.hmtx = sfnt.hmtx as int32;
	return result;
}

// The metrics-only face of a colour font with no outlines.
export function colourInfo(
	bytes: uint8[],
	offset: int32,
	head: int32,
	hhea: int32,
	hmtx: int32,
): FontInfo {
	const data = bytes as Span<uint8>;
	let info = blankInfo(data);
	info.fontstart = offset;
	info.head = head;
	info.hhea = hhea;
	info.hmtx = hmtx;
	info.indexToLocFormat = data.u16At((head as int64) + 50);
	return info;
}

export function colourOf(f: GlyphFace): ColourFace {
	if (f.colourHandle < 0) {
		throw new Error(
			"void2d: a colour call reached a face with no colour tables",
		);
	}
	return colourTable[f.colourHandle];
}
