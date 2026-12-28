// The glyphs a face last answered for, one a slot of the codepoint's low byte: HarfBuzz's cmap cache
// (hb_cache_t<21, 16>, src/hb-cache.hh @a852315c). A word is the codepoint's high bits over its glyph.

const SLOTS: int32 = 256;
const SLOT_BITS: int32 = 8;
const GLYPH_BITS: uint32 = 16;
const EMPTY: uint32 = 0xFFFFFFFF;

export const NOT_RECENT: int32 = -1;

export struct RecentGlyphs { words: uint32[SLOTS]; }

export function emptyRecentGlyphs(): RecentGlyphs {
	let recent: RecentGlyphs = { };
	for (let k = 0; k < SLOTS; k++) { recent.words[k] = EMPTY; }
	return recent;
}

export function glyphOf(this recent: Readonly<RecentGlyphs>, codepoint: int32): int32 {
	const word = recent.words[codepoint & (SLOTS - 1)];
	if ((word >> GLYPH_BITS) != ((codepoint >> SLOT_BITS) as uint32)) { return NOT_RECENT; }
	return (word & 0xFFFF) as int32;
}

export function keep(this ref recent: RecentGlyphs, codepoint: int32, glyph: int32): void {
	if (codepoint < 0 || codepoint > 0x10FFFF || glyph < 0 || glyph > 0xFFFF) { return; }
	recent.words[codepoint & (SLOTS - 1)] =
		(((codepoint >> SLOT_BITS) as uint32) << GLYPH_BITS) | (glyph as uint32);
}

test "two codepoints of one slot answer for themselves" {
	let recent = emptyRecentGlyphs();
	assert recent.glyphOf(0x41) == NOT_RECENT;
	recent.keep(0x41, 36);
	assert recent.glyphOf(0x41) == 36;
	assert recent.glyphOf(0x141) == NOT_RECENT;
	recent.keep(0x141, 0);
	assert recent.glyphOf(0x141) == 0;
	assert recent.glyphOf(0x41) == NOT_RECENT;
}

test "a glyph or a codepoint past its bits is never kept" {
	let recent = emptyRecentGlyphs();
	recent.keep(0x41, 0x10000);
	assert recent.glyphOf(0x41) == NOT_RECENT;
	recent.keep(-1, 3);
	assert recent.glyphOf(-1) == NOT_RECENT;
	assert recent.glyphOf(0xFF) == NOT_RECENT;
}
