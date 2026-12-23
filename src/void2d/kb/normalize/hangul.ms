import { KbShapeConfig } from "../config";
import {
	KB_FREE_GLYPH_SENTINEL,
	KB_GLYPH_SENTINEL,
	KbGlyph,
	kbCodepointToGlyph,
	kbInsertGlyphBefore,
	kbZeroGlyph,
} from "../glyph";
import { KbScratch } from "../scratch";
import {
	KB_GLYPH_FLAG_LJMO,
	KB_GLYPH_FLAG_TJMO,
	KB_GLYPH_FLAG_VJMO,
	KB_HANGUL_SYLLABLE_TYPE_L,
	KB_HANGUL_SYLLABLE_TYPE_LVT,
	KB_HANGUL_SYLLABLE_TYPE_LV,
	KB_HANGUL_SYLLABLE_TYPE_T,
	KB_HANGUL_SYLLABLE_TYPE_V,
} from "../shapeTables";

struct KbHangulInfo {
	syllableType: uint32;
	composable: uint32;
}

// The C tests (Codepoint == 0xAC00) && (Codepoint <= 0xD7A3), so only the first precomposed syllable
// is classified; every other precomposed syllable is NONE.
function hangulSyllableInfo(codepoint: uint32): KbHangulInfo {
	let result: KbHangulInfo = { syllableType: 0, composable: 0 };

	if (codepoint >= 0x1100 && codepoint <= 0x115F) {
		result.syllableType = KB_HANGUL_SYLLABLE_TYPE_L;
		result.composable = codepoint < 0x1113 ? 1 : 0;
	} else if (codepoint >= 0x1160 && codepoint <= 0x11A7) {
		result.syllableType = KB_HANGUL_SYLLABLE_TYPE_V;
		result.composable = (codepoint >= 0x1161 && codepoint <= 0x1175) ? 1 : 0;
	} else if (codepoint >= 0x11A8 && codepoint <= 0x11FF) {
		result.syllableType = KB_HANGUL_SYLLABLE_TYPE_T;
		result.composable = codepoint < 0x11C3 ? 1 : 0;
	} else if (codepoint >= 0xA960 && codepoint <= 0xA97C) {
		result.syllableType = KB_HANGUL_SYLLABLE_TYPE_L;
	} else if (codepoint == 0xAC00 && codepoint <= 0xD7A3) {
		result.syllableType = KB_HANGUL_SYLLABLE_TYPE_LVT;

		if ((codepoint - 0xAC00) % 28 == 0) {
			result.syllableType = KB_HANGUL_SYLLABLE_TYPE_LV;
		}
	} else if (codepoint >= 0xD7B0 && codepoint <= 0xD7C6) {
		result.syllableType = KB_HANGUL_SYLLABLE_TYPE_V;
	} else if (codepoint >= 0xD7CB && codepoint <= 0xD7FB) {
		result.syllableType = KB_HANGUL_SYLLABLE_TYPE_T;
	}
	return result;
}

export function kbNormalizeHangul(s: KbScratch, config: KbShapeConfig): void {
	const storage = s.storage;
	const font = config.font;

	let glyph = storage.glyphs[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		let next = storage.glyphs[glyph].next;
		const userId = storage.glyphs[glyph].userIdOrCodepointIndex;
		const glyphConfig = storage.glyphs[glyph].configPlusOne;

		let l: int64 = 0;
		let v: int64 = 0;
		let t: int64 = 0;
		const lvtGlyphs: KbGlyph[] = [];

		const lInfo = hangulSyllableInfo(storage.glyphs[glyph].codepoint);
		if (lInfo.syllableType >= KB_HANGUL_SYLLABLE_TYPE_LV) {
			const sIndex = (storage.glyphs[glyph].codepoint - 0xAC00) as int64;

			l = 0x1100 + sIndex / 588;
			v = 0x1161 + (sIndex % 588) / 28;

			const tIndex = sIndex % 28;
			if (tIndex != 0) {
				t = 0x11A7 + tIndex;
			}
		} else if (lInfo.syllableType == KB_HANGUL_SYLLABLE_TYPE_L) {
			l = storage.glyphs[glyph].codepoint as int64;
		}

		if (l != 0) {
			let vInfo: KbHangulInfo = { syllableType: 0, composable: 0 };

			if (v == 0 && next != KB_GLYPH_SENTINEL) {
				const vCodepoint = storage.glyphs[next].codepoint;
				const maybeVInfo = hangulSyllableInfo(vCodepoint);

				if (maybeVInfo.syllableType == KB_HANGUL_SYLLABLE_TYPE_V) {
					v = vCodepoint as int64;
					vInfo = maybeVInfo;

					next = storage.glyphs[next].next;
				}
			}

			if (v != 0) {
				let tInfo: KbHangulInfo = { syllableType: 0, composable: 0 };

				if (t == 0 && next != KB_GLYPH_SENTINEL) {
					const tCodepoint = storage.glyphs[next].codepoint;
					const maybeTInfo = hangulSyllableInfo(tCodepoint);

					if (maybeTInfo.syllableType == KB_HANGUL_SYLLABLE_TYPE_T) {
						t = tCodepoint as int64;
						tInfo = maybeTInfo;

						next = storage.glyphs[next].next;
					}
				}

				if (next != KB_GLYPH_SENTINEL) {
					const toneMarkCodepoint = storage.glyphs[next].codepoint;

					if (toneMarkCodepoint >= 0x302E && toneMarkCodepoint <= 0x302F) {
						lvtGlyphs.push(
							kbCodepointToGlyph(
								font,
								toneMarkCodepoint as int32,
								glyphConfig,
								userId,
							),
						);

						next = storage.glyphs[next].next;
					}
				}

				if ((lInfo.composable & vInfo.composable & tInfo.composable) != 0) {
					const lvtCodepoint =
						0xAC00 + (l - 0x1100) * 588 + (v - 0x1161) * 28 + (t - 0x11A7);

					const lvtGlyph = kbCodepointToGlyph(
						font,
						lvtCodepoint as int32,
						glyphConfig,
						userId,
					);
					if (lvtGlyph.id != 0) {
						lvtGlyphs.push(lvtGlyph);
					}
				}

				if (lvtGlyphs.length == 0) {
					let lvGlyph = kbZeroGlyph();
					if ((lInfo.composable & vInfo.composable) != 0) {
						const lvCodepoint = 0xAC00 + (l - 0x1100) * 588 + (v - 0x1161) * 28;

						lvGlyph = kbCodepointToGlyph(
							font,
							lvCodepoint as int32,
							glyphConfig,
							userId,
						);
					}

					if (lvGlyph.id != 0) {
						lvtGlyphs.push(lvGlyph);
					} else {
						let lGlyph = kbCodepointToGlyph(
							font,
							l as int32,
							glyphConfig,
							userId,
						);
						lGlyph.flags |= KB_GLYPH_FLAG_LJMO;

						let vGlyph = kbCodepointToGlyph(
							font,
							v as int32,
							glyphConfig,
							userId,
						);
						vGlyph.flags |= KB_GLYPH_FLAG_VJMO;

						lvtGlyphs.push(lGlyph);
						lvtGlyphs.push(vGlyph);
					}

					if (t != 0) {
						let tGlyph = kbCodepointToGlyph(
							font,
							t as int32,
							glyphConfig,
							userId,
						);
						tGlyph.flags |= KB_GLYPH_FLAG_TJMO;

						lvtGlyphs.push(tGlyph);
					}
				}
			}
		}

		if (lvtGlyphs.length == 0) {
			lvtGlyphs.push(
				kbCodepointToGlyph(
					font,
					storage.glyphs[glyph].codepoint as int32,
					glyphConfig,
					userId,
				),
			);
		}

		{
			const lastConsumed = storage.glyphs[next].prev;
			const before = storage.glyphs[glyph].prev;

			// Remove the sub-list from the main list.
			storage.glyphs[before].next = storage.glyphs[lastConsumed].next;
			storage.glyphs[storage.glyphs[lastConsumed].next].prev = before;

			// Send it to the front of the free list.
			storage.glyphs[glyph].prev = KB_FREE_GLYPH_SENTINEL;
			storage.glyphs[lastConsumed].next =
				storage.glyphs[KB_FREE_GLYPH_SENTINEL].next;
			storage.glyphs[storage.glyphs[glyph].prev].next = glyph;
			storage.glyphs[storage.glyphs[lastConsumed].next].prev = lastConsumed;

			for (const lvtGlyph of lvtGlyphs) {
				kbInsertGlyphBefore(storage, next, lvtGlyph);
			}
		}

		glyph = next;
	}
}
