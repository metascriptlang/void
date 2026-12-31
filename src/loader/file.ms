// Void Loader — a file's bytes by URL. One call reads what the program shipped and what a
// server holds, told apart by the URL (Bevy's AssetSource, path.rs:107-136):
//
//     "art/card.png"         beside the page in a browser, a path natively
//     "https://…"            fetched; natively once the app called useHttpFiles (http.ms)
//     "data:…"               the bytes the URL spells out
//     "blob:…"               bytes the app holds, named by createObjectURL
//
// In a browser the page fetches and keeps the bytes, so an image decodes there without crossing
// into wasm; natively a path is read when asked.

import { Buffer } from "std/core/buffer";
import { LoadEntry, LoadState, LoadTable } from "./load";
import {
	PREFETCH_IN_FLIGHT, RETRIES, RETRY_DELAY_MS, RequestLines, outdateFile, requestLines,
	resolvedUrl, takeOutdated,
} from "./file/request";
export {
	FileRequest, PREFETCH_IN_FLIGHT, RETRIES, RETRY_DELAY_MS, RequestLines, outdateFile,
	requestFilesWith, resolveUrls, resolvedUrl,
} from "./file/request";
export { percentDecoded } from "./file/percent";
export { createObjectURL, revokeObjectURL } from "./file/objectUrl";

when (emcc && !raiser) {
	import {
		voidFileStart, voidFileHurry, voidFileState, voidFileHttpStatus, voidFileProgress, voidFileSize,
		voidFileCopy, voidFileDrop,
	} from "./fileLoad.h";

	when (voidLiveAssets) {
		import { voidFileStamp } from "./fileStamp.h";
		import { noteRead } from "./live";

		// The version a server names for a file of this page's own origin: asked for with each call and
		// answered by a later one, "?" until then.
		export function sourceStamp(url: string): string | null {
			const stamp = voidFileStamp(resolvedUrl(url)) as string;
			return stamp == "?" ? null : stamp;
		}
	}

	export class FileEntry extends LoadEntry {
		// Names the file in the page's Module.voidFiles.
		source: int32;

		constructor(url: string, queued: boolean) {
			super(url);
			when (voidLiveAssets) { noteRead(url); }
			const revalidate = takeOutdated(url);
			const source = resolvedUrl(url);
			const request = requestLines(source);
			this.source = voidFileStart(source, queued ? 1 : 0, PREFETCH_IN_FLIGHT, RETRIES, RETRY_DELAY_MS, revalidate ? 1 : 0,
				request.headers, request.credentials, request.timeout);
		}

		settle(): void {
			const state = voidFileState(this.source);
			if (state == 1) {
				this.state = LoadState.Ready;
			} else if (state == 2) {
				const status = voidFileHttpStatus(this.source);
				this.error = status > 0 ? `HTTP ${status}` : "network or CORS failure";
				this.state = LoadState.Failed;
			}
		}

		hurry(): void { voidFileHurry(this.source); }

		pendingProgress(): float32 { return voidFileProgress(this.source) as float32; }

		letGo(): void { files.release(this); }

		drop(): void { voidFileDrop(this.source); }

		// A copy of a ready file's bytes.
		bytes(): Buffer {
			const size = voidFileSize(this.source);
			const copied: uint8[] = new Array<uint8>(size);
			if (size > 0) { voidFileCopy(this.source, copied[0]); }
			const out = Buffer.alloc(size);
			out.set(copied);
			return out;
		}
	}
} else when (js) {
	import { PageBytes, keepPageFile, takePageFile } from "./pageStore";
	import {
		PageAbort, PageProgress, pageAbort, pageBody, pageBytes, pageFetch, pageListen,
		pageListened,
		pageProgress, pageWait,
	} from "./file/pageFetch";

	let running: int32 = 0;
	let waiting: FileEntry[] = [];

	function arrived(entry: FileEntry, bytes: PageBytes): void {
		const body = pageBytes(bytes);
		const read = Buffer.alloc(body.length);
		read.set(body);
		entry.read = read;
		entry.state = LoadState.Ready;
	}

	// The copy useHttpFiles keeps, when there is one; when it answers is fileLoad.c's rule.
	async function takeKept(entry: FileEntry): Promise<boolean> {
		if (!inStore(entry.source)) { return false; }
		const kept = await takePageFile(entry.source);
		if (kept === null || entry.state != LoadState.Pending) { return false; }
		arrived(entry, kept);
		return true;
	}

	function inStore(url: string): boolean { return !url.startsWith("data:") && !url.startsWith("blob:"); }

	function namesServer(url: string): boolean { return url.startsWith("http://") || url.startsWith("https://"); }

	async function run(entry: FileEntry): Promise<void> {
		running++;
		if (entry.cache == "default" && namesServer(entry.source)) { await takeKept(entry); }
		let attempt = 0;
		while (entry.state == LoadState.Pending && !entry.dropped) {
			entry.abort = pageAbort();
			pageListen(entry.received, entry.abort, entry.request.timeout);
			try {
				const response = await pageFetch(entry.source, entry.cache, entry.abort, entry.request.credentials, entry.request.headers);
				if (response.ok) {
					const body = await pageBody(response, entry.received);
					arrived(entry, body);
					if (inStore(entry.source)) { keepPageFile(entry.source, body); }
				} else if (response.status < 500 || !await takeKept(entry)) {
					entry.error = `HTTP ${response.status}`;
					entry.state = LoadState.Failed;
				}
			} catch (e) {
				pageListened(entry.received);
				if (!entry.dropped && await takeKept(entry)) { break; }
				if (attempt < RETRIES && !entry.dropped) { await pageWait(RETRY_DELAY_MS * 2 ** attempt); }
				if (attempt >= RETRIES || entry.dropped) {
					entry.error = "network or CORS failure";
					entry.state = LoadState.Failed;
				}
				attempt++;
			}
		}
		pageListened(entry.received);
		running--;
		pump();
	}

	function pump(): void {
		while (waiting.length > 0 && running < PREFETCH_IN_FLIGHT) {
			const next = waiting[0];
			waiting = waiting.slice(1);
			run(next);
		}
	}

	when (voidLiveAssets) {
		import { noteRead } from "./live";

		// As the emcc build's sourceStamp above; fileStamp.c is the same rule.
		extern function pageStamp(url: string): string
			from "((url) => { const stamps = globalThis.voidStamps ??= new Map(); if (new URL(url, location.href).origin !== location.origin || !/^http/.test(new URL(url, location.href).protocol)) return '?'; let known = stamps.get(url); if (!known) stamps.set(url, known = { value: '?', asking: false }); if (!known.asking) { known.asking = true; fetch(url, { method: 'HEAD', cache: 'no-store' }).then((r) => { known.value = r.ok ? [r.headers.get('etag'), r.headers.get('last-modified'), r.headers.get('content-length')].join('|') : (r.status === 404 ? '' : '?'); }, () => {}).finally(() => { known.asking = false; }); } return known.value; })(#)";

		export function sourceStamp(url: string): string | null {
			const stamp = pageStamp(resolvedUrl(url));
			return stamp == "?" ? null : stamp;
		}
	}

	export class FileEntry extends LoadEntry {
		read: Buffer = Buffer.alloc(0);
		abort: PageAbort = pageAbort();
		received: PageProgress = pageProgress();
		dropped: boolean = false;
		source: string;
		request: RequestLines;
		cache: string;

		constructor(url: string, queued: boolean) {
			super(url);
			when (voidLiveAssets) { noteRead(url); }
			this.source = resolvedUrl(url);
			this.request = requestLines(this.source);
			this.cache = takeOutdated(url) ? "no-cache" : "default";
			if (queued) { waiting.push(this); pump(); } else { run(this); }
		}

		hurry(): void {
			const others = waiting.filter((other: FileEntry): boolean => other !== this);
			if (others.length == waiting.length) { return; }
			waiting = others;
			run(this);
		}

		drop(): void {
			waiting = waiting.filter((other: FileEntry): boolean => other !== this);
			this.dropped = true;
			this.abort.abort();
			this.read = Buffer.alloc(0);
		}

		pendingProgress(): float32 { return this.received.ratio as float32; }

		letGo(): void { files.release(this); }

		bytes(): Buffer { return this.read; }
	}
} else {
	import { dataBytes } from "./file/dataUrl";
	import {
		LocalFile, RemoteFile, localPath, openRemoteFile, openShippedFile,
	} from "./file/native";
	import { objectBytes } from "./file/objectUrl";
	export { RemoteFile, readRemoteFilesWith, readShippedFilesWith } from "./file/native";

	// The bytes of a URL already in memory, or null for a file the pool reads.
	function bytesInMemory(url: string): Result<Buffer, string> | null {
		if (url.startsWith("data:")) { return dataBytes(url); }
		if (url.startsWith("blob:")) { return objectBytes(url); }
		return null;
	}

	// Settles the entry before it returns, as Godot's load_threaded_get waits when asked early
	// (doc/classes/ResourceLoader.xml:122-131); for what cannot draw without it. It reads the file on
	// this thread and not by turning the loop, which would run the app's timers inside the caller. A
	// page cannot wait, so a browser build has no such call.
	export function finishLoad(entry: FileEntry): LoadState {
		if (entry.loadState() == LoadState.Pending) { entry.finish(); }
		return entry.loadState();
	}

	// As loadFile and finishLoad, but a file no one has asked for is read on this thread alone, where
	// those two read it on the pool as well.
	export function loadFileNow(url: string): FileEntry {
		const entry = files.hold(url) ?? files.add(new FileEntry(url, false, true));
		const _settled = finishLoad(entry);
		return entry;
	}

	when (hcr || voidLiveAssets) {
		import { changeStamp } from "std/fs";
		import { noteRead } from "./live";

		export function sourceStamp(url: string): string | null {
			const source = resolvedUrl(url);
			return source.includes(":") && !source.startsWith("file://") ? null : changeStamp(localPath(source));
		}
	}

	export class FileEntry extends LoadEntry {
		read: Buffer = Buffer.alloc(0);
		private remote: RemoteFile | null = null;

		constructor(url: string, queued: boolean, now: boolean = false) {
			super(url);
			when (hcr || voidLiveAssets) { noteRead(url); }
			const revalidate = takeOutdated(url);
			const source = resolvedUrl(url);
			if (source.startsWith("http://") || source.startsWith("https://")) {
				this.remote = openRemoteFile(source, queued, revalidate);
				if (this.remote === null) {
					this.fail("call useHttpFiles (loader/http.ms) to load from a server");
				}
				return;
			}
			const found = bytesInMemory(source);
			if (found === null) {
				when (android) {
					if (!localPath(source).startsWith("/")) {
						this.remote = openShippedFile(localPath(source), now);
						if (this.remote === null) {
							this.fail("a file of the APK needs readShippedFilesWith, such as Ion's readResource");
						}
						return;
					}
				}
				this.remote = new LocalFile(localPath(source), false, now);
				return;
			}
			this.take(found);
		}

		settle(): void {
			const remote = this.remote;
			if (remote === null) { return; }
			if (remote.state == LoadState.Pending) { return; }
			this.remote = null;
			if (remote.state == LoadState.Failed) { this.fail(remote.error); return; }
			this.read = remote.read;
			this.state = LoadState.Ready;
		}

		hurry(): void { this.remote?.hurry(); }

		finish(): void { this.remote?.finish(); }

		pendingProgress(): float32 { return this.remote?.arrived() ?? 0.0; }

		drop(): void {
			this.remote?.abandon();
			this.remote = null;
			this.read = Buffer.alloc(0);
		}

		letGo(): void { files.release(this); }

		bytes(): Buffer { return this.read; }

		private fail(why: string): void {
			this.error = why;
			this.state = LoadState.Failed;
		}

		private take(found: Result<Buffer, string>): void {
			if (!found.ok) { this.fail(found.error); return; }
			this.read = found.value;
			this.state = LoadState.Ready;
		}
	}
}

// Nothing unheld is kept: a browser has its HTTP cache and a path has its disk.
const files = new LoadTable<FileEntry>(0, outdateFile);

function held(url: string, queued: boolean): FileEntry {
	return files.hold(url) ?? files.add(new FileEntry(url, queued));
}

// The entry of `url`, held once more; each call is paired with a releaseFile.
export function loadFile(url: string): FileEntry {
	const entry = held(url, false);
	if (entry.state == LoadState.Pending) { entry.hurry(); }
	return entry;
}

// As loadFile, but at most PREFETCH_IN_FLIGHT such loads run at a time.
export function prefetchFile(url: string): FileEntry {
	return held(url, true);
}

export function releaseFile(entry: FileEntry): void {
	files.release(entry);
}

when (emcc && !raiser) {
	function takeBytes(entry: FileEntry, fresh: FileEntry): void {
		const source = entry.source;
		entry.source = fresh.source;
		fresh.source = source;
	}
} else {
	function takeBytes(entry: FileEntry, fresh: FileEntry): void { entry.read = fresh.read; }
}

when (hcr || voidLiveAssets) {
	import { checkWith, keepLive } from "./live";

	checkWith(sourceStamp, outdateFile);

	// What loads from the changed file meanwhile shares the fresh entry, so the file is read once.
	keepLive<FileEntry>(files, (entry: FileEntry): string[] => [entry.url],
		(entry: FileEntry): FileEntry => { files.evict(entry.url); return loadFile(entry.url); },
		takeBytes);
}

// The next load of `url` asks again, also when one is still on its way (Flutter image_cache.dart:253-262
// @f101991); what holds that one keeps it.
export function evictFile(url: string): void { const _there = files.evict(url); }

// The loaded files by URL: peek, evict, limitIdle.
export function fileCache(): LoadTable<FileEntry> { return files; }
