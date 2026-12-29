// Loads each of VOID_FILES_ASK in turn through a store kept under VOID_FILES_KEPT, and prints what came.
// A name after "!" is evicted first, one after "=" is waited for by finishLoad; "clear" empties the store,
// and "prefetch" asks for twenty files nobody reads and for forty it drops at once (scripts/fileStore.test.mjs, scripts/pageStore.test.mjs).
import { clearHttpFiles, useHttpFiles } from "../../src/loader/http";
import { FileRequest, fileCache, loadFile, prefetchFile, releaseFile, requestFilesWith } from "../../src/loader/file";

when (js) {
	extern const served: string from "process.env.VOID_FILES_URL";
	extern const kept: string from "process.env.VOID_FILES_KEPT";
	extern const most: string from "process.env.VOID_FILES_MAX";
	extern const asked: string from "process.env.VOID_FILES_ASK";
} else {
	import { env } from "std/process";
	const served = env.get("VOID_FILES_URL");
	const kept = env.get("VOID_FILES_KEPT");
	const most = env.get("VOID_FILES_MAX");
	const asked = env.get("VOID_FILES_ASK");
}

when (!js && !emcc) {
	import { finishLoad } from "../../src/loader/file";
}

useHttpFiles(kept, { maxBytes: parseInt(most) as int64 });
requestFilesWith((url: string): FileRequest => {
	if (url.includes("private")) { return { headers: { authorization: "Bearer token ", "x-app": "void" }, credentials: "include" }; }
	return url.includes("silent") || url.includes("stalled") ? { timeout: 300 } : {};
});

async function main(): Promise<void> {
	for (const word of asked.split(" ")) {
		if (word == "clear") { await clearHttpFiles(); continue; }
		if (word == "prefetch") {
			for (let i = 0; i < 20; i++) { prefetchFile(`${served}held${i}`); }
			for (let i = 0; i < 40; i++) { releaseFile(loadFile(`${served}dropped${i}`)); }
			await new Promise<void>((resolve, _reject) => { setTimeout((): void => { resolve(); }, 1000); });
			console.log("prefetch waited");
			continue;
		}
		when (!js && !emcc) {
			if (word.startsWith("=")) {
				let timers = 0;
				setTimeout((): void => { timers++; }, 0);
				const waited = loadFile(served + word.substring(1));
				const _state = finishLoad(waited);
				console.log(`${word} ${waited.error == "" ? waited.bytes().toString() : `failed: ${waited.error}`} timers ${timers}`);
				releaseFile(waited);
				continue;
			}
		}
		const name = word.startsWith("!") ? word.substring(1) : word;
		const url = served + name;
		if (word.startsWith("!")) { fileCache().evict(url); }
		const entry = loadFile(url);
		let said = "";
		try { await entry.loaded; said = entry.bytes().toString(); } catch (e) { said = `failed: ${entry.error}`; }
		console.log(`${word} ${said}`);
		releaseFile(entry);
	}
}

main();
