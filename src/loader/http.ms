// Void Loader — files from a server for a native program, which the app turns on by name, so one
// that loads nothing remote links no HTTP and no TLS (Bevy's WebAssetPlugin, io/web.rs:14-60):
//
//     useHttpFiles();                       // or useHttpFiles("cache/files") to keep them on disk
//     const entry = loadImage("https://cdn.example.com/card.webp");
//
// A kept file is used without asking its server (Bevy's web_asset_cache), so keep files whose name
// changes with their content. fileCache().evict(url) makes the next load ask whether the kept copy is
// still current; when no server answers, or it answers with a fault of its own (5xx), the kept copy
// is the file (transformers.js hub.js:240-272 @26ad3dd0b, RFC 5861 §4).

export interface HttpFilesOptions {
	// Over this many bytes the longest unused files leave until half of it is left (SDWebImage
	// SDDiskCache.m:218-240 @c3ad5e1a9); 0 keeps every file.
	maxBytes?: int64;
}

when (!emcc && !js) {
	import { Atomic } from "std/atomic";
	import { Buffer } from "std/core/buffer";
	import { FetchOptions, HttpErrorKind, HttpHeaders, createHeaders, fetchSync, getHeader, setHeader } from "std/core/fetch";
	import {
		ensureDir, fileSize, isFile, modifiedTime, readDirNames, readFile, readFileBytes, remove, rename, writeFile, writeFileBytes,
	} from "std/fs";
	import { sha256 } from "std/crypto/sha256";
	import { availableParallelism } from "std/os";
	import { LoadState } from "./load";
	import { PREFETCH_IN_FLIGHT, RETRIES, RETRY_DELAY_MS, RemoteFile, RequestLines, readRemoteFilesWith } from "./file";

	struct Answer {
		status: int32;
		unanswered: boolean;
		error: string;
		bytes: Buffer;
		// Bytes newly kept on disk.
		added: int64;
	}

	const DEFAULT: int32 = -1;
	const NAME_DIGITS: int32 = 64;
	const NOTE = ".note";
	const PART = ".part";
	const PART_LEFT_BEHIND_S: float64 = 86400.0;
	const NOT_COUNTED: int64 = -1;
	const NO_SLOT: int32 = -1;

	struct Arriving { millionths: Atomic<int32>; }

	// One for each request in flight, written by the thread that reads it (Godot's HTTPRequest shares
	// `downloaded` the same way, http_request.h:94 @e7cfa294).
	let arriving: Arriving[PREFETCH_IN_FLIGHT];
	const freeSlots: int32[] = [];
	for (let slot: int32 = 0; slot < PREFETCH_IN_FLIGHT; slot++) { freeSlots.push(slot); }

	function answered(status: int32, error: string, bytes: Buffer, added: int64 = 0): Answer {
		return { status: status, unanswered: false, error: error, bytes: bytes, added: added };
	}

	// Beside each kept file: its ETag and its Last-Modified, a line each. The note is written again on
	// every use, so its time is the last one.
	function touch(kept: string): void {
		const note = readFile(kept + NOTE);
		const _noted = writeFile(kept + NOTE, note.ok ? note.value : "\n");
	}

	function keptCopy(kept: string): Answer | null {
		if (kept == "") { return null; }
		const found = readFileBytes(kept);
		if (!found.ok) { return null; }
		touch(kept);
		return answered(200, "", found.value);
	}

	// With `revalidate`, asks whether the copy the note describes is still current; a copy without a note
	// is asked for whole. std would hand the app's headers to whatever host a redirect names
	// (.inbox/compiler/2026-12-22-fetch-sends-authorization-*), so a request with any follows none.
	function requestOf(
		request: RequestLines, kept: string, revalidate: boolean, slot: int32,
	): FetchOptions {
		const headers = createHeaders();
		for (const line of request.headers.split("\n")) {
			const colon = line.indexOf(":") as int32;
			if (colon > 0) { setHeader(headers, line.substring(0, colon), line.substring(colon + 1)); }
		}
		if (revalidate && kept != "" && isFile(kept)) {
			const note = readFile(kept + NOTE);
			const lines = note.ok ? note.value.split("\n") : [];
			if (lines.length > 0 && lines[0] != "") { setHeader(headers, "if-none-match", lines[0]); }
			if (lines.length > 1 && lines[1] != "") { setHeader(headers, "if-modified-since", lines[1]); }
		}
		return {
			method: "GET",
			body: "",
			headers: headers,
			timeout: request.timeout,
			maxRedirects: DEFAULT,
			onProgress: (received: int64, total: int64): void => {
				if (slot != NO_SLOT && received < total) {
					arriving[slot].millionths.store((received * 1000000 / total) as int32);
				}
			},
		};
	}

	// Without either header a body ends when the connection does, so one cut short looks whole
	// (RFC 9112 §8); it is not kept, or it would stay cut.
	function saysWhereItEnds(headers: HttpHeaders): boolean {
		return getHeader(headers, "content-length") != "" || getHeader(headers, "transfer-encoding") != "";
	}

	// On the pool, because looking up a name and connecting block (std/core/fetch).
	function ask(
		url: string, kept: string, partial: string, revalidate: boolean, request: RequestLines, slot: int32,
	): Answer {
		if (!revalidate) {
			const copy = keptCopy(kept);
			if (copy !== null) { return copy; }
		}
		const response = fetchSync(url, requestOf(request, kept, revalidate, slot));
		if (!response.ok) {
			const copy = keptCopy(kept);
			if (copy !== null) { return copy; }
			// A server that closed without a status did not answer either; a request or a redirect no
			// server can serve fails the same way each time.
			const unanswered = match (response.error.kind) {
				HttpErrorKind.InvalidRequest | HttpErrorKind.TooManyRedirects | HttpErrorKind.BodyTooLarge => false,
				_ => true,
			};
			return { status: 0, unanswered: unanswered, error: response.error.message, bytes: Buffer.alloc(0), added: 0 };
		}
		const status = response.value.status;
		if (status == 304 || status > 499) {
			const copy = keptCopy(kept);
			if (copy !== null) { return copy; }
		}
		if (status < 200 || status > 299) { return answered(status, `HTTP ${status}`, Buffer.alloc(0)); }
		const bytes = response.value.bytes;
		if (kept == "" || !saysWhereItEnds(response.value.headers)) { return answered(status, "", bytes); }
		// Whole or absent: a reader never meets half a file, and no note names other bytes than the
		// file's. One that cannot be kept is still loaded.
		const _old = remove(kept + NOTE);
		if (!writeFileBytes(partial, bytes).ok || !rename(partial, kept).ok) {
			const _part = remove(partial);
			return answered(status, "", bytes);
		}
		const headers = response.value.headers;
		const _noted = writeFile(kept + NOTE, `${getHeader(headers, "etag")}\n${getHeader(headers, "last-modified")}`);
		return answered(status, "", bytes, bytes.length as int64);
	}

	struct Kept {
		name: string;
		bytes: int64;
		used: float64;
	}

	// The bytes kept in `directory` after the longest unused left, when there were more than `maxBytes`.
	// Another program may keep files there too, so they are counted again each time.
	function trim(directory: string, maxBytes: int64): int64 {
		const names = readDirNames(directory);
		if (!names.ok) { return 0; }
		const found: Kept[] = [];
		let total: int64 = 0;
		for (const name of names.value) {
			const path = `${directory}/${name}`;
			if (name.endsWith(PART) && Date.now() / 1000.0 - modifiedTime(path) > PART_LEFT_BEHIND_S) {
				const _left = remove(path);
			}
			if (name.length != NAME_DIGITS) { continue; }
			const note = path + NOTE;
			const bytes = fileSize(path) as int64;
			found.push({ name: path, bytes: bytes, used: modifiedTime(isFile(note) ? note : path) });
			total += bytes;
		}
		if (total <= maxBytes) { return total; }
		found.sort((a: Kept, b: Kept): number => a.used - b.used);
		for (const file of found) {
			if (total <= maxBytes / 2) { break; }
			const _note = remove(file.name + NOTE);
			if (remove(file.name).ok) { total -= file.bytes; }
		}
		return total;
	}

	function forget(directory: string): int32 {
		const names = readDirNames(directory);
		if (!names.ok) { return 0; }
		let gone = 0;
		for (const name of names.value) {
			const file = name.endsWith(NOTE) ? name.substring(0, name.length - NOTE.length) : name;
			if (file.length == NAME_DIGITS && remove(`${directory}/${name}`).ok) { gone++; }
		}
		return gone;
	}

	let keptIn = "";
	let keepAtMost: int64 = 0;
	let keptBytes: int64 = NOT_COUNTED;
	let trimming = false;

	// Counts the files on the first answer of a run and whenever the count passes the limit.
	async function keepWithin(added: int64): Promise<void> {
		if (keptIn == "" || keepAtMost <= 0 || trimming) { return; }
		if (keptBytes != NOT_COUNTED) {
			keptBytes += added;
			if (keptBytes <= keepAtMost) { return; }
		}
		trimming = true;
		const directory = keptIn;
		const maxBytes = keepAtMost;
		keptBytes = await spawn((): int64 => trim(directory, maxBytes));
		trimming = false;
	}

	let running: int32 = 0;
	let asked: int32 = 0;
	let line: HttpFile[] = [];

	// The IO threads Bevy has on eight cores (task_pool_plugin.rs:121-127 @451aa55b1).
	const THREADS_FOR_FILES: int32 = 2;

	// A request holds a thread of the pool until it is answered. The pool has one for each core, which
	// file reads, decodes and the app's own spawn share, so some are left to them; Bevy sends its
	// requests from other threads (io/web.rs:166), which std does not offer.
	const requestsAtOnce: int32 = Math.max(1, Math.min(PREFETCH_IN_FLIGHT, availableParallelism() - THREADS_FOR_FILES));

	// Those a prefetch asked for go last.
	function pump(): void {
		while (running < requestsAtOnce && line.length > 0) {
			const next = line.find((file: HttpFile): boolean => !file.queued) ?? line[0];
			line = line.filter((file: HttpFile): boolean => file !== next);
			next.send();
		}
	}

	class HttpFile extends RemoteFile {
		queued: boolean;
		private url: string;
		private kept: string;
		private revalidate: boolean;
		private request: RequestLines;
		private attempt: int32 = 0;
		private abandoned: boolean = false;
		private slot: int32 = NO_SLOT;

		constructor(url: string, kept: string, queued: boolean, revalidate: boolean, request: RequestLines) {
			super();
			this.url = url;
			this.kept = kept;
			this.queued = queued;
			this.revalidate = revalidate;
			this.request = request;
			this.standInLine();
		}

		hurry(): void {
			this.queued = false;
			pump();
		}

		abandon(): void {
			this.abandoned = true;
			line = line.filter((file: HttpFile): boolean => file !== this);
		}

		// Without the waits between tries, which would hold the caller's thread.
		finish(): void {
			this.abandon();
			let answer = this.askHere();
			for (let i = 0; i < RETRIES && answer.unanswered; i++) {
				answer = this.askHere();
			}
			this.take(answer);
		}

		private askHere(): Answer {
			return ask(this.url, this.kept, this.partial(), this.revalidate, this.request, NO_SLOT);
		}

		arrived(): float32 {
			if (this.slot != NO_SLOT) {
				this.ratio = arriving[this.slot].millionths.load() as float32 / 1000000.0;
			}
			return this.ratio;
		}

		private partial(): string {
			asked++;
			return `${this.kept}.${performance.now()}-${asked}${PART}`;
		}

		private standInLine(): void {
			if (this.abandoned) { return; }
			line.push(this);
			pump();
		}

		async send(): Promise<void> {
			running++;
			const url = this.url;
			const kept = this.kept;
			const revalidate = this.revalidate;
			const request = this.request;
			const partial = this.partial();
			const slot = freeSlots.pop()!;
			arriving[slot].millionths.store(0);
			this.slot = slot;
			const answer = await spawn((): Answer => ask(url, kept, partial, revalidate, request, slot));
			this.slot = NO_SLOT;
			freeSlots.push(slot);
			running--;
			if (this.abandoned) {
				keepWithin(answer.added);
			} else if (answer.unanswered && this.attempt < RETRIES) {
				const wait = RETRY_DELAY_MS * (1 << this.attempt);
				this.attempt++;
				setTimeout((): void => { this.standInLine(); }, wait);
			} else {
				this.take(answer);
			}
			pump();
		}

		private take(answer: Answer): void {
			keepWithin(answer.added);
			this.read = answer.bytes;
			this.error = answer.error;
			this.state = answer.error == "" ? LoadState.Ready : LoadState.Failed;
		}
	}

	// Lets native loads name http:// and https:// URLs. With `directory`, each answer is kept there by
	// its URL's hash and read back without asking the server, on the next run too.
	export function useHttpFiles(directory: string = "", options: HttpFilesOptions = {}): void {
		if (directory != "") { const _made = ensureDir(directory); }
		keptIn = directory;
		keepAtMost = options.maxBytes ?? 0;
		keptBytes = NOT_COUNTED;
		readRemoteFilesWith((url: string, queued: boolean, revalidate: boolean, request: RequestLines): RemoteFile => new HttpFile(
			url, directory == "" ? "" : `${directory}/${sha256(url.asBytes()).toHex()}`, queued, revalidate, request));
	}

	// Removes every kept file (Expo's clearDiskCache); loaded entries keep what they read.
	export async function clearHttpFiles(): Promise<void> {
		const directory = keptIn;
		if (directory == "") { return; }
		const _gone = await spawn((): int32 => forget(directory));
		keptBytes = NOT_COUNTED;
	}
} else when (emcc) {
	import { voidFilesKeep, voidFilesClear, voidFilesClearing } from "./fileLoad.h";

	const LOOK_EVERY_MS: int32 = 5;

	function cleared(): Promise<void> {
		return new Promise<void>((resolve, _reject) => {
			function look(): void {
				if (voidFilesClearing() == 0) { resolve(); } else { setTimeout(look, LOOK_EVERY_MS); }
			}
			look();
		});
	}

	// A page loads http:// and https:// by itself. With `directory`, it also keeps them in a Cache of
	// that name, which outlives the visit, and a file beside the page is kept for when its server does
	// not answer.
	export function useHttpFiles(directory: string = "", options: HttpFilesOptions = {}): void {
		voidFilesKeep(directory, (options.maxBytes ?? 0) as float64);
	}

	export async function clearHttpFiles(): Promise<void> {
		voidFilesClear();
		await cleared();
	}
} else {
	import { clearPageFiles, keepPageFiles } from "./pageStore";

	export function useHttpFiles(directory: string = "", options: HttpFilesOptions = {}): void {
		keepPageFiles(directory, (options.maxBytes ?? 0) as float64);
	}

	export async function clearHttpFiles(): Promise<void> { await clearPageFiles(); }
}
