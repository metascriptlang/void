import { FontId } from "../textStyle";
import { styledAt } from "./faces";
import { addFallback } from "./fallbacks";
import { RegisteredFace, bestFace } from "./registered";
import { NOT_LOADED, addFontEntry, describedFont, ensureDefaultFont } from "./registry";
import { forgetResolutions } from "./resolutions";
import { Font, FontError, FontStyle } from "./types";

const BOLD_WEIGHT: int32 = 600;

function needsBold(this font: Font, matched: RegisteredFace): boolean {
	return font.weight >= BOLD_WEIGHT && matched.weight < BOLD_WEIGHT;
}

function needsItalic(this font: Font, matched: RegisteredFace): boolean {
	return font.style == FontStyle.Italic && matched.style != FontStyle.Italic;
}

when (voidShaper) {
	function isFeatureTag(tag: string): boolean {
		if (tag.length != 4) { return false; }
		for (let i: int32 = 0; i < 4; i++) {
			const c: int32 = tag.charCodeAt(i) as int32;
			if (c < 0x20 || c > 0x7e) { return false; }
		}
		return true;
	}
}

function readKern(font: Font): Result<boolean, FontError> {
	let kern: boolean = true;
	for (const feature of font.features) {
		if (feature.tag.equals("kern")) {
			kern = feature.value != 0;
			continue;
		}
		when (voidShaper) {
			if (!isFeatureTag(feature.tag)) {
				console.log(
					`void2d: font feature "${feature.tag}" is not four printable ASCII ` +
					`characters; font "${font.family}" is refused`,
				);
				return Result.err(FontError.BadFeatureTag);
			}
		} else {
			console.log(
				`void2d: font feature "${feature.tag}" needs the shaper module, built with ` +
				`-d:voidShaper; font "${font.family}" is refused`,
			);
			return Result.err(FontError.NeedsShaper);
		}
	}
	return Result.ok(kern);
}

struct MatchedFaces {
	primary: RegisteredFace;
	face: int32;
	fallbacks: Vec<RegisteredFace>;
}

function matchFamilies(font: Font): Result<MatchedFaces, FontError> {
	let primary: RegisteredFace | null = null;
	let face: int32 = NOT_LOADED;
	let refusal: FontError = FontError.NoFamily;
	let fallbacks: Vec<RegisteredFace> = [];
	for (const family of [font.family, ...font.fallbacks]) {
		const best = bestFace(family, font.weight, font.style);
		if (!best.ok) {
			console.log(
				`void2d: no face is registered for family "${family}" of font "${font.family}"; ` +
				`it is skipped`,
			);
			continue;
		}
		const matched = best.value;
		if (primary != null) {
			fallbacks.push(matched);
			continue;
		}
		const styled = styledAt(
			matched.path, 0, font.needsBold(matched), font.needsItalic(matched),
		);
		if (!styled.ok) {
			console.log(
				`void2d: ${matched.path} did not load ` +
				`(${styled.error.toString()}); family "${family}" of font "${font.family}" ` +
				`is skipped`,
			);
			refusal = FontError.NotLoaded;
			continue;
		}
		primary = matched;
		face = styled.value;
	}
	if (primary == null) {
		console.log(`void2d: no family of font "${font.family}" loaded; the font is refused`);
		return Result.err(refusal);
	}
	return Result.ok({ primary, face, fallbacks });
}

export function resolveFont(font: Font): Result<FontId, FontError> {
	ensureDefaultFont();
	const known = describedFont(font);
	if (known != null) { return Result.ok(known); }
	const kern = try readKern(font);
	const matched = try matchFamilies(font);
	const id: FontId = addFontEntry({
		face: matched.face,
		path: matched.primary.path,
		kern,
		sizeAdjust: font.sizeAdjust,
		described: true,
		description: { ...font, features: [...font.features], fallbacks: [...font.fallbacks] },
	});
	for (const m of matched.fallbacks) {
		addFallback(id, m.path, 0, font.needsBold(m), font.needsItalic(m));
	}
	forgetResolutions();
	return Result.ok(id);
}
