// Void Loader — the name a shipped file goes by, the same in the macro that writes it into the
// program (asset.ms) and in the step that finds it there (shipAssets.ms). It is made of the file's
// package and path, so it is the same on every machine: the folder of the nearest build.ms and the
// path below it, hashed into KEY_DIGITS hex digits. The web step writes the content hash over
// those digits, so the length never changes (Dioxus, cli/src/build/assets.rs @88120a7c3).

import { isFile } from "std/fs";
import { basename, dirname, join, relative } from "std/fs/path";

export const ASSET_FOLDER = "assets/";
export const KEY_DIGITS: int32 = 16;

const HEX = "0123456789abcdef";
const FNV_PRIME: uint32 = 16777619;

function packageRoot(file: string): string {
	let dir = dirname(file);
	while (!isFile(join(dir, "build.ms"))) {
		const up = dirname(dir);
		if (up == dir) { return dirname(file); }
		dir = up;
	}
	return dir;
}

// FNV-1a over the key from two offsets, as sixteen hex digits.
function keyDigits(key: string): string {
	let digits = "";
	for (const offset of [2166136261, 84696351]) {
		let hash: uint32 = offset as uint32;
		for (let i = 0; i < key.length; i++) {
			hash = (hash ^ (key.charCodeAt(i) as uint32)) * FNV_PRIME;
		}
		for (let digit = 7; digit >= 0; digit--) {
			digits += HEX.charAt(((hash >> ((digit * 4) as uint32)) & (15 as uint32)) as int32);
		}
	}
	return digits;
}

// `file` is absolute. "art/card.png" of package "game" becomes "assets/card.<digits>.png".
export function assetName(file: string): string {
	const root = packageRoot(file);
	const digits = keyDigits(basename(root) + "/" + relative(root, file));
	const name = plainName(basename(file));
	const dot = name.lastIndexOf(".");
	if (dot <= 0) { return ASSET_FOLDER + name + "." + digits; }
	return ASSET_FOLDER + name.substring(0, dot) + "." + digits + name.substring(dot);
}

// A URL reads "#", "?" and "%" as its own; the digits keep two such names apart.
function plainName(name: string): string {
	let plain = "";
	for (let i = 0; i < name.length; i++) {
		const char = name.charAt(i);
		plain += char == "#" || char == "?" || char == "%" ? "_" : char;
	}
	return plain;
}

// Where the digits of `name` start, or -1 when it is not shaped as assetName makes it.
export function digitsAt(name: string): int32 {
	if (!name.startsWith(ASSET_FOLDER)) { return -1; }
	const tail = name.substring(ASSET_FOLDER.length);
	const last = tail.lastIndexOf(".");
	const beforeLast = last > 0 ? tail.substring(0, last).lastIndexOf(".") : -1;
	const withExtension = beforeLast + 1;
	if (beforeLast >= 0 && last - withExtension == KEY_DIGITS && allHex(tail.substring(withExtension, last))) {
		return ASSET_FOLDER.length + withExtension;
	}
	if (last >= 0 && tail.length - last - 1 == KEY_DIGITS && allHex(tail.substring(last + 1))) {
		return ASSET_FOLDER.length + last + 1;
	}
	return -1;
}

function allHex(text: string): boolean {
	for (let i = 0; i < text.length; i++) {
		if (!HEX.includes(text.charAt(i))) { return false; }
	}
	return true;
}
