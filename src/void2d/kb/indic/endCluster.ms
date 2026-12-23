import { kbBoundsFail } from "../blob";
import { KbShapeConfig } from "../config";
import { kbDllistInsertAfter, kbDllistInsertBefore, kbDllistRemove } from "../dllist";
import { KB_GLYPH_SENTINEL } from "../glyph";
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
import { NO_GLYPH, JOINER_CLASSES, CONSONANT_CLASSES } from "./classes";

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

export function kbIndicEndCluster(s: KbScratch, config: KbShapeConfig): void {
	const storage = s.storage;
	const g = storage.glyphs;
	if (g[KB_GLYPH_SENTINEL].next == KB_GLYPH_SENTINEL) {
		return;
	}

	const pref = config.pref;
	const viramaId = config.virama.id;
	let glyph = g[KB_GLYPH_SENTINEL].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		if (viramaId != 0 && g[glyph].id == viramaId) {
			g[glyph].syllabicClass = KB_INDIC_SYLLABIC_CLASS_HALANT;
			g[glyph].flags &= ~(
				KB_GLYPH_FLAG_LIGATURE | KB_GLYPH_FLAG_MULTIPLE_SUBSTITUTION
			);
		} else if ((g[glyph].flags & KB_GLYPH_FLAG_LIGATURE) != 0) {
			g[glyph].syllabicClass = KB_INDIC_SYLLABIC_CLASS_COUNT;
		}
		glyph = g[glyph].next;
	}

	let baseGlyph = KB_GLYPH_SENTINEL;
	{
		let afterPreBase = g[KB_GLYPH_SENTINEL].next;
		while (
			afterPreBase != KB_GLYPH_SENTINEL &&
			g[afterPreBase].syllabicPosition < KB_SYLLABIC_POSITION_SYLLABLE_BASE
		) {
			afterPreBase = g[afterPreBase].next;
		}

		if (afterPreBase != KB_GLYPH_SENTINEL) {
			baseGlyph = afterPreBase;

			if (pref != 0 && g[afterPreBase].next != KB_GLYPH_SENTINEL) {
				let atGlyph = g[afterPreBase].next;
				while (
					atGlyph != KB_GLYPH_SENTINEL &&
					(g[atGlyph].flags & KB_GLYPH_FLAG_PREF) == 0
				) {
					atGlyph = g[atGlyph].next;
				}

				let prefable = atGlyph;
				if (
					prefable != KB_GLYPH_SENTINEL &&
					((g[prefable].flags & KB_GLYPH_FLAG_GENERATED_BY_GSUB) == 0 ||
						(g[prefable].flags & KB_GLYPH_FLAG_LIGATURE) == 0 ||
						(g[prefable].flags & KB_GLYPH_FLAG_MULTIPLE_SUBSTITUTION) != 0)
				) {
					while (
						prefable != KB_GLYPH_SENTINEL &&
						g[prefable].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT
					) {
						prefable = g[prefable].next;
					}

					if (prefable != KB_GLYPH_SENTINEL) {
						g[prefable].syllabicPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;
						baseGlyph = prefable;
					}
				}
			}

			if (config.script == KB_SCRIPT_MALAYALAM) {
				let atGlyph = g[baseGlyph].next;
				while (atGlyph != KB_GLYPH_SENTINEL) {
					while (
						atGlyph != KB_GLYPH_SENTINEL &&
						kbInSet32(g[atGlyph].syllabicClass, JOINER_CLASSES)
					) {
						atGlyph = g[atGlyph].next;
					}

					if (
						atGlyph != KB_GLYPH_SENTINEL &&
						g[atGlyph].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT
					) {
						atGlyph = g[atGlyph].next;
					} else {
						break;
					}

					while (
						atGlyph != KB_GLYPH_SENTINEL &&
						kbInSet32(g[atGlyph].syllabicClass, JOINER_CLASSES)
					) {
						atGlyph = g[atGlyph].next;
					}

					if (atGlyph != KB_GLYPH_SENTINEL) {
						if (
							kbInSet32(g[atGlyph].syllabicClass, CONSONANT_CLASSES) &&
							g[atGlyph].syllabicPosition ==
								KB_SYLLABIC_POSITION_BELOWBASE_CONSONANT
						) {
							g[atGlyph].syllabicPosition = KB_SYLLABIC_POSITION_SYLLABLE_BASE;
							baseGlyph = atGlyph;
						}
					}
				}
			}
		}

		if (
			baseGlyph != KB_GLYPH_SENTINEL &&
			g[baseGlyph].prev != KB_GLYPH_SENTINEL &&
			g[baseGlyph].syllabicPosition > KB_SYLLABIC_POSITION_SYLLABLE_BASE
		) {
			baseGlyph = g[baseGlyph].prev;
		}

		if (
			baseGlyph == KB_GLYPH_SENTINEL &&
			g[g[baseGlyph].prev].syllabicClass == KB_INDIC_SYLLABIC_CLASS_ZWJ
		) {
			baseGlyph = g[baseGlyph].prev;
		}

		if (baseGlyph != KB_GLYPH_SENTINEL) {
			while (
				g[baseGlyph].prev != KB_GLYPH_SENTINEL &&
				kbInSet32(g[baseGlyph].syllabicClass, NUKTA_OR_HALANT_CLASSES)
			) {
				baseGlyph = g[baseGlyph].prev;
			}
		}
	}

	if (
		g[baseGlyph].prev != KB_GLYPH_SENTINEL &&
		g[KB_GLYPH_SENTINEL].prev != g[KB_GLYPH_SENTINEL].next
	) {
		const firstGlyph = g[KB_GLYPH_SENTINEL].next;
		let to = g[baseGlyph].prev;
		if (baseGlyph == KB_GLYPH_SENTINEL) {
			to = g[to].prev;
		}

		if (
			config.script != KB_SCRIPT_MALAYALAM && config.script != KB_SCRIPT_TAMIL
		) {
			let lastGlyph = g[to].next;

			while (true) {
				while (
					to != firstGlyph &&
					!kbInSet32(g[to].syllabicClass, MATRA_HALANT_CLASSES)
				) {
					lastGlyph = to;
					to = g[to].prev;
				}

				if (
					g[to].syllabicClass != KB_INDIC_SYLLABIC_CLASS_HALANT ||
					g[to].syllabicPosition == KB_SYLLABIC_POSITION_PREBASE_MATRA
				) {
					to = firstGlyph;

					break;
				} else if (
					to != firstGlyph &&
					lastGlyph != KB_GLYPH_SENTINEL &&
					g[lastGlyph].syllabicClass == KB_INDIC_SYLLABIC_CLASS_ZWJ
				) {
					to = g[to].prev;
				} else {
					break;
				}
			}
		}

		if (
			to != firstGlyph &&
			g[to].syllabicPosition != KB_SYLLABIC_POSITION_PREBASE_MATRA
		) {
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
	}

	let first = g[KB_GLYPH_SENTINEL].next;
	const second = g[first].next;
	if (
		g[first].syllabicPosition == KB_SYLLABIC_POSITION_RA_TO_BECOME_REPH &&
		second != KB_GLYPH_SENTINEL &&
		g[second].syllabicPosition != KB_SYLLABIC_POSITION_RA_TO_BECOME_REPH
	) {
		const rephPosition = config.indicScriptProperties.rephPosition;
		let to = NO_GLYPH;

		glyph = first;
		while (glyph != baseGlyph) {
			const next = g[glyph].next;

			if (g[glyph].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT) {
				to = glyph;

				if (next != baseGlyph) {
					const nextClass = g[next].syllabicClass;

					if (
						nextClass == KB_INDIC_SYLLABIC_CLASS_ZWJ ||
						nextClass == KB_INDIC_SYLLABIC_CLASS_ZWNJ
					) {
						to = next;
					}
				}

				break;
			}

			glyph = next;
		}

		if (to == NO_GLYPH) {
			match (rephPosition) {
				KB_REPH_POSITION_AFTER_SUBJOINED => {
					glyph = baseGlyph;
					while (glyph != KB_GLYPH_SENTINEL) {
						if (
							kbInSet32(
								g[glyph].syllabicPosition,
								REPH_AFTER_SUBJOINED_POSITIONS,
							)
						) {
							to = g[glyph].prev;

							break;
						}
						glyph = g[glyph].next;
					}
				},
				KB_REPH_POSITION_AFTER_MAIN => {
					glyph = baseGlyph;
					while (glyph != KB_GLYPH_SENTINEL) {
						if (g[glyph].syllabicPosition > KB_SYLLABIC_POSITION_AFTER_MAIN) {
							to = g[glyph].prev;

							break;
						}
						glyph = g[glyph].next;
					}
				},
				_ => {
				},
			};
		}

		if (to == NO_GLYPH) {
			glyph = g[KB_GLYPH_SENTINEL].prev;
			while (glyph != KB_GLYPH_SENTINEL) {
				if (g[glyph].syllabicPosition != KB_SYLLABIC_POSITION_SMVD) {
					to = glyph;

					break;
				}
				glyph = g[glyph].prev;
			}

			if (to == NO_GLYPH) {
				throw kbBoundsFail("reph fallback found no glyph outside SMVD", 0);
			}

			if (g[to].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT) {
				let matra = g[baseGlyph].next;
				while (matra != to) {
					if (kbInSet32(g[matra].syllabicClass, MATRA_MEDIAL_CLASSES)) {
						to = g[to].prev;
					}
					matra = g[matra].next;
				}
			}
		}

		if (to != NO_GLYPH && first != to) {
			kbDllistRemove(storage, first);
			kbDllistInsertAfter(storage, first, to);
		}
	}

	if (pref != 0) {
		first = g[KB_GLYPH_SENTINEL].next;
		let prefGlyph = NO_GLYPH;

		glyph = g[baseGlyph].next;
		while (glyph != KB_GLYPH_SENTINEL) {
			if ((g[glyph].flags & KB_GLYPH_FLAG_PREF) != 0) {
				prefGlyph = glyph;

				break;
			}
			glyph = g[glyph].next;
		}

		if (prefGlyph != NO_GLYPH) {
			if ((g[prefGlyph].flags & KB_GLYPH_FLAG_GENERATED_BY_GSUB) != 0) {
				let to = first;

				let last = baseGlyph;
				glyph = g[baseGlyph].prev;
				while (glyph != KB_GLYPH_SENTINEL) {
					if (kbInSet32(g[glyph].syllabicClass, MATRA_MEDIAL_HALANT_CLASSES)) {
						to = last;

						break;
					}

					last = glyph;
					glyph = g[glyph].prev;
				}

				if (to != first) {
					const prev = g[to].prev;
					const currentClass = g[to].syllabicClass;

					if (
						g[prev].syllabicClass == KB_INDIC_SYLLABIC_CLASS_HALANT &&
						kbInSet32(currentClass, JOINER_CLASSES)
					) {
						to = g[to].next;
					}
				}

				kbDllistRemove(storage, prefGlyph);
				kbDllistInsertBefore(storage, prefGlyph, to);
			}
		}
	}

	first = g[KB_GLYPH_SENTINEL].next;

	if (
		g[first].syllabicPosition == KB_SYLLABIC_POSITION_PREBASE_MATRA &&
		s.clusterAtStartOfWord
	) {
		g[first].flags |= KB_GLYPH_FLAG_INIT;
	}
}
