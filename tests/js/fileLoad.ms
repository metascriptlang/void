import { useHttpFiles } from "../../src/loader/http";
import { fileCache, loadFile, prefetchFile, releaseFile, FileEntry } from "../../src/loader/file";
import { LoadGroup, LoadState, settleLoads, whenSettled } from "../../src/loader/load";

when (js) {
	extern const served: string from "process.env.VOID_FILES_URL";
	extern const kept: string from "process.env.VOID_FILES_KEPT";
} else {
	import { env } from "std/process";
	const served = env.get("VOID_FILES_URL");
	const kept = env.get("VOID_FILES_KEPT");
}

useHttpFiles(kept);

const image = loadFile(`${served}a.png`);
const same = loadFile(`${served}a.png`) === image;
const missing = loadFile(`${served}missing`);
const prefetched: FileEntry[] = [];
for (let i = 0; i < 9; i++) { prefetched.push(prefetchFile(`${served}a.png?${i}`)); }
releaseFile(prefetchFile(`${served}a.png?dropped`));
const spelled = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAGUlEQVR4nGP4z8DwHwgbGE6kGDlwicgxAAA77wVY8GzMKgAAAABJRU5ErkJggg==";
const group = new LoadGroup("second");
const cut = loadFile(`${served}cut`);
const slow = loadFile(`${served}slow`);
const packed = loadFile(`${served}packed`);
const measured = loadFile(`${served}measured`);
const inside = loadFile(spelled);
for (const entry of [cut, slow, packed, measured, inside]) { group.add(entry); }
let partly = 0.0;
let early = false;
let known = 0.0;
let heard = 0;
image.whenSettled((): void => { heard++; });

function look(): void {
	if (slow.loadState() == LoadState.Pending && slow.progress() > 0.0) { partly = slow.progress(); }
	if (packed.loadState() == LoadState.Pending && packed.progress() >= 1.0) { early = true; }
	if (measured.loadState() == LoadState.Pending && measured.progress() == 0.5) { known = 0.5; }
	const waits = settleLoads() > 0 || group.loadState() == LoadState.Pending || missing.loadState() == LoadState.Pending ||
		prefetched.some((entry: FileEntry): boolean => entry.loadState() == LoadState.Pending);
	if (waits) { setTimeout(look, 5); return; }
	const ready = prefetched.filter((entry: FileEntry): boolean => entry.state == LoadState.Ready).length;
	console.log(`same=${same} bytes=${image.bytes().length} heard=${heard} missing=${missing.error} prefetched=${ready}`);
	console.log(`cut=${cut.bytes().length} slow=${slow.bytes().length} partly=${partly > 0.0 && partly < 1.0} inside=${inside.bytes().length} group=${group.progress()} ${group.error}`);
	console.log(`packed=${packed.bytes().length} early=${early} measured=${measured.bytes().length} known=${known}`);
	group.letGo();
	fileCache().evict(image.url);
	const fresh = loadFile(image.url);
	fresh.whenSettled((): void => {
		console.log(`fresh=${fresh !== image} ${fresh.bytes().length}`);
		when (!js) { readBeside(); }
	});
	waitFresh();
}

// A file of this machine while more requests wait on their server than it answers in that time.
when (!js) {
	function readBeside(): void {
		const held: FileEntry[] = [];
		// Names no earlier run kept on disk.
		const now = Date.now();
		for (let i = 0; i < 8; i++) { held.push(loadFile(`${served}held?${now}-${i}`)); }
		const local = loadFile("tests/fixtures/png/alpha2x2.png");
		local.whenSettled((): void => {
			console.log(`beside=${held.every((entry: FileEntry): boolean => entry.loadState() == LoadState.Pending)}`);
			for (const entry of held) { releaseFile(entry); }
		});
	}
}

function waitFresh(): void { if (settleLoads() > 0) { setTimeout(waitFresh, 5); } }

look();
