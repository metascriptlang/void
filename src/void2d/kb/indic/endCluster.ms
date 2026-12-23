import { kbBoundsFail } from "../blob";
import { KbShapeConfig } from "../config";
import { kbDllistInsertAfter, kbDllistInsertBefore, kbDllistRemove } from "../dllist";
import { KB_GLYPH_SENTINEL, KB_NO_GLYPH, KbGlyph, KbGlyphStorage } from "../glyph";
import { kbInSet32, kbSet32 } from "../inset";
import { KbScratch } from "../scratch";
import {
	KB_GLYPH_FLAG_GENERATED_BY_GSUB,
	KB_GLYPH_FLAG_INIT,
	KB_GLYPH_FLAG_LIGATURE,
	KB_GLYPH_FLAG_MULTIPLE_SUBSTITUTION,
	KB_GLYPH_FLAG_PREF,
	KB_INDIC_SYLLABIC_CLASS_CONSONANT_MEDIAL,
	KB_INDIC_SYLLABIC_CLASS_COUNT,
	KB_INDIC_SYLLABIC_CLASS_HALANT,
	KB_INDIC_SYLLABIC_CLASS_MATRA,
	KB_INDIC_SYLLABIC_CLASS_MATRA_POST,
	KB_INDIC_SYLLABIC_CLASS_NUKTA,
	KB_INDIC_SYLLABIC_CLASS_ZWJ,
	KB_INDIC_SYLLABIC_CLASS_ZWNJ,
	KB_REPH_POSITION_AFTER_MAIN,
	KB_REPH_POSITION_AFTER_SUBJOINED,
	KB_SCRIPT_MALAYALAM,
	KB_SCRIPT_TAMIL,
	KB_SYLLABIC_POSITION_AFTER_MAIN,
	KB_SYLLABIC_POSITION_AFTER_POST,
	KB_SYLLABIC_POSITION_BELOWBASE_CONSONANT,
	KB_SYLLABIC_POSITION_POSTBASE_CONSONANT,
	KB_SYLLABIC_POSITION_PREBASE_MATRA,
	KB_SYLLABIC_POSITION_RA_TO_BECOME_REPH,
	KB_SYLLABIC_POSITION_SMVD,
	KB_SYLLABIC_POSITION_SYLLABLE_BASE,
} from "../shapeTables";
import { JOINER_CLASSES, CONSONANT_CLASSES } from "./classes";

const NUKTA_OR_HALANT_CLASSES: uint32 = kbSet32([
	KB_INDIC_SYLLABIC_CLASS_NUKTA,
	KB_INDIC_SYLLABIC_CLASS_HALANT,
]);
const MATRA_HALANT_CLASSES: uint32 = kbSet32([
	KB_INDIC_SYLLABIC_CLASS_MATRA,
	KB_INDIC_SYLLABIC_CLASS_MATRA_POST,
	KB_INDIC_SYLLABIC_CLASS_HALANT,
]);
const MATRA_MEDIAL_CLASSES: uint32 = kbSet32([
	KB_INDIC_SYLLABIC_CLASS_MATRA,
	KB_INDIC_SYLLABIC_CLASS_MATRA_POST,
	KB_INDIC_SYLLABIC_CLASS_CONSONANT_MEDIAL,
]);
const MATRA_MEDIAL_HALANT_CLASSES: uint32 = kbSet32([
	KB_INDIC_SYLLABIC_CLASS_MATRA,
	KB_INDIC_SYLLABIC_CLASS_MATRA_POST,
	KB_INDIC_SYLLABIC_CLASS_CONSONANT_MEDIAL,
	KB_INDIC_SYLLABIC_CLASS_HALANT,
]);
const REPH_AFTER_SUBJOINED_POSITIONS: uint32 = kbSet32([
	KB_SYLLABIC_POSITION_POSTBASE_CONSONANT,
	KB_SYLLABIC_POSITION_AFTER_POST,
	KB_SYLLABIC_POSITION_SMVD,
]);

function classifyViramasAndLigatures(g: KbGlyph[], viramaId: uint16): void {
	let glyph = g[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		if (viramaId != 0 && g[glyph].id == viramaId) {
			g[glyph].syllabicClass = KB_INDIC_SYLLABIC_CLASS_HALANT;
			g[glyph].flags &= ~(KB_GLYPH_FLAG_LIGATURE | KB_GLYPH_FLAG_MULTIPLE_SUBSTITUTION);
		} else if ((g[glyph].flags & KB_GLYPH_FLAG_LIGATURE) != 0) {
			g[glyph].syllabicClass = KB_INDIC_SYLLABIC_CLASS_COUNT;
		}
		glyph = g[glyph].next;
	}
}

function skipJoiners(g: KbGlyph[], from: int32): int32 {
	let glyph = from;
	while (
		glyph != KB_GLYPH_SENTINEL && kbInSet32(g[glyph].syllabicClass, JOINER_CLASSES)
	) {
		glyph = g[glyph].next;
	}
	return glyph;
}

function baseAtUnformedPref(g: KbGlyph[], afterPreBase: int32): int32 {
	let prefable = g[afterPreBase].next;
	while (
		prefable != KB_GLYPH_SENTINEL && (g[prefable].flags & KB_GLYPH_FLAG_PREF) == 0
	) {
		prefable = g[prefable].next;
	}
	if (prefable == KB_GLYPH_SENTINEL) {
		return afterPreBase;
	}

	const flags = g[prefable].flags;
	const formedPref =
		(flags & KB_GLYPH_FLAG_GENERATED_BY_GSUB) != 0 &&
		(flags & KB_GLYPH_FLAG_LIGATURE) != 0 &&
		(flags & KB_GLYPH_FLAG_MULTIPLE_SUBSTITUTION) == 0;
	if (formedPref) {
		return afterPreBase;
	}

	while (
		prefable != KB_GLYPH_SENTINEL &&
		g[prefable].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT
	) {
		prefable = g[prefable].next;
	}
	if (prefable == KB_GLYPH_SENTINEL) {
		return afterPreBase;
	}
	g[prefable].syllabicPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;
	return prefable;
}

function baseAfterMalayalamBelowForms(g: KbGlyph[], from: int32): int32 {
	let base = from;
	let glyph = g[base].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		glyph = skipJoiners(g, glyph);
		if (
			glyph == KB_GLYPH_SENTINEL ||
			g[glyph].syllabicClass != KB_INDIC_SYLLABIC_CLASS_HALANT
		) {
			break;
		}

		glyph = skipJoiners(g, g[glyph].next);
		if (
			glyph != KB_GLYPH_SENTINEL &&
			kbInSet32(g[glyph].syllabicClass, CONSONANT_CLASSES) &&
			g[glyph].syllabicPosition == KB_SYLLABIC_POSITION_BELOWBASE_CONSONANT
		) {
			g[glyph].syllabicPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;
			base = glyph;
		}
	}
	return base;
}

function locateBase(g: KbGlyph[], config: KbShapeConfig): int32 {
	let base = g[KB_GLYPH_SENTINEL].next;
	while (
		base != KB_GLYPH_SENTINEL &&
		g[base].syllabicPosition < KB_SYLLABIC_POSITION_SYLLABLE_BASE
	) {
		base = g[base].next;
	}

	if (base != KB_GLYPH_SENTINEL) {
		if (config.pref != 0) {
			base = baseAtUnformedPref(g, base);
		}
		if (config.script == KB_SCRIPT_MALAYALAM) {
			base = baseAfterMalayalamBelowForms(g, base);
		}
	}

	if (
		base != KB_GLYPH_SENTINEL &&
		g[base].prev != KB_GLYPH_SENTINEL &&
		g[base].syllabicPosition > KB_SYLLABIC_POSITION_SYLLABLE_BASE
	) {
		base = g[base].prev;
	}

	if (
		base == KB_GLYPH_SENTINEL &&
		g[g[base].prev].syllabicClass == KB_INDIC_SYLLABIC_CLASS_ZWJ
	) {
		base = g[base].prev;
	}

	if (base != KB_GLYPH_SENTINEL) {
		while (
			g[base].prev != KB_GLYPH_SENTINEL &&
			kbInSet32(g[base].syllabicClass, NUKTA_OR_HALANT_CLASSES)
		) {
			base = g[base].prev;
		}
	}
	return base;
}

function matraTarget(g: KbGlyph[], firstGlyph: int32, from: int32): int32 {
	let to = from;
	let lastGlyph = g[to].next;

	while (true) {
		while (
			to != firstGlyph && !kbInSet32(g[to].syllabicClass, MATRA_HALANT_CLASSES)
		) {
			lastGlyph = to;
			to = g[to].prev;
		}

		if (
			g[to].syllabicClass != KB_INDIC_SYLLABIC_CLASS_HALANT ||
			g[to].syllabicPosition == KB_SYLLABIC_POSITION_PREBASE_MATRA
		) {
			return firstGlyph;
		}

		const joinedToWhatFollows =
			to != firstGlyph &&
			lastGlyph != KB_GLYPH_SENTINEL &&
			g[lastGlyph].syllabicClass == KB_INDIC_SYLLABIC_CLASS_ZWJ;
		if (!joinedToWhatFollows) {
			return to;
		}
		to = g[to].prev;
	}
}

function reorderMatras(storage: KbGlyphStorage, base: int32, script: uint32): void {
	const g = storage.glyphs;
	const firstGlyph = g[KB_GLYPH_SENTINEL].next;
	if (g[base].prev == KB_GLYPH_SENTINEL || g[KB_GLYPH_SENTINEL].prev == firstGlyph) {
		return;
	}

	let to = g[base].prev;
	if (base == KB_GLYPH_SENTINEL) {
		to = g[to].prev;
	}
	if (script != KB_SCRIPT_MALAYALAM && script != KB_SCRIPT_TAMIL) {
		to = matraTarget(g, firstGlyph, to);
	}
	if (
		to == firstGlyph || g[to].syllabicPosition == KB_SYLLABIC_POSITION_PREBASE_MATRA
	) {
		return;
	}

	let matra = g[to].prev;
	while (matra != KB_GLYPH_SENTINEL) {
		const matraPrev = g[matra].prev;

		if (g[matra].syllabicPosition == KB_SYLLABIC_POSITION_PREBASE_MATRA) {
			kbDllistRemove(storage, matra);
			kbDllistInsertAfter(storage, matra, to);

			to = g[matra].prev;
		}

		matra = matraPrev;
	}
}

function halantBeforeBase(g: KbGlyph[], first: int32, base: int32): int32 {
	let glyph = first;
	while (glyph != base) {
		const next = g[glyph].next;

		if (g[glyph].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT) {
			const nextIsJoiner =
				next != base &&
				(g[next].syllabicClass == KB_INDIC_SYLLABIC_CLASS_ZWJ ||
					g[next].syllabicClass == KB_INDIC_SYLLABIC_CLASS_ZWNJ);
			return nextIsJoiner ? next : glyph;
		}

		glyph = next;
	}
	return KB_NO_GLYPH;
}

function rephTargetByPosition(g: KbGlyph[], base: int32, rephPosition: uint8): int32 {
	let glyph = base;
	while (glyph != KB_GLYPH_SENTINEL) {
		const syllabicPosition = g[glyph].syllabicPosition;
		const pastTarget = match (rephPosition) {
			KB_REPH_POSITION_AFTER_SUBJOINED => kbInSet32(
				syllabicPosition,
				REPH_AFTER_SUBJOINED_POSITIONS,
			),
			KB_REPH_POSITION_AFTER_MAIN => syllabicPosition > KB_SYLLABIC_POSITION_AFTER_MAIN,
			_ => false,
		};
		if (pastTarget) {
			return g[glyph].prev;
		}
		glyph = g[glyph].next;
	}
	return KB_NO_GLYPH;
}

function rephTargetAtSyllableEnd(g: KbGlyph[], base: int32): int32 {
	let to = g[KB_GLYPH_SENTINEL].prev;
	while (
		to != KB_GLYPH_SENTINEL && g[to].syllabicPosition == KB_SYLLABIC_POSITION_SMVD
	) {
		to = g[to].prev;
	}
	if (to == KB_GLYPH_SENTINEL) {
		throw kbBoundsFail("reph fallback found no glyph outside SMVD", 0);
	}

	if (g[to].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT) {
		let matra = g[base].next;
		while (matra != to) {
			if (kbInSet32(g[matra].syllabicClass, MATRA_MEDIAL_CLASSES)) {
				to = g[to].prev;
			}
			matra = g[matra].next;
		}
	}
	return to;
}

function reorderReph(storage: KbGlyphStorage, base: int32, rephPosition: uint8): void {
	const g = storage.glyphs;
	const first = g[KB_GLYPH_SENTINEL].next;
	const second = g[first].next;
	const singleReph =
		g[first].syllabicPosition == KB_SYLLABIC_POSITION_RA_TO_BECOME_REPH &&
		second != KB_GLYPH_SENTINEL &&
		g[second].syllabicPosition != KB_SYLLABIC_POSITION_RA_TO_BECOME_REPH;
	if (!singleReph) {
		return;
	}

	let to = halantBeforeBase(g, first, base);
	if (to == KB_NO_GLYPH) {
		to = rephTargetByPosition(g, base, rephPosition);
	}
	if (to == KB_NO_GLYPH) {
		to = rephTargetAtSyllableEnd(g, base);
	}

	if (first != to) {
		kbDllistRemove(storage, first);
		kbDllistInsertAfter(storage, first, to);
	}
}

function prefTarget(g: KbGlyph[], base: int32): int32 {
	const first = g[KB_GLYPH_SENTINEL].next;
	let to = first;

	let last = base;
	let glyph = g[base].prev;
	while (glyph != KB_GLYPH_SENTINEL) {
		if (kbInSet32(g[glyph].syllabicClass, MATRA_MEDIAL_HALANT_CLASSES)) {
			to = last;
			break;
		}
		last = glyph;
		glyph = g[glyph].prev;
	}

	if (
		to != first &&
		g[g[to].prev].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT &&
		kbInSet32(g[to].syllabicClass, JOINER_CLASSES)
	) {
		to = g[to].next;
	}
	return to;
}

function reorderPref(storage: KbGlyphStorage, base: int32): void {
	const g = storage.glyphs;
	let pref = g[base].next;
	while (pref != KB_GLYPH_SENTINEL && (g[pref].flags & KB_GLYPH_FLAG_PREF) == 0) {
		pref = g[pref].next;
	}

	if (
		pref != KB_GLYPH_SENTINEL &&
		(g[pref].flags & KB_GLYPH_FLAG_GENERATED_BY_GSUB) != 0
	) {
		const to = prefTarget(g, base);
		kbDllistRemove(storage, pref);
		kbDllistInsertBefore(storage, pref, to);
	}
}

export function kbIndicEndCluster(s: KbScratch, config: KbShapeConfig): void {
	const storage = s.storage;
	const g = storage.glyphs;
	if (g[KB_GLYPH_SENTINEL].next == KB_GLYPH_SENTINEL) {
		return;
	}

	classifyViramasAndLigatures(g, config.virama.id);
	const base = locateBase(g, config);
	reorderMatras(storage, base, config.script);
	reorderReph(storage, base, config.indicScriptProperties.rephPosition);
	if (config.pref != 0) {
		reorderPref(storage, base);
	}

	const first = g[KB_GLYPH_SENTINEL].next;
	if (
		g[first].syllabicPosition == KB_SYLLABIC_POSITION_PREBASE_MATRA &&
		s.clusterAtStartOfWord
	) {
		g[first].flags |= KB_GLYPH_FLAG_INIT;
	}
}
