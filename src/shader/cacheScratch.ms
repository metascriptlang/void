import { ensureDir, exists, mkdirExclusive, removeAll, rename } from "std/fs";
import { IoErrorKind } from "std/io/errors";

// Zig 16d31ceed5 Compilation.zig:3297 renameTmpIntoCache: a build writes in a directory of its own
// and renames the finished file into the cache, so builds sharing the cache never share a file
// that is half written. Empty when the directory cannot be made.
export function claimScratch(fresh: string, key: string): string {
	if (!ensureDir(fresh).ok) { return ""; }
	let turn = 0;
	while (true) {
		const path = fresh + "/" + key + ".tmp" + turn;
		const made = mkdirExclusive(path);
		if (made.ok) { return path; }
		if (made.error.kind != IoErrorKind.AlreadyExists) { return ""; }
		turn++;
	}
}

// A Windows rename is refused while another build reads the target, whose bytes are this key's too.
export function publish(finished: string, cached: string): boolean {
	return rename(finished, cached).ok || exists(cached);
}

// Moves a refused source out of the scratch directory, to the one path every build of `key` names.
export function keepRefused(scratch: string, source: string, kept: string, message: string): string {
	const moved = publish(source, kept);
	const _scratch = removeAll(scratch);
	return moved ? message.replaceAll(source, kept) : message;
}
