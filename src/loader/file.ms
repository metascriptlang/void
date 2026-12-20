// Void Loader — a file's bytes by URL. In a browser the page fetches and keeps them, so an image
// decodes there without crossing into wasm; natively the URL is a path, read when asked.

import { Buffer } from "std/core/buffer";
import { LoadEntry, LoadState, LoadTable } from "./load";

// Chrome's connections per host on HTTP/1.1: more prefetches in flight only queue in the browser,
// ahead of a load the frame asks for.
export const PREFETCH_IN_FLIGHT: int32 = 6;

when (emcc) {
	import {
		voidFileStart, voidFileHurry, voidFileState, voidFileHttpStatus, voidFileSize, voidFileCopy, voidFileDrop,
	} from "./fileLoad.h";

	export class FileEntry extends LoadEntry {
		// Names the file in the page's Module.voidFiles.
		source: int32;

		constructor(url: string, queued: boolean) {
			super(url);
			this.source = voidFileStart(url, queued ? 1 : 0, PREFETCH_IN_FLIGHT);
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
	extern class PageBytes {}

	extern class PageResponse {
		ok: boolean;
		status: int32;
		extern arrayBuffer(): Promise<PageBytes>;
	}

	extern class PageAbort {
		extern abort(): void;
	}

	extern function pageAbort(): PageAbort from "new AbortController()";
	extern function pageBytes(body: PageBytes): Uint8Array from "new Uint8Array(#)";
	extern function pageFetch(url: string, abort: PageAbort): Promise<PageResponse>
		from "fetch(#, { mode: 'cors', credentials: 'same-origin', signal: #.signal })";

	let running: int32 = 0;
	let waiting: FileEntry[] = [];

	async function run(entry: FileEntry): Promise<void> {
		running++;
		try {
			const response = await pageFetch(entry.url, entry.abort);
			if (response.ok) {
				const body = pageBytes(await response.arrayBuffer());
				const read = Buffer.alloc(body.length);
				read.set(body);
				entry.read = read;
				entry.state = LoadState.Ready;
			} else {
				entry.error = `HTTP ${response.status}`;
				entry.state = LoadState.Failed;
			}
		} catch (e) {
			entry.error = "network or CORS failure";
			entry.state = LoadState.Failed;
		}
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

	export class FileEntry extends LoadEntry {
		read: Buffer = Buffer.alloc(0);
		abort: PageAbort = pageAbort();

		constructor(url: string, queued: boolean) {
			super(url);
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
			this.abort.abort();
			this.read = Buffer.alloc(0);
		}

		bytes(): Buffer { return this.read; }
	}
} else {
	import { readFileBytes } from "std/fs";

	export class FileEntry extends LoadEntry {
		private read: Buffer = Buffer.alloc(0);

		constructor(url: string, queued: boolean) {
			super(url);
			const read = readFileBytes(url);
			if (read.ok) {
				this.read = read.value;
				this.state = LoadState.Ready;
			} else {
				this.error = read.error.message;
				this.state = LoadState.Failed;
			}
		}

		drop(): void { this.read = Buffer.alloc(0); }

		bytes(): Buffer { return this.read; }
	}
}

// Nothing unheld is kept: a browser has its HTTP cache and a path has its disk.
const files = new LoadTable<FileEntry>(0);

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
