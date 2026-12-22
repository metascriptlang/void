// Void Loader — the step after a build: copy every file the built program names with asset()
// into <out>/assets, and the program beside them (Dioxus, cli/src/build/assets.rs @88120a7c3).
//
//     shipAssets <depfile> <program> <out> [--watch]
//
// The names are read from the program, so what dead code named is gone; their sources are the
// files the build read (its depfile). A web program (a .js beside its .wasm) has each name's key
// replaced by the hash of the file's content, so a CDN may keep it for ever. A native program is
// copied as it was, because writing into it would break its code signature.
//
// With --watch it stays and copies each source edited later over its shipped file, under the name the
// built program already asks for (Dioxus hotreload_bundled_assets, cli/src/build/builder.rs:769-815);
// a program built with -d:voidLiveAssets then shows it (live.ms).

import { argv, exit } from "std/process";
import { changeStamp, chmod, copyFile, isDir, isFile, mkdir, readFile, readFileBytes, writeFileBytes } from "std/fs";
import { basename, dirname, join } from "std/fs/path";
import { sha256Sync } from "std/crypto";
import { Buffer, toHex } from "std/core/buffer";
import { ASSET_FOLDER, KEY_DIGITS, assetName, digitsAt } from "./assetName";

// rwxr-xr-x
const EXECUTABLE_MODE: int32 = 493;

function stop(why: string): never {
	console.error("shipAssets: " + why);
	exit(1);
}

function makeDirs(dir: string): void {
	if (isDir(dir)) { return; }
	makeDirs(dirname(dir));
	if (!mkdir(dir).ok) { stop(`cannot make ${dir}`); }
}

function nameEnds(code: int32): boolean {
	return code < 32 || code == 34 || code == 39 || code == 96 || code == 92;
}

// Each name shaped as assetName makes it, with where it starts in `bytes`.
function namesIn(bytes: Buffer): Map<string, int32[]> {
	const found: Map<string, int32[]> = new Map<string, int32[]>();
	const folder = Buffer.fromString(ASSET_FOLDER, "utf8");
	const last = (bytes.length as int32) - (folder.length as int32);
	for (let at = 0; at <= last; at++) {
		let same = 0;
		while (same < folder.length && bytes[at + same] == folder[same]) { same++; }
		if (same < folder.length) { continue; }
		let end = at;
		while (end < (bytes.length as int32) && !nameEnds(bytes[end] as int32)) { end++; }
		const name = bytes.subarray(at, end).toString();
		if (digitsAt(name) < 0) { continue; }
		if (!found.has(name)) { found.set(name, []); }
		found.get(name)!.push(at);
		at = end;
	}
	return found;
}

// The paths of a make-style depfile: separated by blanks and escaped line ends, a blank inside a
// path escaped by a backslash.
function depfilePaths(text: string): string[] {
	const paths: string[] = [];
	let current = "";
	for (let i = 0; i < text.length; i++) {
		const c = text.charAt(i);
		if (c == "\\" && i + 1 < text.length && text.charAt(i + 1) != "\n") {
			current += text.charAt(i + 1);
			i++;
			continue;
		}
		if (c == " " || c == "\t" || c == "\n" || c == "\r" || c == "\\") {
			if (current != "" && !current.endsWith(":")) { paths.push(current); }
			current = "";
			continue;
		}
		current += c;
	}
	if (current != "" && !current.endsWith(":")) { paths.push(current); }
	return paths;
}

// The files a make-style depfile lists, by the name assetName gives each.
function sourcesOf(depfile: string): Map<string, string[]> {
	const text = readFile(depfile);
	if (!text.ok) { stop(`cannot read ${depfile}`); }
	const sources: Map<string, string[]> = new Map<string, string[]>();
	for (const file of depfilePaths(text.value)) {
		const name = assetName(file);
		if (!sources.has(name)) { sources.set(name, []); }
		if (!sources.get(name)!.includes(file)) { sources.get(name)!.push(file); }
	}
	return sources;
}

function contentDigits(file: string): string {
	const bytes = readFileBytes(file);
	if (!bytes.ok) { stop(`cannot read ${file}`); }
	const digest = sha256Sync(bytes.value);
	if (!digest.ok) { stop(`cannot hash ${file}`); }
	return digest.value.toHex().substring(0, KEY_DIGITS);
}

interface ShippedFile {
	source: string;
	shipped: string;
	stamp: string;
}

const WATCH_EVERY_MS: int32 = 250;

function copyEdited(files: ShippedFile[]): void {
	for (const file of files) {
		const stamp = changeStamp(file.source);
		if (stamp == "" || stamp == file.stamp) { continue; }
		file.stamp = stamp;
		console.log(copyFile(file.source, file.shipped).ok ? `${file.source} -> ${file.shipped}` : `cannot copy ${file.source}`);
	}
	setTimeout((): void => { copyEdited(files); }, WATCH_EVERY_MS);
}

function ship(depfile: string, program: string, out: string): ShippedFile[] {
	const copied: ShippedFile[] = [];
	const stem = program.substring(0, program.lastIndexOf("."));
	const wasm = stem + ".wasm";
	const web = program.endsWith(".js") && isFile(wasm);
	const named = web ? wasm : program;
	const read = readFileBytes(named);
	if (!read.ok) { stop(`cannot read ${named}`); }
	const bytes: Buffer = read.value;
	const sources = sourcesOf(depfile);
	makeDirs(join(out, ASSET_FOLDER));
	for (const [name, places] of namesIn(bytes)) {
		const candidates = sources.get(name) ?? [];
		if (candidates.length == 0) { stop(`${named} names ${name}, and no file the build read goes by that name`); }
		if (candidates.length > 1) { stop(`${candidates.join(" and ")} would ship under one name, ${name}`); }
		const source = candidates[0];
		let shipped = name;
		if (web) {
			const at = digitsAt(name);
			shipped = name.substring(0, at) + contentDigits(source) + name.substring(at + KEY_DIGITS);
			const written = Buffer.fromString(shipped, "utf8");
			for (const place of places) {
				for (let i = 0; i < written.length; i++) { bytes[place + i] = written[i]; }
			}
		}
		copied.push({ source: source, shipped: join(out, shipped), stamp: changeStamp(source) });
		if (!copyFile(source, join(out, shipped)).ok) { stop(`cannot copy ${source}`); }
	}
	if (!web) {
		const copy = join(out, basename(program));
		if (!copyFile(program, copy).ok || !chmod(copy, EXECUTABLE_MODE).ok) { stop(`cannot copy ${program}`); }
		return copied;
	}
	if (!writeFileBytes(join(out, basename(named)), bytes).ok) { stop(`cannot write ${basename(named)}`); }
	{
		for (const beside of [program, stem + ".data"]) {
			if (isFile(beside) && !copyFile(beside, join(out, basename(beside))).ok) { stop(`cannot copy ${beside}`); }
		}
	}
	return copied;
}

const watches = argv.includes("--watch");
const args = argv.filter((arg: string): boolean => arg != "--watch");
if (args.length < 4) { stop("usage: shipAssets <depfile> <program> <out> [--watch]"); }
const files = ship(args[args.length - 3], args[args.length - 2], args[args.length - 1]);
if (watches) { copyEdited(files); }
