import { Buffer } from "std/core/buffer";
import { readFileBytes } from "std/fs";
import { LoadState } from "../load";
import { percentDecoded } from "./percent";
import { RequestLines, requestLines } from "./request";

export type FileReader = Sendable<(path: string) => Result<Buffer, string>>;

function localBytes(path: string): Result<Buffer, string> {
	const read = readFileBytes(path);
	return read.ok ? Result.ok(read.value) : Result.err(read.error.message);
}

export function localPath(url: string): string {
	return url.startsWith("file://") ? percentDecoded(url.substring(7)) : url;
}

// A request a native HTTP source answers on its own time (http.ms).
export class RemoteFile {
	state: LoadState = LoadState.Pending;
	error: string = "";
	read: Buffer = Buffer.alloc(0);
	ratio: float32 = 0.0;

	// The part of the file read so far, of 1, where its length is known.
	arrived(): float32 { return this.ratio; }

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

function readLocal(path: string, read: FileReader): LocalRead {
	const found = read(path);
	return found.ok ? { error: "", bytes: found.value } : { error: found.error, bytes: Buffer.alloc(0) };
}

// A file on this machine, read on the pool so a large one does not stop the frame that asks for
// it (Bevy's FileAssetReader runs on its IO pool, as http.ms reads a kept file here).
export class LocalFile extends RemoteFile {
	private path: string;
	private shipped: boolean;
	private abandoned: boolean = false;

	constructor(path: string, shipped: boolean = false, now: boolean = false) {
		super();
		this.path = path;
		this.shipped = shipped;
		if (now) { this.finish(); } else { this.readOnPool(path, readerOf(shipped)); }
	}

	abandon(): void { this.abandoned = true; }

	finish(): void {
		this.abandon();
		this.take(readLocal(this.path, readerOf(this.shipped)));
	}

	private async readOnPool(path: string, reader: FileReader): Promise<void> {
		const done = await spawn((): LocalRead => readLocal(path, reader));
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

let openRemote: ((url: string, queued: boolean, revalidate: boolean, request: RequestLines) => RemoteFile) | null = null;

export function readRemoteFilesWith(open: (url: string, queued: boolean, revalidate: boolean, request: RequestLines) => RemoteFile): void {
	openRemote = open;
}

// Null when the app turned no source of remote files on.
export function openRemoteFile(
	url: string, queued: boolean, revalidate: boolean,
): RemoteFile | null {
	const open = openRemote;
	return open === null ? null : open(url, queued, revalidate, requestLines(url));
}

let shippedReader: FileReader | null = null;

// Reads the files an Android app ships, which stay inside its APK with no path: an Ion app passes
// Ion's readResource, which reads them through AAssetManager, as Dioxus asset-resolver
// native.rs:236 and Bevy io/android.rs:10-19 do.
export function readShippedFilesWith(read: FileReader): void {
	shippedReader = read;
}

// Null when the app named no reader.
export function openShippedFile(name: string, now: boolean = false): RemoteFile | null {
	return shippedReader === null ? null : new LocalFile(name, true, now);
}

function readerOf(shipped: boolean): FileReader { return shipped ? shippedReader! : localBytes; }
