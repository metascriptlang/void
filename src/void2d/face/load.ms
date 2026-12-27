import { void2dGlyphFaceLoad, void2dGlyphFaceSynthetic } from "../glyph";
when (voidSprites) {
	import "../spriteGlyph";
	import {
		void2dGlyphFaceSprite,
		void2dGlyphFaceIsSprite,
		void2dGlyphSpriteCell,
	} from "../glyph";
}

when (c && (macos || ios)) {
	import { void2dGlyphFacePlatform, void2dGlyphFaceIsPlatform } from "../glyph";
}

when (emcc || js) {
	import { void2dGlyphFaceBrowser, void2dGlyphFaceIsPlatform } from "../glyph";
}

export enum FaceError {
	Unreadable,
	NotAFont,
	OutOfMemory,
	NoBaseFace,
	BadColourTable,
}

function faceResult(code: int32): Result<int32, FaceError> {
	if (code >= 0) { return Result.ok(code); }
	if (code < -5) { unreachable; }
	return match (code) {
		-1 => Result.err(FaceError.Unreadable),
		-2 => Result.err(FaceError.NotAFont),
		-3 => Result.err(FaceError.OutOfMemory),
		-4 => Result.err(FaceError.NoBaseFace),
		_ => Result.err(FaceError.BadColourTable),
	};
}

export function loadFace(path: string, index: int32 = 0): Result<int32, FaceError> {
	return faceResult(void2dGlyphFaceLoad(path, index));
}

export function syntheticFace(
	face: int32,
	bold: boolean,
	italic: boolean,
): Result<int32, FaceError> {
	return faceResult(void2dGlyphFaceSynthetic(face, bold ? 1 : 0, italic ? 1 : 0));
}

export function platformFacesBuilt(): boolean {
	when (c && (macos || ios)) {
		return true;
	} else {
		return false;
	}
}

export function isPlatformFace(face: int32): boolean {
	when (macos || ios || emcc) {
		return void2dGlyphFaceIsPlatform(face) != 0;
	} else {
		return false;
	}
}

export function isSpriteFace(face: int32): boolean {
	when (voidSprites) {
		return void2dGlyphFaceIsSprite(face) != 0;
	} else {
		return false;
	}
}

when (voidSprites) {
	export function spriteFace(base: int32): Result<int32, FaceError> {
		return faceResult(void2dGlyphFaceSprite(base));
	}

	let cellSlots: Vec<int32> = [0, 0, 0, 0, 0, 0];

	export struct SpriteCell {
		width: int32;
		height: int32;
		topToBaseline: int32;
		lineThickness: int32;
	}

	export function spriteCell(face: int32, sizePx: float32): SpriteCell {
		void2dGlyphSpriteCell(face, sizePx, cellSlots);
		return {
			width: cellSlots[0],
			height: cellSlots[1],
			topToBaseline: cellSlots[2],
			lineThickness: cellSlots[3],
		};
	}
}

when (c && (macos || ios)) {
	export function platformFace(base: int32): Result<int32, FaceError> {
		return faceResult(void2dGlyphFacePlatform(base));
	}
}

when (emcc || js) {
	export function browserFace(style: string, family: string): Result<int32, FaceError> {
		return faceResult(void2dGlyphFaceBrowser(style, family));
	}

	export function openBrowserEmojiFace(): Result<int32, FaceError> {
		return faceResult(void2dGlyphFaceBrowser("normal", "emoji", true));
	}
}
