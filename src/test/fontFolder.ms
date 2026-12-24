import { readDir } from "std/fs";

// The font files of `dir`, which ends in "/", by name.
export function fontFilesIn(dir: string): string[] {
	let files: string[] = [];
	let names: string[] = readDir(dir);
	names.sort();
	for (const name of names) {
		if (name.endsWith(".ttf") || name.endsWith(".otf") || name.endsWith(".ttc")) {
			files.push(dir + name);
		}
	}
	return files;
}
