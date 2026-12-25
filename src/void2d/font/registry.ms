import { FontId } from "../textStyle";
import {
	DEFAULT_PATH,
	defaultBytesHeld,
	defaultStillLoading,
	reportDefaultMissing,
} from "./defaultFile";
import { faceAtPath } from "./faces";
import { holdBytes, pathRead } from "./files";
import { addRegisteredFace } from "./registered";
import { forgetResolutions } from "./resolutions";
import { Font, FontError, FontFeature, FontStyle, SizeAdjust } from "./types";
import { stop } from "../stop";

export const DEFAULT_FONT_FAMILY: string = "Inter";
const REGULAR_WEIGHT: int32 = 400;
export const NOT_LOADED: int32 = -1;
export const LOAD_FAILED: int32 = -2;

export struct FontEntry {
	face: int32;
	path: string;
	kern: boolean;
	sizeAdjust: SizeAdjust;
	described: boolean;
	description: Font;
}

let fonts: Vec<FontEntry> = [];
let defaultLoads: int32 = 0;

function sameStrings(a: Readonly<Span<string>>, b: Readonly<Span<string>>): boolean {
	if (a.length != b.length) { return false; }
	for (let i = 0; i < (a.length as int32); i++) {
		if (!a[i].equals(b[i])) { return false; }
	}
	return true;
}

function sameAs(this a: Font, b: Font): boolean {
	if (!a.family.equals(b.family) || a.weight != b.weight || a.style != b.style) { return false; }
	if (a.sizeAdjust != b.sizeAdjust) { return false; }
	if (a.features.length != b.features.length) { return false; }
	if (!sameStrings(a.fallbacks, b.fallbacks)) { return false; }
	for (let i = 0; i < (a.features.length as int32); i++) {
		const left: FontFeature = a.features[i];
		const right: FontFeature = b.features[i];
		if (!left.tag.equals(right.tag) || left.value != right.value) { return false; }
	}
	return true;
}

function plainFont(face: int32, path: string): FontEntry {
	return {
		face,
		path,
		kern: true,
		sizeAdjust: SizeAdjust.None,
		described: false,
		description: {
			family: "",
			weight: 0,
			style: FontStyle.Normal,
			features: [],
			fallbacks: [],
			sizeAdjust: SizeAdjust.None,
		},
	};
}

export function addFontEntry(entry: FontEntry): FontId {
	fonts.push(entry);
	return ((fonts.length as int32) - 1) as FontId;
}

export function ensureDefaultFont(): void {
	if ((fonts.length as int32) > 0) { return; }
	addRegisteredFace({
		path: DEFAULT_PATH,
		family: DEFAULT_FONT_FAMILY,
		weight: REGULAR_WEIGHT,
		style: FontStyle.Normal,
	});
	addFontEntry(plainFont(NOT_LOADED, DEFAULT_PATH));
}

function defaultFace(): int32 {
	const held = defaultBytesHeld();
	if (!held && defaultStillLoading()) { return NOT_LOADED; }
	defaultLoads = defaultLoads + 1;
	if (!held) {
		reportDefaultMissing();
		return LOAD_FAILED;
	}
	const loaded = faceAtPath(DEFAULT_PATH);
	if (!loaded.ok) {
		console.log(
			`void2d: the default font did not load (${loaded.error.toString()}); ` +
			`text in it draws nothing`,
		);
		return LOAD_FAILED;
	}
	return loaded.value;
}

export function registerFace(path: string, family: string, weight: int32, style: FontStyle): void {
	ensureDefaultFont();
	addRegisteredFace({ path, family, weight, style });
}

// registerFace for a face given as bytes (an asset read from an APK); `name` stands for its path.
export function registerFaceBytes(
	name: string, bytes: uint8[], family: string, weight: int32, style: FontStyle,
): Result<void, FontError> {
	try holdBytes(name, bytes);
	registerFace(name, family, weight, style);
	return Result.ok(null);
}

// The default font's bytes, for an app whose assets have no file path; before any text reads it.
export function defaultFontBytes(bytes: uint8[]): Result<void, FontError> {
	return holdBytes(DEFAULT_PATH, bytes);
}

// addFont for a face given as bytes; `name` stands for its path.
export function addFontBytes(name: string, bytes: uint8[]): Result<FontId, FontError> {
	try holdBytes(name, bytes);
	return addFont(name);
}

export function addFont(path: string): Result<FontId, FontError> {
	ensureDefaultFont();
	const face = faceAtPath(path);
	if (!face.ok) {
		return Result.err(FontError.NotLoaded);
	}
	return Result.ok(addFontEntry(plainFont(face.value, path)));
}

// A font whose file is still on its way: the default font under an id of its own until fontArrived.
export function awaitedFont(): FontId {
	ensureDefaultFont();
	return addFontEntry(plainFont(NOT_LOADED, DEFAULT_PATH));
}

// Gives an awaited font its own face, under `name`, which registerFace then takes as its path.
export function fontArrived(
	font: FontId, name: string, bytes: Readonly<Span<uint8>>,
): Result<void, FontError> {
	const index: int32 = fontIndex(font);
	if (!pathRead(name)) { try holdBytes(name, bytes); }
	const face = faceAtPath(name);
	if (!face.ok) { return Result.err(FontError.NotLoaded); }
	fonts[index] = plainFont(face.value, name);
	forgetResolutions();
	return Result.ok(null);
}

export function describedFont(font: Font): FontId | null {
	for (let i = 0; i < (fonts.length as int32); i++) {
		if (fonts[i].described && fonts[i].description.sameAs(font)) { return i as FontId; }
	}
	return null;
}

function fontIndex(font: FontId): int32 {
	ensureDefaultFont();
	const index: int32 = font as int32;
	if (index < 0 || index >= (fonts.length as int32)) {
		stop(`font id ${index} was not made by addFont or resolveFont`);
	}
	return index;
}

export function fontPath(font: FontId): string {
	return fonts[fontIndex(font)].path;
}

export function fontSizeAdjust(font: FontId): SizeAdjust {
	return fonts[fontIndex(font)].sizeAdjust;
}

export function askedWeight(font: FontId): int32 {
	const index: int32 = fontIndex(font);
	return fonts[index].described ? fonts[index].description.weight : REGULAR_WEIGHT;
}

export function askedStyle(font: FontId): FontStyle {
	const index: int32 = fontIndex(font);
	return fonts[index].described ? fonts[index].description.style : FontStyle.Normal;
}

export function isFontFace(face: int32): boolean {
	for (let i = 0; i < (fonts.length as int32); i++) {
		if (fonts[i].face == face) { return true; }
	}
	return false;
}

export function fontFace(font: FontId): int32 {
	const index: int32 = fontIndex(font);
	if (fonts[index].face == NOT_LOADED) { fonts[index].face = defaultFace(); }
	return fonts[index].face;
}

export function fontFeatures(font: FontId): FontFeature[] {
	return fonts[fontIndex(font)].description.features;
}

export function fontKerns(font: FontId): boolean {
	return fonts[fontIndex(font)].kern;
}

export function defaultFaceLoads(): int32 {
	return defaultLoads;
}
