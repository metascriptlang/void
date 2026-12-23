when (voidSprites) {
	import { SpriteCell, spriteCell, spriteFace } from "../face";
	import { FontId } from "../textStyle";
	import { fontFace } from "./registry";

	const NO_FACE: int32 = -1;

	struct SpriteOf {
		base: int32;
		face: int32;
	}

	let spriteFaces: Vec<SpriteOf> = [];

	function spriteFaceOf(base: int32): int32 {
		for (const s of spriteFaces) {
			if (s.base == base) { return s.face; }
		}
		const made = spriteFace(base);
		if (!made.ok) {
			console.log(
				`void2d: face ${base} cannot back the sprite glyphs (${made.error.toString()}); ` +
				`its box drawing and block characters come from the font`,
			);
			spriteFaces.push({ base, face: NO_FACE });
			return NO_FACE;
		}
		spriteFaces.push({ base, face: made.value });
		return made.value;
	}

	export function fontSpriteFace(font: FontId): int32 {
		const base: int32 = fontFace(font);
		return base < 0 ? NO_FACE : spriteFaceOf(base);
	}

	export function spriteCellFor(font: FontId, sizePx: float32): SpriteCell {
		const sprite: int32 = fontSpriteFace(font);
		if (sprite < 0) {
			console.log(`void2d: font ${font as int32} has no face to measure a sprite cell from`);
			unreachable;
		}
		return spriteCell(sprite, sizePx);
	}
}
