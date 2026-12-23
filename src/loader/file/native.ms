import { Buffer } from "std/core/buffer";
import { readFileBytes } from "std/fs";
import { LoadState } from "../load";
import { percentDecoded } from "./percent";
import { RequestLines, requestLines } from "./request";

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
export class LocalFile extends RemoteFile {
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

let shippedReader: ((name: string) => Result<Buffer, string>) | null = null;

// Reads the files an Android app ships, which stay inside its APK with no path: an Ion app passes
// Ion's readResource, which reads them through AAssetManager, as Dioxus asset-resolver
// native.rs:236 and Bevy io/android.rs:10-19 do. It runs on the thread that loads, since
// readResource reports its status through one global.
export function readShippedFilesWith(read: (name: string) => Result<Buffer, string>): void {
	shippedReader = read;
}

export function readShippedFile(name: string): Result<Buffer, string> {
	const read = shippedReader;
	const missing = "a file of the APK needs readShippedFilesWith, such as Ion's readResource";
	return read === null ? Result.err(missing) : read(name);
}
