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
	holders: int32 = 0;

	constructor(url: string) {
		this.url = url;
	}
}

// Chrome's connections per host on HTTP/1.1: more prefetches in flight only queue in the browser,
// ahead of a load the frame asks for.
export const PREFETCH_IN_FLIGHT: int32 = 6;

const entries = new Map<string, ImageEntry>();
// Listeners live beside the entries, not in them, so an entry reaches no closure and a texture's
// realloc may capture it (an Owned closure refuses a capture that could close a cycle).
struct Awaiting {
	entry: ImageEntry;
	listener: () => void;
}

const awaited: Awaiting[] = [];

when (emcc) {
	import {
		voidImageLoadStart, voidImageLoadPromote, voidImageLoadState, voidImageLoadHttpStatus, voidImageLoadForget,
	} from "./imageLoad.h";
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

	function forget(entry: ImageEntry): void {
		voidImageLoadForget(entry.externalImage);
		entry.externalImage = 0;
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

	function forget(entry: ImageEntry): void {
		entry.pixels = [];
	}
}

function entryOf(url: string, queued: boolean): ImageEntry {
	const found = entries.get(url);
	if (found !== null) { return found; }
	const entry = new ImageEntry(url);
	entries.set(url, entry);
	startLoad(entry, queued);
	return entry;
}

function holdNew(entry: ImageEntry): ImageEntry {
	entry.holders++;
	return entry;
}

// One more hold on a live entry, for a holder that takes it from another (a texture from it).
export function holdImage(this entry: ImageEntry): ImageEntry {
	if (entry.holders == 0) { stopOnReleased(entry, "holdImage"); }
	entry.holders++;
	return entry;
}

// The entry for `url`, held once more, starting its load the first time; a URL a prefetch still
// holds back starts now. Each call is paired with a releaseImage.
export function loadImage(url: string): ImageEntry {
	const entry = holdNew(entryOf(url, false));
	promote(entry);
	return entry;
}

// Starts loading each URL not yet asked for, at most PREFETCH_IN_FLIGHT at a time, and holds each
// entry once for the caller, so a later loadImage of one of them returns the same entry without a
// second fetch until the caller releases what it prefetched.
export function prefetchImages(urls: readonly string[]): ImageEntry[] {
	const held: ImageEntry[] = [];
	for (const url of urls) { held.push(holdNew(entryOf(url, true))); }
	return held;
}

function stopOnReleased(entry: ImageEntry, call: string): never {
	console.log(`${call} on the entry of ${entry.url}, which its last holder released`);
	unreachable;
}

// Lets go of one hold. The last one takes the entry out of the URL map and frees its image (the
// browser's bitmap, or the decoded pixels), abandoning a load still in flight, as Bevy drops an
// asset with its last strong handle (server/info.rs:758-800); a later loadImage loads it again.
export function releaseImage(this entry: ImageEntry): void {
	if (entry.holders == 0) { stopOnReleased(entry, "releaseImage"); }
	entry.holders--;
	if (entry.holders > 0) { return; }
	entries.delete(entry.url);
	forget(entry);
}

// Runs `listener` now when the entry is ready or failed, else once when it settles, as Heaps'
// Texture.waitLoad (h3d/mat/Texture.hx:213-224). A release of the last hold drops it unrun.
export function whenSettled(this entry: ImageEntry, listener: () => void): void {
	if (entry.loadState() != ImageLoadState.Pending) {
		listener();
		return;
	}
	awaited.push({ entry: entry, listener: listener });
}

// Settles every entry a listener waits on and runs the listeners of those that settled, in the
// order they were added. Whoever owns the frame calls it once per frame, as Bevy's AssetPlugin
// owns the system that drains its load events. Answers how many listeners still wait, so a frame
// loop that idles knows it must keep ticking.
export function settleImageLoads(): int32 {
	const ready: Awaiting[] = [];
	let kept = 0;
	for (let i = 0; i < (awaited.length as int32); i++) {
		const waiting = awaited[i];
		if (waiting.entry.holders == 0) { continue; }
		if (waiting.entry.loadState() == ImageLoadState.Pending) {
			awaited[kept] = waiting;
			kept++;
		} else {
			ready.push(waiting);
		}
	}
	awaited.shrink(kept);
	for (const waiting of ready) {
		if (waiting.entry.holders > 0) { waiting.listener(); }
	}
	return awaited.length as int32;
}

// Godot's load_threaded_get_status: a pending entry is checked when read.
export function loadState(this entry: ImageEntry): ImageLoadState {
	if (entry.holders == 0) { stopOnReleased(entry, "loadState"); }
	if (entry.state == ImageLoadState.Pending) { settle(entry); }
	return entry.state;
}
