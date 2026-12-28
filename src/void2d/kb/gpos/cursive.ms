import { kbCoverGlyph } from "../access";
import { kbU16 } from "../blob";
import { KB_GLYPH_CLASS_MARK, KB_GLYPH_SENTINEL, KbGlyph } from "../glyph";
import { KB_LOOKUP_FLAG_RIGHT_TO_LEFT, kbNextGlyph } from "../match";
import { KbAnchorXy, kbResolveAnchorXy } from "../resolve";
import { KbScratch } from "../scratch";
import {
	KB_GLYPH_FLAG_CURSIVE,
	KB_GLYPH_FLAG_NO_BREAK,
	KB_GLYPH_FLAG_USED_IN_GPOS,
	KB_SHAPER_ARABIC,
	KB_SHAPER_HEBREW,
} from "../shapeTables";
import { KbGposStep } from "./step";

const CURSIVE_FLAG_START: uint8 = 1 << 0;
const CURSIVE_FLAG_END: uint8 = 1 << 1;

function shaperRtl(shaper: uint32): boolean {
	return shaper == KB_SHAPER_ARABIC || shaper == KB_SHAPER_HEBREW;
}

function alignAdvances(
	glyphs: KbGlyph[],
	prev: int32,
	glyph: int32,
	exitAnchor: KbAnchorXy,
	entryAnchor: KbAnchorXy,
	rtl: boolean,
): void {
	if (!rtl) {
		glyphs[prev].advanceX = glyphs[prev].offsetX + exitAnchor.x;
		const dx = -entryAnchor.x - glyphs[glyph].offsetX;
		glyphs[glyph].advanceX += dx;
		glyphs[glyph].offsetX += dx;
	} else {
		const dx = -exitAnchor.x - glyphs[prev].offsetX;
		glyphs[prev].advanceX += dx;
		glyphs[prev].offsetX += dx;
		glyphs[glyph].advanceX = glyphs[glyph].offsetX + entryAnchor.x;
	}
}

function markCursivePair(glyphs: KbGlyph[], prev: int32, glyph: int32): void {
	glyphs[prev].flags |=
		KB_GLYPH_FLAG_CURSIVE | KB_GLYPH_FLAG_USED_IN_GPOS | KB_GLYPH_FLAG_NO_BREAK;
	glyphs[prev].markOrdering = CURSIVE_FLAG_START;
	glyphs[glyph].flags |= KB_GLYPH_FLAG_CURSIVE | KB_GLYPH_FLAG_USED_IN_GPOS;
	glyphs[glyph].markOrdering = CURSIVE_FLAG_END;

	let between = glyphs[prev].next;
	while (between != glyph) {
		glyphs[between].flags |= KB_GLYPH_FLAG_NO_BREAK;
		glyphs[between].markOrdering = 0;
		between = glyphs[between].next;
	}
}

function shiftCursiveCluster(glyphs: KbGlyph[], from: int32, dy: int32, backward: boolean): void {
	glyphs[from].offsetY += dy;
	glyphs[from].markOrdering = 0;

	const stopFlag = backward ? CURSIVE_FLAG_END : CURSIVE_FLAG_START;
	let glyph = backward ? glyphs[from].prev : glyphs[from].next;
	while (glyph != KB_GLYPH_SENTINEL) {
		if ((glyphs[glyph].markOrdering & stopFlag) != 0) {
			break;
		} else if ((glyphs[glyph].flags & KB_GLYPH_FLAG_CURSIVE) != 0) {
			glyphs[glyph].offsetY += dy;
		} else if (((glyphs[glyph].classValue as int32) & KB_GLYPH_CLASS_MARK) == 0) {
			break;
		}
		glyph = backward ? glyphs[glyph].prev : glyphs[glyph].next;
	}
}

export function cursiveAdjustment(
	this ref step: KbGposStep,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
): boolean {
	const glyphs = s.storage.glyphs;
	const base = step.base;
	const glyph = step.glyph;
	const entryExits = base + 6;

	const prev = kbNextGlyph(s, step.lookup, glyphs[glyph].prev, step.regularSkipFlags, true);
	if (prev == KB_GLYPH_SENTINEL) {
		return false;
	}
	const prevCover = kbCoverGlyph(m, base + m.kbU16(base + 2), glyphs[prev].id as int32);
	if (!prevCover.valid) {
		return false;
	}
	const prevExitOffset = m.kbU16(entryExits + prevCover.index * 4 + 2);
	const entryOffset = m.kbU16(entryExits + step.coverIndex * 4);
	if (prevExitOffset == 0 || entryOffset == 0) {
		return false;
	}

	const exitAnchor = kbResolveAnchorXy(s, base + prevExitOffset);
	const entryAnchor = kbResolveAnchorXy(s, base + entryOffset);
	alignAdvances(glyphs, prev, glyph, exitAnchor, entryAnchor, shaperRtl(s.shaper));
	markCursivePair(glyphs, prev, glyph);

	const dy = glyphs[prev].offsetY + exitAnchor.y - entryAnchor.y - glyphs[glyph].offsetY;
	if ((step.lookup.flags & KB_LOOKUP_FLAG_RIGHT_TO_LEFT) == 0) {
		shiftCursiveCluster(glyphs, glyph, dy, false);
	} else {
		shiftCursiveCluster(glyphs, prev, -dy, true);
	}
	return true;
}
