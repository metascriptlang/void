// Void Asset — images decoded from loaded files (loader/file.ms): one entry per URL. In a browser
// the page decodes (three.js ImageBitmapLoader) and the entry names an external image for
// GPUQueue.copyExternalImageToTexture; natively the entry holds the decoded pixels.

import { LoadEntry, LoadState, LoadTable } from "../loader/load";
import { FileEntry, loadFile, prefetchFile, releaseFile } from "../loader/file";
import { ImageError } from "./imageTypes";

// Flutter's ImageCache default (image_cache.dart:19).
const IDLE_IMAGE_BYTES: int64 = 104857600;

when (emcc) {
	import { voidImageDecode, voidImageDecodeState, voidImageDrop } from "./imageLoad.h";
	import { voidExternalImageWidth, voidExternalImageHeight } from "../webgpu/externalImage.h";
} else {
	import { decodeImage } from "./image";
}

export class ImageEntry extends LoadEntry {
	width: int32 = 0;
	height: int32 = 0;
	externalImage: int32 = 0;
	pixels: uint32[] = [];
	private file: FileEntry | null = null;

	constructor(url: string) { super(url); }

	start(queued: boolean): void {
		const file = queued ? prefetchFile(this.url) : loadFile(this.url);
		this.file = file;
		when (emcc) { this.externalImage = voidImageDecode(file.source); } else { this.settle(); }
	}

	settle(): void {
		const file = this.file;
		if (file === null) { return; }
		const arrived = file.loadState();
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
				const decoded = decodeImage(file.bytes());
				if (decoded.ok) {
					this.pixels = decoded.value.pixels;
					this.width = decoded.value.width;
					this.height = decoded.value.height;
					this.state = LoadState.Ready;
				} else {
					this.error = decoded.error == ImageError.UnknownFormat ? "not a PNG, JPEG or WebP" : "undecodable";
					this.state = LoadState.Failed;
				}
			}
		}
		this.letGoOfFile();
	}

	hurry(): void {
		const file = this.file;
		if (file !== null && file.loadState() == LoadState.Pending) { file.hurry(); }
	}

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

const images = new LoadTable<ImageEntry>(IDLE_IMAGE_BYTES);

function held(url: string, queued: boolean): ImageEntry {
	const found = images.hold(url);
	if (found !== null) { return found; }
	const entry = new ImageEntry(url);
	entry.start(queued);
	return images.add(entry);
}

// The entry for `url`, held once more, starting its load the first time; a URL a prefetch still
// holds back starts now. Each call is paired with a releaseImage.
export function loadImage(url: string): ImageEntry {
	const entry = held(url, false);
	if (entry.state == LoadState.Pending) { entry.hurry(); }
	return entry;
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

// How many bytes of decoded images nobody holds stay for a later load; 0 frees each with its last
// release (Flutter ImageCache.maximumSizeBytes).
export function limitIdleImages(bytes: int64): void {
	images.limitIdle(bytes);
}
