import { KB_GLYPH_SENTINEL, KbGlyph } from "../glyph";
import {
	KB_INDIC_SYLLABIC_CLASS_OTHER,
	KB_UNICODE_FLAG_DEFAULT_IGNORABLE,
	KB_UNICODE_FLAG_NON_SPACING_MARK,
} from "../shapeTables";

const ZERO_WIDTH_JOINER: uint32 = 0x200D;
const IGNORABLE_MARK: uint8 =
	KB_UNICODE_FLAG_DEFAULT_IGNORABLE | KB_UNICODE_FLAG_NON_SPACING_MARK;

export struct KbSyllableMachine {
	classCount: uint8;
	stateCount: int64;
	readsUseClass: boolean;
}

export function kbSkipNonCluster(glyphs: KbGlyph[], start: int32, classCount: uint8): int32 {
	let glyph = start;
	while (
		glyph != KB_GLYPH_SENTINEL &&
		(glyphs[glyph].syllabicClass == KB_INDIC_SYLLABIC_CLASS_OTHER ||
			glyphs[glyph].syllabicClass >= classCount)
	) {
		glyph = glyphs[glyph].next;
	}
	return glyph;
}

function staysInUseSyllable(glyphs: KbGlyph[], glyph: int32): boolean {
	return (
		glyphs[glyph].codepoint == ZERO_WIDTH_JOINER ||
		(glyphs[glyph].unicodeFlags & IGNORABLE_MARK) == IGNORABLE_MARK
	);
}

export function endOfSyllable(
	machine: Readonly<KbSyllableMachine>,
	transitions: uint8[],
	glyphs: KbGlyph[],
	start: int32,
): int32 {
	let glyph = start;
	let state: int64 = 0;
	while (glyph != KB_GLYPH_SENTINEL && state < machine.stateCount) {
		const classValue = machine.readsUseClass
			? glyphs[glyph].useClass
			: glyphs[glyph].syllabicClass;
		if (classValue >= machine.classCount) {
			break;
		}
		if (!machine.readsUseClass || !staysInUseSyllable(glyphs, glyph)) {
			const row = (classValue as int64) * machine.stateCount;
			state = ((transitions[(row + state) as int32] as int64) - 1) & 0xFF;
		}
		glyph = glyphs[glyph].next;
	}
	return state >= machine.stateCount ? glyphs[glyph].prev : glyph;
}
