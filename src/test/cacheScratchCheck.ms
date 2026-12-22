import { exists, readFile, removeAll, writeFile } from "std/fs";
import { claimScratch, keepRefused, publish } from "../shader/cacheScratch";

const FRESH: string = "out/cacheScratchCheck";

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
