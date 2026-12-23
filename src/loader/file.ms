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

// Chrome's connections per host on HTTP/1.1: more prefetches in flight only queue in the browser,
// ahead of a load the frame asks for.
export const PREFETCH_IN_FLIGHT: int32 = 6;
// Babylon's default for a request no server answered: three more, after 500, 1000 and 2000 ms
// (Misc/retryStrategy.ts:12-20).
export const RETRIES: int32 = 3;
export const RETRY_DELAY_MS: int32 = 500;

let resolver: (url: string) => string = (url: string): string => url;

// Names where each URL asked for from now on is fetched, such as a manifest's hashed file on a CDN
// (three.js LoadingManager.setURLModifier). Entries keep the URL the app wrote.
export function resolveUrls(resolve: (url: string) => string): void {
	resolver = resolve;
}

// Where `url` is fetched, for what a page loads itself, such as the program of a Worker.
export function resolvedUrl(url: string): string { return resolver(url); }

// What a request for a file says beside its URL, named as fetch names it (three.js Loader
// setRequestHeader and setWithCredentials @61de141, Godot HTTPRequest.timeout @e7cfa29).
export interface FileRequest {
	headers?: Record<string, string>;
	// Whether a page sends its cookies to another origin; a native program has none.
	credentials?: "omit" | "same-origin" | "include";
	// How many milliseconds a server may send nothing before it is asked again.
	timeout?: int32;
}

// std's own limit for a native request, so a page gives up on a silent server as soon.
const SILENT_MS: int32 = 30000;

let describer: (url: string) => FileRequest = (url: string): FileRequest => ({});

// Says how each URL asked for from now on is requested. It is asked for every URL, so a token goes
// only to the server it is for.
export function requestFilesWith(describe: (url: string) => FileRequest): void {
	describer = describe;
}

// A FileRequest as every backend takes it: `headers` holds a "name:value" line each.
export struct RequestLines {
	headers: string;
	credentials: string;
	timeout: int32;
}

function requestLines(url: string): RequestLines {
	const request = describer(url);
	const lines: string[] = [];
	const headers = request.headers;
	if (headers !== undefined) {
		for (const [name, value] of headers) {
			const line = `${name}:${value.trim()}`;
			if (line.includes("\n") || line.includes("\r")) {
				console.log(`requestFilesWith gives ${url} a header ${name} with a line break in it`);
				unreachable;
			}
			lines.push(line);
		}
	}
	return {
		headers: lines.join("\n"),
		credentials: request.credentials ?? "same-origin",
		timeout: request.timeout ?? SILENT_MS,
	};
}

function hexDigit(code: int32): int32 {
	if (code >= 48 && code <= 57) { return code - 48; }
	if (code >= 65 && code <= 70) { return code - 55; }
	return code >= 97 && code <= 102 ? code - 87 : -1;
}

// RFC 3986 §2.1; a percent sign no two hex digits follow stays.
function percentBytes(text: string): uint8[] {
	const written = Buffer.fromString(text, "utf8");
	const bytes: uint8[] = [];
	for (let i = 0; i < written.length; i++) {
		const spelled = written[i] == (37 as uint8) && i + 2 < written.length;
		const high = spelled ? hexDigit(written[i + 1] as int32) : -1;
		const low = spelled ? hexDigit(written[i + 2] as int32) : -1;
		if (high < 0 || low < 0) { bytes.push(written[i]); continue; }
		bytes.push((high * 16 + low) as uint8);
		i += 2;
	}
	return bytes;
}

// `text` for a URL read as a path.
export function percentDecoded(text: string): string {
	return text.includes("%") ? percentBytes(text).asString() : text;
}

const outdated: Map<string, boolean> = new Map<string, boolean>();

// The next load of `url` asks its server whether a cached copy is still current.
export function outdateFile(url: string): void {
	outdated.set(url, true);
}

function takeOutdated(url: string): boolean {
	return outdated.delete(url);
}

when (emcc) {
	import {
		voidFileStart, voidFileHurry, voidFileState, voidFileHttpStatus, voidFileProgress, voidFileSize,
		voidFileCopy, voidFileDrop, voidObjectUrlMake, voidObjectUrlRevoke,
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

	// A blob: URL of the page naming a copy of `bytes`, as the File API's URL.createObjectURL.
	export function createObjectURL(bytes: Buffer): string {
		const copied: uint8[] = new Array<uint8>(Math.max(bytes.length as int32, 1));
		for (let i = 0; i < (bytes.length as int32); i++) { copied[i] = bytes[i] as uint8; }
		return voidObjectUrlMake(copied[0], bytes.length as int32) as string;
	}

	export function revokeObjectURL(url: string): void { voidObjectUrlRevoke(url); }
} else when (js) {
	import { PageBytes, keepPageFile, takePageFile } from "./pageStore";

	extern class PageResponse {
		ok: boolean;
		status: int32;
		extern arrayBuffer(): Promise<PageBytes>;
	}

	// What has arrived of one file; the page's own loop writes it.
	extern class PageProgress {
		ratio: float64;
	}

	extern class PageAbort {
		extern abort(): void;
	}

	extern function pageAbort(): PageAbort from "new AbortController()";
	extern function pageBytes(body: PageBytes): Uint8Array from "new Uint8Array(#)";
	extern function pageFetch(url: string, cache: string, abort: PageAbort, credentials: string, headers: string): Promise<PageResponse>
		from "fetch(#, { mode: 'cors', cache: #, signal: #.signal, credentials: #, headers: #.split('\\n').filter(Boolean).map((line) => [line.slice(0, line.indexOf(':')), line.slice(line.indexOf(':') + 1)]) })";
	extern function pageProgress(): PageProgress from "({ ratio: 0 })";
	// Aborts the request once nothing has come for `ms`; pageBody says when something does.
	extern function pageListen(progress: PageProgress, abort: PageAbort, ms: int32): void
		from "((progress, abort, ms) => { progress.heard = () => { clearTimeout(progress.timer); progress.timer = setTimeout(() => abort.abort(), ms); }; progress.heard(); })(#, #, #)";
	extern function pageListened(progress: PageProgress): void from "clearTimeout(#.timer)";
	// The body by chunks, for its progress when the server says how long it is; the total as in
	// fileLoad.c.
	extern function pageBody(response: PageResponse, progress: PageProgress): Promise<PageBytes>
		from "(async (response, progress) => { const spelled = response.headers.get('content-encoding') ? 0 : response.headers.get('content-length'); const total = Number(response.headers.get('x-file-size') || spelled) || 0; if (!response.body) return response.arrayBuffer(); const reader = response.body.getReader(); const parts = []; let received = 0; for (;;) { const { done, value } = await reader.read(); if (done) break; progress.heard(); parts.push(value); received += value.length; if (received < total) progress.ratio = received / total; } return new Blob(parts).arrayBuffer(); })(#, #)";
	extern function pageWait(ms: int32): Promise<void> from "new Promise((done) => setTimeout(done, #))";
	extern function pageObjectUrl(bytes: Buffer): string from "URL.createObjectURL(new Blob([#]))";
	extern function pageRevokeObjectUrl(url: string): void from "URL.revokeObjectURL(#)";

	// A blob: URL of the page naming a copy of `bytes`, as the File API's URL.createObjectURL.
	export function createObjectURL(bytes: Buffer): string { return pageObjectUrl(bytes); }

	export function revokeObjectURL(url: string): void { pageRevokeObjectUrl(url); }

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
	import { readFileBytes } from "std/fs";

	function dataBytes(url: string): Result<Buffer, string> {
		const comma = url.indexOf(",") as int32;
		if (comma < 0) { return Result.err("a data: URL without a comma"); }
		const fragment = url.indexOf("#") as int32;
		const payload = percentBytes(url.substring(comma + 1, fragment > comma ? fragment : url.length as int32));
		if (!isBase64(url.substring(0, comma))) { return Result.ok(Buffer.from(payload)); }
		return base64Bytes(payload);
	}

	// A data: URL as a browser reads one (WHATWG fetch, "data: URL processor").
	function isBase64(head: string): boolean {
		const at = head.lastIndexOf(";") as int32;
		return at >= 0 && head.substring(at + 1).trim().toLowerCase() == "base64";
	}

	function isBase64Digit(byte: uint8): boolean {
		const code = byte as int32;
		return (code >= 65 && code <= 90) || (code >= 97 && code <= 122) || (code >= 48 && code <= 57) || code == 43 || code == 47;
	}

	// Blanks anywhere and the padding left out are fine; anything else is refused, as fetch refuses it
	// (WHATWG infra, "forgiving-base64 decode").
	function base64Bytes(payload: readonly uint8[]): Result<Buffer, string> {
		const digits = payload.filter((byte: uint8): boolean => byte != 32 && (byte < 9 || byte > 13 || byte == 11));
		const padded = digits.length % 4 == 0;
		for (let i = 0; i < 2 && padded && digits.length > 0 && digits[digits.length - 1] == 61; i++) { digits.pop(); }
		if (digits.length % 4 == 1 || !digits.every(isBase64Digit)) { return Result.err("a data: URL with broken base64"); }
		return Result.ok(Buffer.fromString(digits.asString(), "base64"));
	}

	// Natively a blob: URL names a copy kept here, as Bevy's memory Dir keeps bytes under a path
	// (io/memory.rs:65); the URL is the File API's shape, so one name works on every backend.
	const objectUrls: Map<string, Buffer> = new Map<string, Buffer>();
	let madeObjectUrls: int32 = 0;

	function copyOf(bytes: Buffer): Buffer {
		const copy = Buffer.alloc(bytes.length);
		copy.set(bytes);
		return copy;
	}

	// A blob: URL naming a copy of `bytes` until revokeObjectURL, as the File API's
	// URL.createObjectURL: a later change to `bytes` does not reach it.
	export function createObjectURL(bytes: Buffer): string {
		madeObjectUrls++;
		const url = `blob:void/${madeObjectUrls}`;
		objectUrls.set(url, copyOf(bytes));
		return url;
	}

	// Forgets the bytes; a load already made keeps them, a later one fails, as a revoked URL's fetch.
	export function revokeObjectURL(url: string): void { objectUrls.delete(url); }

	function objectBytes(url: string): Result<Buffer, string> {
		const kept = objectUrls.get(url);
		if (kept === null) { return Result.err("no createObjectURL names it, or it was revoked"); }
		return Result.ok(copyOf(kept));
	}

	function localBytes(path: string): Result<Buffer, string> {
		const read = readFileBytes(path);
		return read.ok ? Result.ok(read.value) : Result.err(read.error.message);
	}

	// The bytes of a URL already in memory, or null for a file the pool reads.
	function bytesInMemory(url: string): Result<Buffer, string> | null {
		if (url.startsWith("data:")) { return dataBytes(url); }
		if (url.startsWith("blob:")) { return objectBytes(url); }
		return null;
	}

	function localPath(url: string): string {
		return url.startsWith("file://") ? percentDecoded(url.substring(7)) : url;
	}

	// A request a native HTTP source answers on its own time (http.ms).
	export class RemoteFile {
		state: LoadState = LoadState.Pending;
		error: string = "";
		read: Buffer = Buffer.alloc(0);
		ratio: float32 = 0.0;

		// Starts now a request a prefetch still holds back.
		hurry(): void {}

		abandon(): void {}

		// Settles on this thread before it returns.
		finish(): void {}
	}

	struct LocalRead {
		error: string;
		bytes: Buffer;
	}

	function readLocal(path: string): LocalRead {
		const found = localBytes(path);
		return found.ok ? { error: "", bytes: found.value } : { error: found.error, bytes: Buffer.alloc(0) };
	}

	// A file on this machine, read on the pool so a large one does not stop the frame that asks for
	// it (Bevy's FileAssetReader runs on its IO pool, as http.ms reads a kept file here).
	class LocalFile extends RemoteFile {
		private path: string;
		private abandoned: boolean = false;

		constructor(path: string) {
			super();
			this.path = path;
			this.readOnPool(path);
		}

		abandon(): void { this.abandoned = true; }

		finish(): void {
			this.abandon();
			this.take(readLocal(this.path));
		}

		private async readOnPool(path: string): Promise<void> {
			const done = await spawn((): LocalRead => readLocal(path));
			if (!this.abandoned) { this.take(done); }
		}

		private take(done: LocalRead): void {
			if (done.error != "") {
				this.error = done.error;
				this.state = LoadState.Failed;
				return;
			}
			this.read = done.bytes;
			this.ratio = 1.0;
			this.state = LoadState.Ready;
		}
	}

	// Settles the entry before it returns, as Godot's load_threaded_get waits when asked early
	// (doc/classes/ResourceLoader.xml:122-131); for what cannot draw without it. It reads the file on
	// this thread and not by turning the loop, which would run the app's timers inside the caller. A
	// page cannot wait, so a browser build has no such call.
	export function finishLoad(entry: FileEntry): LoadState {
		if (entry.loadState() == LoadState.Pending) { entry.finish(); }
		return entry.loadState();
	}

	let openRemote: ((url: string, queued: boolean, revalidate: boolean, request: RequestLines) => RemoteFile) | null = null;

	export function readRemoteFilesWith(open: (url: string, queued: boolean, revalidate: boolean, request: RequestLines) => RemoteFile): void {
		openRemote = open;
	}

	// Null when the app turned no source of remote files on.
	function openRemoteFile(url: string, queued: boolean, revalidate: boolean): RemoteFile | null {
		const open = openRemote;
		return open === null ? null : open(url, queued, revalidate, requestLines(url));
	}

	let shippedReader: ((name: string) => Result<Buffer, string>) | null = null;

	// Reads the files an Android app ships, which stay inside its APK with no path: an Ion app passes
	// Ion's readResource, which reads them through AAssetManager, as Dioxus asset-resolver
	// native.rs:236 and Bevy io/android.rs:10-19 do. It runs on the thread that loads, since
	// readResource reports its status through one global.
	export function readShippedFilesWith(read: (name: string) => Result<Buffer, string>): void {
		shippedReader = read;
	}

	function readShippedFile(name: string): Result<Buffer, string> {
		const read = shippedReader;
		const missing = "a file of the APK needs readShippedFilesWith, such as Ion's readResource";
		return read === null ? Result.err(missing) : read(name);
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

		constructor(url: string, queued: boolean) {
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
						this.take(readShippedFile(localPath(source)));
						return;
					}
				}
				this.remote = new LocalFile(localPath(source));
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

		pendingProgress(): float32 { return this.remote?.ratio ?? 0.0; }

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

when (hcr || voidLiveAssets) {
	import { checkWith, keepLive } from "./live";

	checkWith(sourceStamp, outdateFile);

	// What loads from the changed file meanwhile shares the fresh entry, so the file is read once.
	keepLive<FileEntry>(files, (entry: FileEntry): string[] => [entry.url],
		(entry: FileEntry): FileEntry => { files.evict(entry.url); return loadFile(entry.url); },
		(entry: FileEntry, fresh: FileEntry): void => {
			when (emcc) {
				const source = entry.source;
				entry.source = fresh.source;
				fresh.source = source;
			} else {
				entry.read = fresh.read;
			}
		});
}

// The next load of `url` asks again, also when one is still on its way (Flutter image_cache.dart:253-262
// @f101991); what holds that one keeps it.
export function evictFile(url: string): void { const _there = files.evict(url); }

// The loaded files by URL: peek, evict, limitIdle.
export function fileCache(): LoadTable<FileEntry> { return files; }
