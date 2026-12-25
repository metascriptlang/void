import { Buffer } from "std/core/buffer";
import { FileEntry, createObjectURL, loadFile, releaseFile, resolveUrls, revokeObjectURL } from "../loader/file";
import { assetName, digitsAt } from "../loader/assetName";
import { LoadState, settleLoads, whenSettled } from "../loader/load";
import { Stalled, pass, settled } from "./loadHelpers";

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

test "one call reads a path, a file: URL and a data: URL" {
	const path = loadFile(FIXTURE);
	await settled(path);
	const local = loadFile("file://tests/fixtures/png/alpha2x%32.png");
	await settled(local);
	assert local.bytes().length == path.bytes().length;
	const spelled = loadFile("data:;base64,UE5H");
	assert spelled.bytes().length == 3 && spelled.bytes()[0] == (0x50 as uint8);
	const text = loadFile("data:text/plain,a%20b");
	assert text.bytes().length == 3 && text.bytes()[1] == (0x20 as uint8);
	for (const entry of [path, local, spelled, text]) { releaseFile(entry); }
}

function hexOf(bytes: Buffer): string {
	let text = "";
	for (let i = 0; i < bytes.length; i++) { text += (bytes[i] as int32).toString(16).padStart(2, "0"); }
	return text;
}

function bytesOf(url: string): string {
	const entry = loadFile(url);
	const said = entry.state == LoadState.Ready ? hexOf(entry.bytes()) : entry.error;
	releaseFile(entry);
	return said;
}

// What Chrome's fetch gives for each, or its refusal.
test "a data: URL gives the bytes a browser gives" {
	assert bytesOf("data:;base64,UE5%48") == "504e47";
	assert bytesOf("data:;BASE64,UE5H") == "504e47";
	assert bytesOf("data:text/plain; base64,U E\n5%20H") == "504e47";
	assert bytesOf("data:;base64,UE4=") == "504e" && bytesOf("data:;base64,UE4") == "504e";
	assert bytesOf("data:;base64,") == "";
	assert bytesOf("data:,%FF%00a") == "ff0061";
	assert bytesOf("data:,a#b") == "61";
	assert bytesOf("data:;base64,UE5H?") == "a data: URL with broken base64";
	assert bytesOf("data:;base64,UE5HA") == "a data: URL with broken base64";
	assert bytesOf("data:;base64,UE4=UE4=") == "a data: URL with broken base64";
}

test "a source that cannot answer is a failed entry that says what is missing" {
	const remote = loadFile("https://example.com/a.png");
	assert remote.loadState() == LoadState.Failed && remote.error.includes("useHttpFiles");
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

// The wait that arms the loader's timer comes after the files in line: the walk is then at a file when the
// timer is due.
test "a frame that settles files hears each once while something else is awaited" {
	const paths = ["assets/font.ttf", "assets/test.png", "build.ms", "setup.sh", "CLAUDE.md"];
	for (let round = 0; round < 20; round++) {
		const heard: int32[] = [0, 0, 0, 0, 0];
		const entries = paths.map((path: string, index: number): FileEntry => {
			const entry = loadFile(path);
			const at = index as int32;
			entry.whenSettled((): void => { heard[at]++; });
			return entry;
		});
		const stalled = new Stalled();
		const _waiting = settled(stalled);
		for (let frame = 0; frame < 100 && heard.includes(0); frame++) {
			pass(17.0);
			settleLoads();
		}
		for (const times of heard) { assert times == 1; }
		for (const entry of entries) { releaseFile(entry); }
		stalled.letGo();
	}
}

test "a shipped name holds nothing a URL reads as its own, and stays apart from its twin" {
	const marked = assetName("/game/art/card #2?50%.png");
	assert marked.startsWith("assets/card _2_50_.") && marked.endsWith(".png") && digitsAt(marked) > 0;
	assert marked != assetName("/game/art/card _2_50_.png");
}

test "reading a pending entry runs no timer of the app" {
	let ran = 0;
	setTimeout((): void => { ran++; }, 0);
	const entry = loadFile(FIXTURE);
	pass(5.0);
	const _state = entry.loadState();
	const _progress = entry.progress();
	assert ran == 0;
	await settled(entry);
	assert entry.loadState() == LoadState.Ready;
	releaseFile(entry);
}

when (!emcc && !js) {
	import { finishLoad, loadFileNow } from "../loader/file";
	import { openShippedFile, readShippedFilesWith } from "../loader/file/native";
	import { sleepAsync } from "std/core/promise";

	test "a file the app reads from its package is read beside the frame, on the spot when it cannot wait" {
		assert openShippedFile("card.png") === null;
		readShippedFilesWith((name: string): Result<Buffer, string> =>
			name == "card.png" ? Result.ok(Buffer.fromString("PK", "utf8")) : Result.err("no such file"));
		const card = openShippedFile("card.png")!;
		const missing = openShippedFile("gone.png")!;
		assert card.state == LoadState.Pending && missing.state == LoadState.Pending;
		for (let i = 0; i < 2000 && (card.state == LoadState.Pending || missing.state == LoadState.Pending); i++) { await sleepAsync(1); }
		assert card.state == LoadState.Ready && card.read[1] == (0x4B as uint8);
		assert missing.state == LoadState.Failed && missing.error == "no such file";
		const urgent = openShippedFile("card.png")!;
		urgent.finish();
		assert urgent.state == LoadState.Ready;
		assert openShippedFile("card.png", true)!.state == LoadState.Ready;
	}

	test "loadFileNow settles a file before it returns, one already on its way too" {
		const fresh = loadFileNow(FIXTURE);
		assert fresh.loadState() == LoadState.Ready && fresh.bytes()[1] == (0x50 as uint8);
		releaseFile(fresh);
		const pending = loadFile(FIXTURE);
		assert pending.loadState() == LoadState.Pending;
		const same = loadFileNow(FIXTURE);
		assert same === pending && same.loadState() == LoadState.Ready;
		releaseFile(same);
		releaseFile(pending);
		const missing = loadFileNow("tests/fixtures/missing.bin");
		assert missing.loadState() == LoadState.Failed && missing.error.length > 0;
		releaseFile(missing);
	}

	test "finishLoad settles a file before it returns and runs no timer of the app" {
		let ran = 0;
		setTimeout((): void => { ran++; }, 0);
		const entry = loadFile(FIXTURE);
		const missing = loadFile("tests/fixtures/missing.bin");
		pass(5.0);
		assert finishLoad(entry) == LoadState.Ready && entry.bytes()[1] == (0x50 as uint8);
		assert finishLoad(missing) == LoadState.Failed && missing.error.length > 0;
		assert ran == 0;
		await settled(entry);
		assert entry.bytes()[1] == (0x50 as uint8);
		releaseFile(entry);
		releaseFile(missing);
	}
}
