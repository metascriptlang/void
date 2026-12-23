import { FACE_NO_BASE, GlyphFace, ITALIC_SKEW, faceAt, state } from "../state";
import { faceVMetrics, lineUnits, validFace } from "./lookup";

when (c && (macos || ios || emcc)) {
	import { FACE_NOT_A_FONT } from "../state";
	import { platformInfo, platformOpen, postScriptName } from "../platform";
	import { isSynthetic } from "./lookup";
}

function copyFace(base: GlyphFace): GlyphFace {
	const face = new GlyphFace(base.bytes, base.info);
	face.kernLookups = base.kernLookups;
	face.emboldenUnits = base.emboldenUnits;
	face.skew = base.skew;
	face.measured = base.measured;
	face.colourHandle = base.colourHandle;
	face.colourOnly = base.colourOnly;
	face.sprite = base.sprite;
	face.platform = base.platform;
	face.browser = base.browser;
	face.asciiUnits = base.asciiUnits;
	face.glyphCount = base.glyphCount;
	face.heights = base.heights;
	face.underlineTop = base.underlineTop;
	face.underlineThickness = base.underlineThickness;
	face.strikeTop = base.strikeTop;
	face.strikeThickness = base.strikeThickness;
	return face;
}

export function void2dGlyphFaceSynthetic(
	face: int32,
	bold: int32,
	italic: int32,
): int32 {
	if (!validFace(face)) {
		return FACE_NO_BASE;
	}
	const synthetic = copyFace(faceAt(face));
	if (bold != 0) {
		const vertical = faceVMetrics(synthetic);
		synthetic.emboldenUnits = (vertical.lineUnits() as float32) / 32.0;
	}
	if (italic != 0) {
		synthetic.skew = ITALIC_SKEW;
	}
	state.faces.push(synthetic);
	return (state.faces.length as int32) - 1;
}

when (c && (macos || ios || emcc)) {
	export function void2dGlyphFacePlatform(base: int32): int32 {
		if (!validFace(base)) {
			return FACE_NO_BASE;
		}
		const f = faceAt(base);
		if (f.sprite || f.colourOnly || f.platform != null || isSynthetic(f)) {
			return FACE_NO_BASE;
		}
		const table = platformInfo(f.bytes.data, f.info.fontstart);
		if (table == null) {
			return FACE_NOT_A_FONT;
		}
		const name = postScriptName(f.bytes.data, f.info.fontstart);
		if (name == "") {
			return FACE_NOT_A_FONT;
		}
		const platform = platformOpen(
			null,
			f.bytes.data,
			name,
			table.glyphCount,
			table.unitsPerEm,
		);
		if (platform == null) {
			return FACE_NOT_A_FONT;
		}
		const face = copyFace(f);
		face.layout = table.layout;
		face.platform = platform;
		face.glyphCount = table.glyphCount;
		face.measured = false;
		state.faces.push(face);
		return (state.faces.length as int32) - 1;
	}
}

when (voidSprites) {
	export function void2dGlyphFaceSprite(base: int32): int32 {
		if (!validFace(base)) {
			return FACE_NO_BASE;
		}
		const f = faceAt(base);
		if (f.sprite || f.colourOnly || f.browser) {
			return FACE_NO_BASE;
		}
		const sprite = copyFace(f);
		sprite.emboldenUnits = 0.0;
		sprite.skew = 0.0;
		sprite.colourHandle = -1;
		sprite.sprite = true;
		sprite.platform = null;
		sprite.asciiUnits = 0.0;
		state.faces.push(sprite);
		return (state.faces.length as int32) - 1;
	}
}
