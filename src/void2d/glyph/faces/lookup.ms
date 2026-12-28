import {
	Vertex,
	findGlyphIndex,
	getFontVMetrics,
	getGlyphHMetrics,
	getGlyphKernInfoAdvance,
	getGlyphShape,
	unitsPerEm,
} from "../../trueType";
import { FaceBytes, GlyphFace, faceAt, state } from "../state";
import { gposKern } from "../gpos";
import { applySynthetic } from "../outline";
import { NOT_RECENT, glyphOf, keep } from "../recentGlyphs";
import { needSlots } from "../spans";

when (voidColourEmoji) {
	import { colourFaceGlyphIndex } from "../colour/faces";
}

when (voidSprites) {
	import { spriteIndex } from "../../spriteGlyph";
}

when (emcc || js) {
	import {
		BROWSER_UNITS_PER_EM,
		browserAdvance,
		browserGlyph,
		browserVMetrics,
	} from "../platform";
}

export function validFace(face: int32): boolean {
	return face >= 0 && face < (state.faces.length as int32);
}

export function isSynthetic(face: GlyphFace): boolean {
	return face.emboldenUnits > 0.0 || face.skew != 0.0;
}

export function void2dGlyphFaceIsPlatform(face: int32): int32 {
	return validFace(face) && state.faces[face].platform != null ? 1 : 0;
}

when (emcc || js) {
	export function void2dGlyphFaceIsBrowserEmoji(face: int32): boolean {
		return validFace(face) && state.faces[face].browserEmoji;
	}

	export function void2dGlyphBrowserEmoji(
		face: int32,
		codepoints: int32[],
	): int32 {
		const platform = faceAt(face).platform;
		return platform == null ? 0 : browserGlyph(platform, codepoints);
	}
}

export function void2dGlyphColourOnly(face: int32): int32 {
	return validFace(face) && state.faces[face].colourOnly ? 1 : 0;
}

export function glyphFaceBytes(face: int32): FaceBytes | null {
	if (!validFace(face) || state.faces[face].sprite || state.faces[face].browser) {
		return null;
	}
	return state.faces[face].bytes;
}

export function void2dGlyphScale(face: int32, sizePx: float32): float32 {
	if (!validFace(face)) {
		return 0.0;
	}
	when (emcc || js) {
		if (state.faces[face].browser) {
			return sizePx / BROWSER_UNITS_PER_EM;
		}
	}
	const f = state.faces[face];
	if (f.unitsPerEm < 0) {
		f.unitsPerEm = unitsPerEm(f.info);
	}
	return sizePx / (f.unitsPerEm as float32);
}

export function void2dGlyphLookups(): uint32 {
	return state.glyphLookups;
}

export function findGlyph(face: GlyphFace, codepoint: int32): int32 {
	state.glyphLookups++;
	when (voidColourEmoji) {
		if (face.colourOnly) {
			return colourFaceGlyphIndex(
				face.colourHandle,
				face.bytes.data,
				codepoint,
			);
		}
	}
	const recent = face.recentGlyphs.glyphOf(codepoint);
	if (recent != NOT_RECENT) {
		return recent;
	}
	const glyph = mappedGlyph(face, codepoint);
	face.recentGlyphs.keep(codepoint, glyph);
	return glyph;
}

function mappedGlyph(face: GlyphFace, codepoint: int32): int32 {
	const hit = face.glyphIndices.get(codepoint);
	if (hit != null) {
		return hit;
	}
	when (emcc || js) {
		const platform = face.platform;
		if (face.browser && platform != null) {
			const drawn = browserGlyph(platform, [codepoint]);
			face.glyphIndices.set(codepoint, drawn);
			return drawn;
		}
	}
	const glyph = findGlyphIndex(face.info, codepoint);
	face.glyphIndices.set(codepoint, glyph);
	return glyph;
}

export function void2dGlyphIndex(face: int32, codepoint: int32): int32 {
	if (!validFace(face)) {
		return 0;
	}
	when (voidSprites) {
		if (state.faces[face].sprite) {
			return spriteIndex(codepoint);
		}
	}
	return findGlyph(state.faces[face], codepoint);
}

export function advanceUnits(face: GlyphFace, glyph: int32): int32 {
	when (emcc || js) {
		const platform = face.platform;
		if (face.browser && platform != null) {
			const advance = browserAdvance(platform, glyph, BROWSER_UNITS_PER_EM);
			return Math.floor(advance + 0.5) as int32;
		}
	}
	const hit = face.advanceUnits.get(glyph);
	if (hit != null) {
		return hit;
	}
	const advance = getGlyphHMetrics(face.info, glyph).advance;
	face.advanceUnits.set(glyph, advance);
	return advance;
}

when (voidSprites) {
	export function spriteAsciiUnits(face: GlyphFace): float32 {
		if (face.asciiUnits > 0.0) {
			return face.asciiUnits;
		}
		let widest: int32 = 0;
		for (let codepoint: int32 = 32; codepoint < 127; codepoint++) {
			const glyph = findGlyphIndex(face.info, codepoint);
			if (glyph == 0) {
				continue;
			}
			const metrics = getGlyphHMetrics(face.info, glyph);
			if (metrics.advance > widest) {
				widest = metrics.advance;
			}
		}
		face.asciiUnits = widest as float32;
		return face.asciiUnits;
	}
}

export function void2dGlyphAdvance(
	face: int32,
	glyph: int32,
	sizePx: float32,
): float32 {
	if (!validFace(face)) {
		return 0.0;
	}
	const f = faceAt(face);
	when (voidSprites) {
		if (f.sprite) {
			if (glyph <= 0) {
				return 0.0;
			}
			return spriteAsciiUnits(f) * void2dGlyphScale(face, sizePx);
		}
	}
	if (
		(f.colourOnly || f.platform != null) && (glyph < 0 || glyph >= f.glyphCount)
	) {
		return 0.0;
	}
	when (emcc || js) {
		const platform = f.platform;
		if (f.browserEmoji && platform != null) {
			return browserAdvance(platform, glyph, sizePx);
		}
	}
	return (
		((advanceUnits(f, glyph) as float32) + f.emboldenUnits) *
		void2dGlyphScale(face, sizePx)
	);
}

export function void2dGlyphEmbolden(face: int32, sizePx: float32): float32 {
	if (!validFace(face)) {
		return 0.0;
	}
	return state.faces[face].emboldenUnits * void2dGlyphScale(face, sizePx);
}

export function void2dGlyphKern(
	face: int32,
	left: int32,
	right: int32,
	sizePx: float32,
): float32 {
	if (!validFace(face)) {
		return 0.0;
	}
	const f = faceAt(face);
	if (f.sprite || f.browser) {
		return 0.0;
	}
	const key: uint64 =
		(((left as uint32) as uint64) << 32) | ((right as uint32) as uint64);
	const hit = f.kernUnits.get(key);
	if (hit != null) {
		return (hit as float32) * void2dGlyphScale(face, sizePx);
	}
	const units =
		f.kernLookups.length > 0
			? gposKern(f.info, f.kernLookups, left, right)
			: getGlyphKernInfoAdvance(f.info, left, right);
	f.kernUnits.set(key, units);
	return (units as float32) * void2dGlyphScale(face, sizePx);
}

export struct VMetrics {
	ascent: int32;
	descent: int32;
	lineGap: int32;
}

export function lineUnits(this vertical: VMetrics): int32 {
	return vertical.ascent - vertical.descent + vertical.lineGap;
}

export function faceVMetrics(face: GlyphFace): VMetrics {
	when (emcc || js) {
		const platform = face.platform;
		if (face.browser && platform != null) {
			const browser = browserVMetrics(platform);
			return {
				ascent: browser.ascent,
				descent: browser.descent,
				lineGap: browser.lineGap,
			};
		}
	}
	if (!face.verticalRead) {
		const vertical = getFontVMetrics(face.info);
		face.ascentUnits = vertical.ascent;
		face.descentUnits = vertical.descent;
		face.lineGapUnits = vertical.lineGap;
		face.verticalRead = true;
	}
	return {
		ascent: face.ascentUnits,
		descent: face.descentUnits,
		lineGap: face.lineGapUnits,
	};
}

export function void2dGlyphFaceMetrics(
	face: int32,
	sizePx: float32,
	out: Span<float32>,
): void {
	needSlots("void2dGlyphFaceMetrics", out.length as int64, 3);
	out[0 .. 3].fill(0.0);
	if (!validFace(face)) {
		return;
	}
	const vertical = faceVMetrics(state.faces[face]);
	const scale = void2dGlyphScale(face, sizePx);
	out[0] = (vertical.ascent as float32) * scale;
	out[1] = ((-vertical.descent) as float32) * scale;
	out[2] = (vertical.lineGap as float32) * scale;
}

export function glyphShape(face: GlyphFace, glyph: int32): Vec<Vertex> {
	let vertices = getGlyphShape(face.info, glyph);
	applySynthetic(vertices, face.emboldenUnits, face.skew);
	return vertices;
}
