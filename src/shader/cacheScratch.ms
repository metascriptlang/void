import { ensureDir, exists, mkdirExclusive, readFileBytes, removeAll, rename } from "std/fs";
import { IoError, IoErrorKind } from "std/io/errors";
import { ExecFileResult } from "std/process";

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

// The first build to finish wins, as in Zig: the bytes of one key are the same, and on Windows a
// file that is replaced refuses the build reading it, as one that is read refuses its replacement.
export function publish(finished: string, cached: string): boolean {
	return exists(cached) || rename(finished, cached).ok || exists(cached);
}

// The blob of one compiled stage: with no path and no error, this host lacks the tool `missing`
// names.
export class StageBlob {
	key: string = "";
	path: string = "";
	compiled: boolean = false;
	error: string = "";
	missing: string = "";
}

export function heldBlob(key: string, extension: string, directories: string[]): StageBlob {
	const blob = new StageBlob();
	blob.key = key;
	for (const directory of directories) {
		const path = directory + "/" + key + extension;
		if (blob.path == "" && exists(path)) { blob.path = path; }
	}
	return blob;
}

export function publishBlob(blob: StageBlob, scratch: string, finished: string, cached: string):
	void {
	const published = publish(finished, cached);
	const _scratch = removeAll(scratch);
	if (published) {
		blob.path = cached;
		blob.compiled = true;
	} else {
		blob.error = "cannot move " + finished + " to " + cached;
	}
}

const READ_TURNS: int32 = 1000;

// Two builds that both found no file in `publish` still replace each other's, and Windows refuses a
// reader while they do. The bytes stay the same, so it reads again.
export function readPublished(cached: string): Result<Buffer, IoError> {
	let read = readFileBytes(cached);
	for (let turn = 1; turn < READ_TURNS && !read.ok &&
		read.error.kind == IoErrorKind.PermissionDenied; turn++) {
		read = readFileBytes(cached);
	}
	return read;
}

export function howItFailed(run: ExecFileResult): string {
	const said = "\n" + run.output + run.errorOutput;
	if (!run.started) { return "it did not start" + said; }
	if (run.signal != 0) { return "signal " + run.signal.toString() + " ended it" + said; }
	return run.exitCode == 0 ? "" : "it exited with " + run.exitCode.toString() + said;
}

// Moves a refused source out of the scratch directory, to the one path every build of `key` names.
export function keepRefused(scratch: string, source: string, kept: string, message: string):
	string {
	const moved = publish(source, kept);
	const _scratch = removeAll(scratch);
	return moved ? message.replaceAll(source, kept) : message;
}
