// Void Loader — the step after a build: copy every file the built program names with asset()
// into <out>/assets, and the program beside them (Dioxus, cli/src/build/assets.rs @88120a7c3).
//
//     shipAssets <depfile> <program> <out> [--msc=<path>] [--depfile=<path>] [--watch]
//
// The names are read from the program, so what dead code named is gone; their sources are the
// files the build read (its depfile). A web program (a .js, with or without a .wasm) has each name's key
// replaced by the hash of the file's content, so a CDN may keep it for ever. A native program is
// copied as it was, because writing into it would break its code signature.
//
// A MetaScript source a page names with asset() is a program for a Worker, as webpack and Vite read
// `new Worker(new URL("./x.ts", import.meta.url))`: --msc builds it for the browser into one .js file,
// which takes its place in the name. A text "<its file> -d:<name>" in the page's program is a define it
// is built with, so what a module turns on in the page it turns on there, and what no live code names is
// not in it. --depfile says what was read, for a build system.
//
// With --watch it stays and copies each source edited later over its shipped file, under the name the
// built program already asks for (Dioxus hotreload_bundled_assets, cli/src/build/builder.rs:769-815);
// a program built with -d:voidLiveAssets then shows it (live.ms).

import { argv, cwd, execFile, exit } from "std/process";
import {
	changeStamp, chmod, copyFile, isDir, isFile, mkdir, readFile, readFileBytes, writeFile, writeFileBytes,
} from "std/fs";
import { basename, dirname, join, resolve } from "std/fs/path";
import { sha256Sync } from "std/crypto";
import { Buffer, toHex } from "std/core/buffer";
import { ASSET_FOLDER, KEY_DIGITS, assetName, digitsAt } from "./assetName";

// rwxr-xr-x
const EXECUTABLE_MODE: int32 = 493;

function stop(why: string): never {
	console.error("shipAssets: " + why);
	exit(1);
}

function optionOf(name: string): string {
	const given = argv.find((arg: string): boolean => arg.startsWith(`--${name}=`));
	return given === null ? "" : given.substring(name.length + 3);
}

const msc = optionOf("msc") == "" ? "msc" : optionOf("msc");
const reads: string[] = [];

function makeDirs(dir: string): void {
	if (isDir(dir)) { return; }
	makeDirs(dirname(dir));
	if (!mkdir(dir).ok) { stop(`cannot make ${dir}`); }
}

function nameEnds(code: int32): boolean {
	return code < 32 || code == 34 || code == 39 || code == 96 || code == 92;
}

// Where `sought` stands in `bytes` with something after it.
function placesOf(bytes: Buffer, sought: Buffer): int32[] {
	const places: int32[] = [];
	for (let at = 0; at + (sought.length as int32) < (bytes.length as int32); at++) {
		let same = 0;
		while (same < sought.length && bytes[at + same] == sought[same]) { same++; }
		if (same == sought.length) { places.push(at); }
	}
	return places;
}

// Each name shaped as assetName makes it, with where it starts in `bytes`.
function namesIn(bytes: Buffer): Map<string, int32[]> {
	const found: Map<string, int32[]> = new Map<string, int32[]>();
	let end: int32 = 0;
	for (const at of placesOf(bytes, Buffer.fromString(ASSET_FOLDER, "utf8"))) {
		if (at < end) { continue; }
		let until = at;
		while (until < (bytes.length as int32) && !nameEnds(bytes[until] as int32)) { until++; }
		const name = bytes.subarray(at, until).toString();
		if (digitsAt(name) < 0) { continue; }
		if (!found.has(name)) { found.set(name, []); }
		found.get(name)!.push(at);
		end = until;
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

// Runs ahead of a Worker's program and tells the page of a start that fails: its error event covers a
// script that cannot be read or throws, not a promise nobody waits for, as WebAssembly.instantiate's.
const WORKER_START = "addEventListener('unhandledrejection', (event) => postMessage({ stopped: String(event.reason) }));\n";

function isNamePart(code: int32): boolean {
	return code >= 48 && code <= 57 || code >= 65 && code <= 90 || code >= 97 && code <= 122 || code == 95;
}

// The defines the page's program asks for the program in `file`.
function definesFor(file: string, bytes: Buffer): string[] {
	const asked = Buffer.fromString(`${file} -d:`, "utf8");
	const defines: string[] = [];
	for (const at of placesOf(bytes, asked)) {
		let end = at + (asked.length as int32);
		while (end < (bytes.length as int32) && isNamePart(bytes[end] as int32)) { end++; }
		const define = bytes.subarray(at + asked.length, end).toString();
		if (!defines.includes(define)) { defines.push(define); }
	}
	return defines;
}

// Builds the program in `source` for a Worker in `folder`; answers its one file.
function builtForWorker(source: string, defines: string[], folder: string): string {
	const file = basename(source);
	const into = resolve(folder, cwd());
	const output = join(into, file.substring(0, file.length - 3) + ".js");
	const start = join(into, "start.js");
	makeDirs(into);
	if (!writeFile(start, WORKER_START).ok) { stop(`cannot write ${start}`); }
	const args = [
		"build", source, "--os=emcc", "--release", `--output=${output}`, `--depfile=${output}.d`,
		`--passL=-sSINGLE_FILE=1 --pre-js "${start}"`, "-d:voidWorker",
	];
	for (const define of defines) { args.push(`-d:${define}`); }
	if (execFile(msc, args) != 0 || !isFile(output)) { stop(`cannot build ${source} for a Worker`); }
	return output;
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
	const web = program.endsWith(".js");
	const named = web && isFile(wasm) ? wasm : program;
	const read = readFileBytes(named);
	if (!read.ok) { stop(`cannot read ${named}`); }
	const bytes: Buffer = read.value;
	const sources = sourcesOf(depfile);
	makeDirs(join(out, ASSET_FOLDER));
	for (const [name, places] of namesIn(bytes)) {
		const candidates = sources.get(name) ?? [];
		if (candidates.length == 0) { stop(`${named} names ${name}, and no file the build read goes by that name`); }
		if (candidates.length > 1) { stop(`${candidates.join(" and ")} would ship under one name, ${name}`); }
		const file = candidates[0];
		const worker = web && file.endsWith(".ms");
		const source = worker ? builtForWorker(file, definesFor(basename(file), bytes), out + ".worker") : file;
		reads.push(file);
		if (worker) {
			for (const read of depfilePaths(try readFile(source + ".d") catch "")) { if (isFile(read)) { reads.push(read); } }
		}
		let shipped = name;
		if (web) {
			const at = digitsAt(name);
			// Both endings are three characters, so the name keeps its length.
			const ending = worker ? ".js" : name.substring(at + KEY_DIGITS);
			shipped = name.substring(0, at) + contentDigits(source) + ending;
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
	for (const beside of [program, stem + ".data"]) {
		if (beside != named && isFile(beside) && !copyFile(beside, join(out, basename(beside))).ok) { stop(`cannot copy ${beside}`); }
	}
	return copied;
}

const args = argv.filter((arg: string): boolean => !arg.startsWith("--"));
if (args.length < 4) { stop("usage: shipAssets <depfile> <program> <out> [--msc=<path>] [--depfile=<path>] [--watch]"); }
const files = ship(args[args.length - 3], args[args.length - 2], args[args.length - 1]);
const readList = optionOf("depfile");
if (readList != "" && !writeFile(readList, `shipped: ${reads.map((read: string): string => read.replaceAll(" ", "\\ ")).join(" ")}\n`).ok) {
	stop(`cannot write ${readList}`);
}
if (argv.includes("--watch")) { copyEdited(files); }
