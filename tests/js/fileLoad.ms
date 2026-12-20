import { loadFile, prefetchFile, releaseFile, FileEntry } from "../../src/loader/file";
import { LoadState, settleLoads, whenSettled } from "../../src/loader/load";

extern function setTimeout(callback: () => void, ms: int32): void;
extern const served: string from "process.env.VOID_FILES_URL";

const image = loadFile(`${served}a.png`);
const same = loadFile(`${served}a.png`) === image;
const missing = loadFile(`${served}missing`);
const prefetched: FileEntry[] = [];
for (let i = 0; i < 9; i++) { prefetched.push(prefetchFile(`${served}a.png?${i}`)); }
releaseFile(prefetchFile(`${served}a.png?dropped`));
let heard = 0;
image.whenSettled((): void => { heard++; });

function look(): void {
	const waits = settleLoads() > 0 || missing.loadState() == LoadState.Pending ||
		prefetched.some((entry: FileEntry): boolean => entry.loadState() == LoadState.Pending);
	if (waits) { setTimeout(look, 5); return; }
	const ready = prefetched.filter((entry: FileEntry): boolean => entry.state == LoadState.Ready).length;
	console.log(`same=${same} bytes=${image.bytes().length} heard=${heard} missing=${missing.error} prefetched=${ready}`);
}

look();
