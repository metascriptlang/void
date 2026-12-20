import { loadFile, releaseFile } from "../loader/file";
import { LoadState } from "../loader/load";

const FIXTURE = "tests/fixtures/png/alpha2x2.png";

test "loadFile reads a path once for all its holders and lets go of the bytes with the last" {
	const entry = loadFile(FIXTURE);
	assert entry.loadState() == LoadState.Ready && entry.bytes()[1] == (0x50 as uint8);
	assert loadFile(FIXTURE) === entry && entry.holders == 2;
	releaseFile(entry);
	assert entry.bytes().length > 0;
	releaseFile(entry);
	assert entry.bytes().length == 0;
}

test "loadFile of a missing path is a failed entry that names why, and a later load tries again" {
	const entry = loadFile("tests/fixtures/missing.bin");
	assert entry.loadState() == LoadState.Failed && entry.error.length > 0;
	releaseFile(entry);
	const again = loadFile("tests/fixtures/missing.bin");
	assert again !== entry;
	releaseFile(again);
}
