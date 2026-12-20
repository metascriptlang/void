// Void Loader — files from a server for a native program, which the app turns on by name, so one
// that loads nothing remote links no HTTP and no TLS (Bevy's WebAssetPlugin, io/web.rs:14-60):
//
//     useHttpFiles();                       // or useHttpFiles("cache/files") to keep them on disk
//     const entry = loadImage("https://cdn.example.com/card.webp");
//
// A browser fetches by itself and keeps what its HTTP cache allows, so there both calls do nothing.

when (!emcc && !js) {
	import { Buffer } from "std/core/buffer";
	import { HttpErrorKind, fetchSync } from "std/core/fetch";
	import { ensureDir, readFileBytes, rename, writeFileBytes } from "std/fs";
	import { sha256 } from "std/crypto/sha256";
	import { LoadState } from "./load";
	import { PREFETCH_IN_FLIGHT, RETRIES, RETRY_DELAY_MS, RemoteFile, readRemoteFilesWith } from "./file";

	// Runs what finished on this thread's loop, which a native frame loop does not turn by itself.
	extern function msRunOnce(timeoutMs: int32): boolean from "msRunOnce";

	struct Answer {
		status: int32;
		unanswered: boolean;
		error: string;
		bytes: Buffer;
	}

	// On the pool, because looking up a name and connecting block (std/core/fetch).
	function ask(url: string, kept: string, partial: string, revalidate: boolean): Answer {
		if (kept != "" && !revalidate) {
			const found = readFileBytes(kept);
			if (found.ok) { return { status: 200, unanswered: false, error: "", bytes: found.value }; }
		}
		const response = fetchSync(url);
		if (!response.ok) {
			// A server that closed without a status did not answer either; a request or a redirect no
			// server can serve fails the same way each time.
			const unanswered = match (response.error.kind) {
				HttpErrorKind.InvalidRequest | HttpErrorKind.TooManyRedirects | HttpErrorKind.BodyTooLarge => false,
				_ => true,
			};
			return { status: 0, unanswered: unanswered, error: response.error.message, bytes: Buffer.alloc(0) };
		}
		const status = response.value.status;
		if (status < 200 || status > 299) {
			return { status: status, unanswered: false, error: `HTTP ${status}`, bytes: Buffer.alloc(0) };
		}
		if (kept != "") {
			// Whole or absent: a reader never meets half a file. One that cannot be kept is still loaded.
			if (writeFileBytes(partial, response.value.bytes).ok) { const _kept = rename(partial, kept); }
		}
		return { status: status, unanswered: false, error: "", bytes: response.value.bytes };
	}

	let running: int32 = 0;
	let asked: int32 = 0;

	class HttpFile extends RemoteFile {
		private url: string;
		private kept: string;
		private queued: boolean;
		private revalidate: boolean;
		private attempt: int32 = 0;
		private startAt: float64 = 0.0;
		private asking: boolean = false;
		private abandoned: boolean = false;

		constructor(url: string, kept: string, queued: boolean, revalidate: boolean) {
			super();
			this.url = url;
			this.kept = kept;
			this.queued = queued;
			this.revalidate = revalidate;
			this.begin();
		}

		poll(): void {
			const _ran = msRunOnce(0);
			this.begin();
		}

		hurry(): void {
			this.queued = false;
			this.begin();
		}

		abandon(): void { this.abandoned = true; }

		private begin(): void {
			if (this.asking || this.abandoned || this.state != LoadState.Pending) { return; }
			if (this.queued && running >= PREFETCH_IN_FLIGHT) { return; }
			if (performance.now() < this.startAt) { return; }
			this.asking = true;
			running++;
			this.await();
		}

		private async await(): Promise<void> {
			const url = this.url;
			const kept = this.kept;
			const revalidate = this.revalidate;
			asked++;
			const partial = `${kept}.${performance.now()}-${asked}.part`;
			const answer = await spawn((): Answer => ask(url, kept, partial, revalidate));
			running--;
			this.asking = false;
			if (answer.error == "") {
				this.read = answer.bytes;
				this.state = LoadState.Ready;
			} else if (answer.unanswered && this.attempt < RETRIES) {
				this.startAt = performance.now() + (RETRY_DELAY_MS as float64) * 2 ** this.attempt;
				this.attempt++;
			} else {
				this.error = answer.error;
				this.state = LoadState.Failed;
			}
		}
	}

	// Lets native loads name http:// and https:// URLs. With `directory`, each answer is kept there by
	// its URL's hash and read back on the next run without asking the server (Bevy's web_asset_cache),
	// until its URL is evicted; so keep files whose name changes with their content.
	export function useHttpFiles(directory: string = ""): void {
		if (directory != "") { const _made = ensureDir(directory); }
		readRemoteFilesWith((url: string, queued: boolean, revalidate: boolean): RemoteFile => new HttpFile(
			url, directory == "" ? "" : `${directory}/${sha256(url.asBytes()).toHex()}`, queued, revalidate));
	}
} else {
	export function useHttpFiles(directory: string = ""): void {}
}
