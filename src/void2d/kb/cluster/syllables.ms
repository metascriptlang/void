import { kbBoundsFail } from "../blob";
import { KB_GLYPH_SENTINEL, KbGlyph } from "../glyph";
import { KB_INDIC_SYLLABIC_CLASS_OTHER } from "../shapeTables";

export struct KbSyllableMachine {
	name: string;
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
			throw kbBoundsFail(
				`${machine.name} class outside the transition table`,
				classValue as int64,
			);
		}
		const row = (classValue as int64) * machine.stateCount;
		state = ((transitions[(row + state) as int32] as int64) - 1) & 0xFF;
		glyph = glyphs[glyph].next;
	}
	return state >= machine.stateCount ? glyphs[glyph].prev : glyph;
}
