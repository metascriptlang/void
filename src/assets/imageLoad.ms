// Void Asset — images loaded by URL: one entry per URL, returned at once and filled when the
// image arrives (Bevy AssetServer::load, server/mod.rs:315; three.js Cache.js).
// On the web the browser fetches and decodes (three.js ImageBitmapLoader), and the entry names
// an external image for GPUQueue.copyExternalImageToTexture. Natively the URL is a file path,
// read and decoded when asked, so the entry is ready or failed at once.

import { ImageError } from "./imageTypes";

export enum ImageLoadState {
	Pending,
	Ready,
	Failed,
}

export class ImageEntry {
	url: string;
	state: ImageLoadState = ImageLoadState.Pending;
	width: int32 = 0;
	height: int32 = 0;
	error: string = "";
	externalImage: int32 = 0;
	pixels: uint32[] = [];

	constructor(url: string) {
		this.url = url;
	}
}

// Chrome's connections per host on HTTP/1.1: more prefetches in flight only queue in the browser,
// ahead of a load the frame asks for.
export const PREFETCH_IN_FLIGHT: int32 = 6;

const entries = new Map<string, ImageEntry>();

when (emcc) {
	import { voidImageLoadStart, voidImageLoadPromote, voidImageLoadState, voidImageLoadHttpStatus } from "./imageLoad.h";
	import { voidExternalImageWidth, voidExternalImageHeight } from "../webgpu/externalImage.h";

	function startLoad(entry: ImageEntry, queued: boolean): void {
		entry.externalImage = voidImageLoadStart(entry.url, queued ? 1 : 0, PREFETCH_IN_FLIGHT);
	}

	function promote(entry: ImageEntry): void {
		if (entry.state == ImageLoadState.Pending) { voidImageLoadPromote(entry.externalImage); }
	}

	function settle(entry: ImageEntry): void {
		const state = voidImageLoadState(entry.externalImage);
		if (state == 1) {
			entry.width = voidExternalImageWidth(entry.externalImage);
			entry.height = voidExternalImageHeight(entry.externalImage);
			entry.state = ImageLoadState.Ready;
		} else if (state == 2) {
			const status = voidImageLoadHttpStatus(entry.externalImage);
			entry.error = status > 0 ? `HTTP ${status}` : status == 0 ? "network or CORS failure" : "the browser cannot decode it";
			entry.state = ImageLoadState.Failed;
		}
	}
} else {
	import { readFileBytes } from "std/fs";
	import { decodeImage } from "./image";

	function startLoad(entry: ImageEntry, queued: boolean): void {
		const read = readFileBytes(entry.url);
		if (!read.ok) {
			entry.error = read.error.message;
			entry.state = ImageLoadState.Failed;
			return;
		}
		const decoded = decodeImage(read.value);
		if (!decoded.ok) {
			entry.error = decoded.error == ImageError.UnknownFormat ? "not a PNG, JPEG or WebP" : "undecodable";
			entry.state = ImageLoadState.Failed;
			return;
		}
		entry.pixels = decoded.value.pixels;
		entry.width = decoded.value.width;
		entry.height = decoded.value.height;
		entry.state = ImageLoadState.Ready;
	}

	function promote(entry: ImageEntry): void {}

	function settle(entry: ImageEntry): void {}
}

function entryOf(url: string, queued: boolean): ImageEntry {
	const found = entries.get(url);
	if (found !== null) { return found; }
	const entry = new ImageEntry(url);
	entries.set(url, entry);
	startLoad(entry, queued);
	return entry;
}

// The entry for `url`, starting its load the first time; a URL a prefetch still holds back
// starts now.
export function loadImage(url: string): ImageEntry {
	const entry = entryOf(url, false);
	promote(entry);
	return entry;
}

// Starts loading each URL not yet asked for, at most PREFETCH_IN_FLIGHT at a time, so a later
// loadImage of one of them returns the same entry without a second fetch.
export function prefetchImages(urls: readonly string[]): void {
	for (const url of urls) { entryOf(url, true); }
}

// Godot's load_threaded_get_status: a pending entry is checked when read.
export function loadState(this entry: ImageEntry): ImageLoadState {
	if (entry.state == ImageLoadState.Pending) { settle(entry); }
	return entry.state;
}
