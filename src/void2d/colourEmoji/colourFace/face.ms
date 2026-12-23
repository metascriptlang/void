export const COLOUR_OK: int32 = 0;
export const COLOUR_NONE: int32 = 1;
export const COLOUR_BAD_TABLE: int32 = -1;
export const COLOUR_NO_MEMORY: int32 = -2;

export const COLOUR_ABSENT: int32 = 0;
export const COLOUR_PRESENT: int32 = 1;
export const COLOUR_REFUSED: int32 = -1;

export const MAX_STRIKES: int32 = 64;
export const MAX_SIDE: int32 = 4096;
const REFUSED_SLOTS: int32 = 64;
export const KIND_CBDT: int32 = 0;
export const KIND_SBIX: int32 = 1;
const MAX_REFUSED_TAGS: int32 = 8;
const MAX_REPORTED: int32 = 64;

export struct Table {
	offset: int64;
	length: int64;
	found: boolean;
}

export const NO_TABLE: Table = { offset: 0, length: 0, found: false };

export class Strike {
	kind: int32 = KIND_CBDT;
	arrayAt: int64 = 0;
	subtables: int64 = 0;
	ppemX: int32 = 0;
	ppemY: int32 = 0;
}

// A PNG inside the font file, located by its offset from the start of the file.
export class Bitmap {
	pngAt: int64 = 0;
	pngLength: int64 = 0;
	width: int32 = 0;
	height: int32 = 0;
	bearingX: int32 = 0;
	bearingY: int32 = 0;
	ppem: int32 = 0;
}

export class ColourFace {
	length: int64;
	cmap: Table = NO_TABLE;
	head: Table = NO_TABLE;
	hhea: Table = NO_TABLE;
	hmtx: Table = NO_TABLE;
	maxp: Table = NO_TABLE;
	glyf: Table = NO_TABLE;
	loca: Table = NO_TABLE;
	cff: Table = NO_TABLE;
	cblc: Table = NO_TABLE;
	cbdt: Table = NO_TABLE;
	sbix: Table = NO_TABLE;
	colr: Table = NO_TABLE;
	cpal: Table = NO_TABLE;
	numGlyphs: int32 = 0;
	index: int64 = 0;
	indexFormat: int32 = 0;
	strikes: Strike[] = [];
	refused: boolean[] = new Array<boolean>(REFUSED_SLOTS);
	refusedTags: int64[] = [];
	colrBases: int64 = 0;
	colrLayers: int64 = 0;
	paletteAt: int64 = 0;
	colrBaseCount: int64 = 0;
	colrLayerCount: int64 = 0;
	paletteEntries: int64 = 0;
	reported: int32[] = [];

	constructor(length: int64) {
		this.length = length;
		for (let i: int32 = 0; i < REFUSED_SLOTS; i++) {
			this.refused[i] = false;
		}
	}
}

export function refusedBefore(face: ColourFace, slot: int32): boolean {
	if (face.refused[slot]) {
		return true;
	}
	face.refused[slot] = true;
	return false;
}

export function tagRefusedBefore(face: ColourFace, tag: int64): boolean {
	for (let i: int32 = 0; i < face.refusedTags.length; i++) {
		if (face.refusedTags[i] == tag) {
			return true;
		}
	}
	if (face.refusedTags.length < MAX_REFUSED_TAGS) {
		face.refusedTags.push(tag);
	}
	return false;
}

export function reportedBefore(face: ColourFace, glyph: int32): boolean {
	for (let i: int32 = 0; i < face.reported.length; i++) {
		if (face.reported[i] == glyph) {
			return true;
		}
	}
	if (face.reported.length == MAX_REPORTED) {
		return true;
	}
	face.reported.push(glyph);
	if (face.reported.length == MAX_REPORTED) {
		console.error(
			`void2d: ${MAX_REPORTED} colour glyphs refused, the rest are refused silently`,
		);
	}
	return false;
}
