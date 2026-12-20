import { embeddedFile } from "../loader/embedded";
import { Buffer } from "std/core/buffer";
import { createObjectURL, loadFile, releaseFile, resolveUrls, revokeObjectURL } from "../loader/file";
import { LoadEntry, LoadState } from "../loader/load";

// A local file is read on the pool, so its entry settles later, as a fetched one does.
async function settled(entry: LoadEntry): Promise<void> {
	try { await entry.loaded; } catch (e) {}
}

const FIXTURE = "tests/fixtures/png/alpha2x2.png";

test "loadFile reads a path once for all its holders and lets go of the bytes with the last" {
	const entry = loadFile(FIXTURE);
	await settled(entry);
	assert entry.loadState() == LoadState.Ready && entry.bytes()[1] == (0x50 as uint8);
	assert loadFile(FIXTURE) === entry && entry.holders == 2;
	releaseFile(entry);
	assert entry.bytes().length > 0;
	releaseFile(entry);
	assert entry.bytes().length == 0;
}

test "loadFile of a missing path is a failed entry that names why, and a later load tries again" {
	const entry = loadFile("tests/fixtures/missing.bin");
	await settled(entry);
	assert entry.loadState() == LoadState.Failed && entry.error.length > 0;
	releaseFile(entry);
	const again = loadFile("tests/fixtures/missing.bin");
	assert again !== entry;
	releaseFile(again);
}

embeddedFile(embeddedImage, "../../tests/fixtures/png/alpha2x2.png");

test "one call reads a path, a file: URL, a data: URL and a file the program embedded" {
	const path = loadFile(FIXTURE);
	const embedded = loadFile(embeddedImage);
	await settled(path);
	assert embeddedImage == "embedded://" + FIXTURE && embedded.loadState() == LoadState.Ready;
	assert embedded.bytes().length == path.bytes().length && embedded.bytes()[40] == path.bytes()[40];
	const local = loadFile("file://tests/fixtures/png/alpha2x%32.png");
	await settled(local);
	assert local.bytes().length == path.bytes().length;
	const spelled = loadFile("data:;base64,UE5H");
	assert spelled.bytes().length == 3 && spelled.bytes()[0] == (0x50 as uint8);
	const text = loadFile("data:text/plain,a%20b");
	assert text.bytes().length == 3 && text.bytes()[1] == (0x20 as uint8);
	for (const entry of [path, embedded, local, spelled, text]) { releaseFile(entry); }
}

test "a source that cannot answer is a failed entry that says what is missing" {
	const unknown = loadFile("embedded://nowhere.png");
	assert unknown.loadState() == LoadState.Failed && unknown.error.includes("embeddedFile");
	const remote = loadFile("https://example.com/a.png");
	assert remote.loadState() == LoadState.Failed && remote.error.includes("useHttpFiles");
	releaseFile(unknown);
	releaseFile(remote);
}

test "resolveUrls names the file behind a URL, and the entry keeps the URL the app wrote" {
	resolveUrls((url: string): string => url == "card" ? FIXTURE : url);
	const card = loadFile("card");
	await settled(card);
	assert card.loadState() == LoadState.Ready && card.url == "card";
	releaseFile(card);
	resolveUrls((url: string): string => url);
	const gone = loadFile("card");
	await settled(gone);
	assert gone.loadState() == LoadState.Failed;
	releaseFile(gone);
}

test "createObjectURL names a copy of bytes the app holds until revokeObjectURL" {
	const held = Buffer.fromString("PNG", "utf8");
	const url = createObjectURL(held);
	held[0] = 0x51;
	const entry = loadFile(url);
	await settled(entry);
	assert url.startsWith("blob:") && entry.loadState() == LoadState.Ready;
	assert entry.bytes().length == 3 && entry.bytes()[0] == (0x50 as uint8);
	assert createObjectURL(held) != url;
	revokeObjectURL(url);
	assert entry.bytes()[0] == (0x50 as uint8);
	releaseFile(entry);
	const gone = loadFile(url);
	await settled(gone);
	assert gone.loadState() == LoadState.Failed && gone.error.includes("revoked");
	releaseFile(gone);
}
