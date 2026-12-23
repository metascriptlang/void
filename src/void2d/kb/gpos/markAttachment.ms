import {
	kbCoverGlyph,
	kbGetLigatureAttach,
	kbGetLigatureAttachAnchor,
	kbGetMarkInfo,
} from "../access";
import { kbBoundsFail, kbU16 } from "../blob";
import {
	KB_GLYPH_CLASS_BASE,
	KB_GLYPH_CLASS_COMPONENT,
	KB_GLYPH_CLASS_LIGATURE,
	KB_GLYPH_CLASS_MARK,
	KB_GLYPH_SENTINEL,
	KbGlyph,
} from "../glyph";
import { kbSkipGlyph } from "../match";
import { kbResolveAnchorXy } from "../resolve";
import { KbScratch } from "../scratch";
import {
	KB_GLYPH_FLAG_FIRST_IN_MULTIPLE_SUBSTITUTION,
	KB_GLYPH_FLAG_LIGATURE,
	KB_GLYPH_FLAG_MULTIPLE_SUBSTITUTION,
	KB_GLYPH_FLAG_NO_BREAK,
	KB_GLYPH_FLAG_USED_IN_GPOS,
	KB_SHAPER_ARABIC,
	KB_SHAPER_DEFAULT,
	KB_SHAPER_HEBREW,
} from "../shapeTables";
import { KbGposStep } from "./step";

const MARK_CLASS_BITS: int32 = 1 << KB_GLYPH_CLASS_MARK;
const BASE_CLASS_BITS: int32 =
	1 |
	(1 << KB_GLYPH_CLASS_BASE) |
	(1 << KB_GLYPH_CLASS_LIGATURE) |
	(1 << KB_GLYPH_CLASS_COMPONENT);

struct KbMarkParent {
	glyph: int32;
	advanceSinceX: int32;
	advanceSinceY: int32;
}

function shaperClearsMarkAdvancesInPostGposFixup(shaper: uint32): boolean {
	return (
		shaper == KB_SHAPER_ARABIC ||
		shaper == KB_SHAPER_DEFAULT ||
		shaper == KB_SHAPER_HEBREW
	);
}

function classBit(classValue: int32): int32 {
	if (classValue > 31) {
		throw kbBoundsFail(
			"glyph class too large for the base class shift",
			classValue as int64,
		);
	}
	return 1 << classValue;
}

function attachGlyph(glyphs: KbGlyph[], parent: int32, child: int32, x: int32, y: int32): void {
	const deltaOffsetX = x - glyphs[child].offsetX;
	const deltaOffsetY = y - glyphs[child].offsetY;

	glyphs[child].offsetX = x;
	glyphs[child].offsetY = y;
	glyphs[child].flags |= KB_GLYPH_FLAG_USED_IN_GPOS | KB_GLYPH_FLAG_NO_BREAK;
	glyphs[child].attachGlyph = parent;

	glyphs[parent].flags |= KB_GLYPH_FLAG_USED_IN_GPOS;

	let middle = glyphs[parent].next;
	while (middle != child) {
		glyphs[middle].flags |= KB_GLYPH_FLAG_NO_BREAK;
		middle = glyphs[middle].next;
	}

	let post = glyphs[child].next;
	while (post != KB_GLYPH_SENTINEL) {
		if (glyphs[post].attachGlyph == child) {
			glyphs[post].offsetX += deltaOffsetX;
			glyphs[post].offsetY += deltaOffsetY;
		}
		post = glyphs[post].next;
	}
}

function attachAtAnchors(
	s: KbScratch,
	parent: KbMarkParent,
	mark: int32,
	parentAnchorAt: int64,
	markAnchorAt: int64,
): void {
	const glyphs = s.storage.glyphs;
	const parentAnchor = kbResolveAnchorXy(s, parentAnchorAt);
	const markAnchor = kbResolveAnchorXy(s, markAnchorAt);
	attachGlyph(
		glyphs,
		parent.glyph,
		mark,
		glyphs[parent.glyph].offsetX - parent.advanceSinceX + (parentAnchor.x - markAnchor.x),
		glyphs[parent.glyph].offsetY - parent.advanceSinceY + (parentAnchor.y - markAnchor.y),
	);
}

function continuesMultipleSubstitution(glyphs: KbGlyph[], glyph: int32): boolean {
	const sequenceFlags =
		glyphs[glyph].flags &
		(KB_GLYPH_FLAG_FIRST_IN_MULTIPLE_SUBSTITUTION | KB_GLYPH_FLAG_MULTIPLE_SUBSTITUTION);
	return (
		sequenceFlags == KB_GLYPH_FLAG_MULTIPLE_SUBSTITUTION &&
		(glyphs[glyphs[glyph].prev].classValue as int32) != KB_GLYPH_CLASS_MARK
	);
}

function findMarkBase(
	step: Readonly<KbGposStep>,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
	baseCoverage: int64,
): KbMarkParent {
	const glyphs = s.storage.glyphs;
	const toMark = step.lookup.type == 6;
	const baseClasses = toMark ? MARK_CLASS_BITS : BASE_CLASS_BITS;
	const countMarkAdvances = !shaperClearsMarkAdvancesInPostGposFixup(s.shaper);
	let found: KbMarkParent = { glyph: KB_GLYPH_SENTINEL, advanceSinceX: 0, advanceSinceY: 0 };

	let prevGlyph = glyphs[step.glyph].prev;
	while (prevGlyph != KB_GLYPH_SENTINEL) {
		const prevClass = glyphs[prevGlyph].classValue as int32;
		if (countMarkAdvances || prevClass != KB_GLYPH_CLASS_MARK) {
			found.advanceSinceX += glyphs[prevGlyph].advanceX;
			found.advanceSinceY += glyphs[prevGlyph].advanceY;
		}

		if (!kbSkipGlyph(s, prevGlyph, step.lookup, step.regularSkipFlags)) {
			if ((classBit(prevClass) & baseClasses) != 0) {
				if (
					toMark ||
					!continuesMultipleSubstitution(glyphs, prevGlyph) ||
					kbCoverGlyph(m, baseCoverage, glyphs[prevGlyph].id as int32).valid
				) {
					found.glyph = prevGlyph;
					break;
				}
			} else if (toMark) {
				break;
			}
		}
		prevGlyph = glyphs[prevGlyph].prev;
	}
	return found;
}

function marksSameComponent(glyphs: KbGlyph[], base: int32, mark: int32): boolean {
	return (
		(glyphs[base].ligatureUid == glyphs[mark].ligatureUid &&
			glyphs[base].ligatureComponentIndexPlusOne ==
				glyphs[mark].ligatureComponentIndexPlusOne) ||
		((glyphs[base].flags | glyphs[mark].flags) & KB_GLYPH_FLAG_LIGATURE) != 0
	);
}

export function markToBaseAdjustment(
	this ref step: KbGposStep,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
): boolean {
	const glyphs = s.storage.glyphs;
	const base = step.base;
	const baseCoverage = base + m.kbU16(base + 4);
	const found = findMarkBase(step, s, m, baseCoverage);
	if (found.glyph == KB_GLYPH_SENTINEL) {
		return false;
	}
	if (step.lookup.type != 4 && !marksSameComponent(glyphs, found.glyph, step.glyph)) {
		return false;
	}

	const baseCover = kbCoverGlyph(m, baseCoverage, glyphs[found.glyph].id as int32);
	if (!baseCover.valid) {
		return false;
	}
	const markClassCount = m.kbU16(base + 6) as int64;
	const baseArray = base + m.kbU16(base + 10);
	const baseAnchorOffsets = baseArray + 2 + baseCover.index * markClassCount * 2;
	const markInfo = kbGetMarkInfo(m, base, m.kbU16(base + 8), step.coverIndex);
	const markClass = m.kbU16(markInfo.record) as int64;
	const baseAnchorOffset = m.kbU16(baseAnchorOffsets + markClass * 2);
	if (baseAnchorOffset == 0) {
		return false;
	}

	attachAtAnchors(s, found, step.glyph, baseArray + baseAnchorOffset, markInfo.anchor);
	return true;
}

function findMarkLigature(step: Readonly<KbGposStep>, s: KbScratch): KbMarkParent {
	const glyphs = s.storage.glyphs;
	let found: KbMarkParent = { glyph: KB_GLYPH_SENTINEL, advanceSinceX: 0, advanceSinceY: 0 };

	let prevGlyph = glyphs[step.glyph].prev;
	while (prevGlyph != KB_GLYPH_SENTINEL) {
		found.advanceSinceX += glyphs[prevGlyph].advanceX;
		found.advanceSinceY += glyphs[prevGlyph].advanceY;

		if (
			!kbSkipGlyph(s, prevGlyph, step.lookup, step.regularSkipFlags) &&
			(classBit(glyphs[prevGlyph].classValue as int32) & BASE_CLASS_BITS) != 0
		) {
			found.glyph = prevGlyph;
			break;
		}
		prevGlyph = glyphs[prevGlyph].prev;
	}
	return found;
}

export function markToLigatureAdjustment(
	this ref step: KbGposStep,
	s: KbScratch,
	m: Readonly<Span<uint8>>,
): boolean {
	const glyphs = s.storage.glyphs;
	const base = step.base;
	const mark = step.glyph;
	const found = findMarkLigature(step, s);
	if (found.glyph == KB_GLYPH_SENTINEL) {
		return false;
	}

	const ligatureCover = kbCoverGlyph(
		m,
		base + m.kbU16(base + 4),
		glyphs[found.glyph].id as int32,
	);
	if (!ligatureCover.valid) {
		return false;
	}
	const ligatureArray = base + m.kbU16(base + 10);
	const ligatureAttach = kbGetLigatureAttach(m, ligatureArray, ligatureCover.index);
	const markInfo = kbGetMarkInfo(m, base, m.kbU16(base + 8), step.coverIndex);

	const attachCount = m.kbU16(ligatureAttach) as int64;
	const componentIndexPlusOne: int64 =
		glyphs[mark].ligatureUid == glyphs[found.glyph].uid
			? (glyphs[mark].ligatureComponentIndexPlusOne as int64)
			: attachCount;
	if (componentIndexPlusOne > attachCount) {
		return false;
	}
	if (attachCount == 0) {
		throw kbBoundsFail("mark to ligature attach with no components", ligatureAttach);
	}
	const anchorIndex = (componentIndexPlusOne != 0 ? componentIndexPlusOne : attachCount) - 1;

	const ligatureAnchorAt = kbGetLigatureAttachAnchor(
		m,
		base,
		ligatureAttach,
		m.kbU16(markInfo.record),
		anchorIndex,
	);
	if (ligatureAnchorAt == 0) {
		throw kbBoundsFail("mark to ligature anchor offset is null", ligatureAttach);
	}
	attachAtAnchors(s, found, mark, ligatureAnchorAt, markInfo.anchor);

	glyphs[mark].ligatureComponentIndexPlusOne = (componentIndexPlusOne & 0xFFFF) as uint16;
	glyphs[mark].ligatureUid = glyphs[found.glyph].uid;
	glyphs[mark].advanceX = 0;
	glyphs[mark].advanceY = 0;
	return true;
}
