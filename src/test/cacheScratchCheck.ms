import { exists, readFile, removeAll, writeFile } from "std/fs";
import { ExecFileResult, pid } from "std/process";
import { claimScratch, howItFailed, keepRefused, publish } from "../shader/cacheScratch";

const FRESH: string = `out/cacheScratchCheck/${pid}`;

test "two builds of one key write in directories of their own, and the first to publish is kept" {
	assert removeAll(FRESH).ok;
	const first = claimScratch(FRESH, "key");
	const second = claimScratch(FRESH, "key");
	assert first != "" && second != "" && first != second;
	for (const scratch of [first, second]) {
		assert writeFile(scratch + "/stage.bin", scratch == first ? "blob" : "later").ok;
		assert publish(scratch + "/stage.bin", FRESH + "/key.bin");
		assert removeAll(scratch).ok;
	}
	const cached = readFile(FRESH + "/key.bin");
	assert cached.ok && cached.value == "blob";
	assert removeAll(FRESH).ok;
}

test "a refused source is kept at the key's path, which its message names" {
	assert removeAll(FRESH).ok;
	const scratch = claimScratch(FRESH, "key");
	const source = scratch + "/stage.src";
	assert writeFile(source, "text").ok;
	const kept = FRESH + "/key.src";
	assert keepRefused(scratch, source, kept, source + ":1: bad") == kept + ":1: bad";
	assert exists(kept) && !exists(scratch);
	assert removeAll(FRESH).ok;
}

function ended(started: boolean, exitCode: int64, signal: int32, said: string): string {
	const run: ExecFileResult = {
		started: started,
		pipeOk: true,
		exitCode: exitCode,
		signal: signal,
		output: said,
		errorOutput: "",
		startErrno: 0,
	};
	return howItFailed(run);
}

test "a tool that fails without a word is reported by how it ended" {
	assert ended(true, 0, 0, "a warning") == "";
	assert ended(true, 3221225773, 0, "") == "it exited with 3221225773\n";
	assert ended(true, 1, 0, "x.hlsl(3,1): error") == "it exited with 1\nx.hlsl(3,1): error";
	assert ended(true, 0, 9, "") == "signal 9 ended it\n";
	assert ended(false, 0, 0, "") == "it did not start\n";
}
