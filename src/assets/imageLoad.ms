// Void Asset — images decoded from loaded files (loader/file.ms): one entry per URL. In a browser
// the page decodes (three.js ImageBitmapLoader) and the entry names an external image for
// GPUQueue.copyExternalImageToTexture; natively the pool decodes, as Bevy's load task does
// (server/mod.rs:418 @451aa55b1), and the entry holds the pixels. An image inside
// a larger file is an entry of its own, named by the file's URL and a label (Bevy's AssetPath).

import { LoadEntry, LoadState, LoadTable } from "../loader/load";
import { FileEntry, evictFile, loadFile, prefetchFile, releaseFile } from "../loader/file";
import { ImageError, MAX_IMAGE_SIDE, Pixels } from "./imageTypes";

// Flutter's ImageCache default (image_cache.dart:19).
const IDLE_IMAGE_BYTES: int64 = 104857600;
const WHOLE_FILE: int32 = -1;

when (emcc) {
	import { voidImageDecode, voidImageDecodeState, voidImageDrop } from "./imageLoad.h";
	import { voidExternalImageWidth, voidExternalImageHeight } from "../webgpu/externalImage.h";
} else {
	import { decodeImage } from "./image";

	function copyOf(bytes: Readonly<Span<uint8>>, start: int32, length: int32): uint8[] {
		return length == WHOLE_FILE ? bytes.slice() : bytes.slice(start, start + length);
	}
}

function refusal(error: ImageError): string {
	return match (error) {
		ImageError.UnknownFormat => "not a PNG, JPEG or WebP",
		ImageError.TooLarge => `longer than ${MAX_IMAGE_SIDE} pixels a side`,
		_ => "undecodable",
	};
}

export class ImageEntry extends LoadEntry {
	width: int32 = 0;
	height: int32 = 0;
	externalImage: int32 = 0;
	pixels: uint32[] = [];
	private file: FileEntry | null = null;
	private offset: int32 = 0;
	private length: int32 = WHOLE_FILE;
	private decoding: boolean = false;
	private decoded: Result<Pixels, ImageError> | null = null;

	constructor(url: string) { super(url); }

	// Takes over the caller's hold on `file`. `mime` "" leaves the type to the response's header.
	decodeFrom(file: FileEntry, offset: int32 = 0, length: int32 = WHOLE_FILE, mime: string = ""): void {
		this.file = file;
		this.offset = offset;
		this.length = length;
		when (emcc) {
			this.externalImage = voidImageDecode(file.source, offset, length, mime);
		} else {
			this.settle();
		}
	}

	settle(): void {
		if (this.decoding) { this.takeDecoded(); return; }
		const file = this.file;
		if (file === null) { return; }
		const arrived = file.stateNow();
		if (arrived == LoadState.Pending) { return; }
		if (arrived == LoadState.Failed) {
			this.error = file.error;
			this.state = LoadState.Failed;
		} else {
			when (emcc) {
				const decoded = voidImageDecodeState(this.externalImage);
				if (decoded == 0) { return; }
				if (decoded == 1) {
					this.width = voidExternalImageWidth(this.externalImage);
					this.height = voidExternalImageHeight(this.externalImage);
					this.state = LoadState.Ready;
				} else {
					this.error = "the browser cannot decode it";
					this.state = LoadState.Failed;
				}
			} else {
				this.decodeOnPool(copyOf(file.bytes(), this.offset, this.length));
			}
		}
		this.letGoOfFile();
	}

	// The task has a copy of its own, since the file's other holders share its bytes.
	private async decodeOnPool(own: uint8[]): Promise<void> {
		when (!emcc) {
			this.decoding = true;
			this.decoded = await spawn((): Result<Pixels, ImageError> => decodeImage(own));
		}
	}

	private takeDecoded(): void {
		const decoded = this.decoded;
		if (decoded === null) { return; }
		this.decoding = false;
		this.decoded = null;
		if (decoded.ok) {
			this.pixels = decoded.value.pixels;
			this.width = decoded.value.width;
			this.height = decoded.value.height;
			this.state = LoadState.Ready;
		} else {
			this.error = refusal(decoded.error);
			this.state = LoadState.Failed;
		}
	}

	hurry(): void {
		const file = this.file;
		if (file !== null && file.stateNow() == LoadState.Pending) { file.hurry(); }
	}

	pendingProgress(): float32 { return this.decoding ? 1.0 : this.file?.progressNow() ?? 0.0; }

	letGo(): void { images.release(this); }

	byteSize(): int64 { return (this.width as int64) * (this.height as int64) * 4; }

	drop(): void {
		when (emcc) { voidImageDrop(this.externalImage); }
		this.externalImage = 0;
		this.pixels = [];
		this.letGoOfFile();
	}

	private letGoOfFile(): void {
		const file = this.file;
		if (file === null) { return; }
		this.file = null;
		releaseFile(file);
	}
}

const images = new LoadTable<ImageEntry>(IDLE_IMAGE_BYTES, evictFile);

function held(url: string, queued: boolean): ImageEntry {
	const found = images.hold(url);
	if (found !== null) { return found; }
	const entry = new ImageEntry(url);
	entry.decodeFrom(queued ? prefetchFile(url) : loadFile(url));
	return images.add(entry);
}

// The entry for `url`, held once more, starting its load the first time; a URL a prefetch still
// holds back starts now. Each call is paired with a releaseImage.
export function loadImage(url: string): ImageEntry {
	const entry = held(url, false);
	if (entry.state == LoadState.Pending) { entry.hurry(); }
	return entry;
}

// The entry for the image at `offset` in `file`, held once more. The caller holds `file`.
export function loadImageIn(
	file: FileEntry, url: string, offset: int32, length: int32, mime: string,
): ImageEntry {
	const found = images.hold(url);
	if (found !== null) { return found; }
	const entry = new ImageEntry(url);
	entry.decodeFrom(loadFile(file.url), offset, length, mime);
	return images.add(entry);
}

// Starts loading each URL not yet asked for, at most PREFETCH_IN_FLIGHT at a time, and holds each
// entry once for the caller until it releases what it prefetched.
export function prefetchImages(urls: readonly string[]): ImageEntry[] {
	const entries: ImageEntry[] = [];
	for (const url of urls) { entries.push(held(url, true)); }
	return entries;
}

// One more hold on a live entry, for a holder that takes it from another (a texture from it).
export function holdImage(this entry: ImageEntry): ImageEntry {
	return images.holdAgain(entry);
}

export function releaseImage(this entry: ImageEntry): void {
	images.release(entry);
}

when (hcr || voidLiveAssets) {
	import { keepLive } from "../loader/live";

	// An image inside a document has no file of its own; its document reloads it.
	keepLive<ImageEntry>(images, (entry: ImageEntry): string[] => [entry.url],
		(entry: ImageEntry): ImageEntry => {
			const fresh = new ImageEntry(entry.url);
			fresh.holders = 1;
			fresh.decodeFrom(loadFile(entry.url));
			return fresh;
		},
		(entry: ImageEntry, fresh: ImageEntry): void => {
			const external = entry.externalImage;
			entry.externalImage = fresh.externalImage;
			fresh.externalImage = external;
			entry.pixels = fresh.pixels;
			entry.width = fresh.width;
			entry.height = fresh.height;
		});
}

// The loaded images by URL: peek, evict, limitIdle (100 MiB of unheld ones at first), clearIdle.
export function imageCache(): LoadTable<ImageEntry> { return images; }
