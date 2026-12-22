// Void Asset — images decoded from loaded files (loader/file.ms): one entry per URL. In a browser
// the page decodes (three.js ImageBitmapLoader) and the entry names an external image for
// GPUQueue.copyExternalImageToTexture; natively the pool decodes, as Bevy's load task does
// (server/mod.rs:418 @451aa55b1), and the entry holds the pixels until the GPU has them. A KTX2 file gives GPU blocks
// instead, and a Radiance .hdr or, after useExr() (exr.ms), an OpenEXR .exr gives half floats, on every
// target. An image inside
// a larger file is an entry of its own, named by the file's URL and a label (Bevy's AssetPath).

import { LoadEntry, LoadState, LoadTable, whenSettled } from "../loader/load";
import { FileEntry, evictFile, loadFile, prefetchFile, releaseFile } from "../loader/file";
import {
	FLOAT_TEXEL_BYTES, FloatPixels, ImageError, MAX_IMAGE_SIDE, Pixels, isExr, isHdr, isKtx2,
} from "./imageTypes";
import { BlockImage, Ktx2Codecs, describe, ktx2Codecs, readKtx2 } from "./ktx2";
import { decodeHdr } from "./hdr";
import { ExrDecoder, exrDecoder } from "./exrDecoder";
import { shrunk, shrunkHalves, within } from "./shrink";

// Flutter's ImageCache default (image_cache.dart:19).
const IDLE_IMAGE_BYTES: int64 = 104857600;
const WHOLE_FILE: int32 = -1;

// The largest an image is wanted, in pixels: a longer one is decoded to a smaller copy of its shape,
// and a smaller one stays as it is (Expo ImageLoadOptions, Image.types.ts:930-939 @cb88164). A KTX2
// file is drawn as it is, and an entry of the whole image, loaded or on its way, serves every size.
export interface ImageLoadOptions {
	maxWidth?: int32;
	maxHeight?: int32;
}

when (emcc) {
	import { voidImageBlocksSize, voidImageBlocksTake, voidImageDecode, voidImageDecodeState, voidImageDrop } from "./imageLoad.h";
	import { voidExternalImageWidth, voidExternalImageHeight } from "../webgpu/externalImage.h";
} else {
	import { decodeImage } from "./image";

	function copyOf(bytes: Readonly<Span<uint8>>, start: int32, length: int32): uint8[] {
		return length == WHOLE_FILE ? bytes.slice() : bytes.slice(start, start + length);
	}

	function decodedOf(file: Readonly<Span<uint8>>, asked: Readonly<DecodeAsked>): Result<DecodedImage, string> {
		if (isKtx2(file) || isHdr(file) || isExr(file)) { return keptOf(file, asked); }
		const decoded = decodeImage(file);
		if (!decoded.ok) { return Result.err(refusal(decoded.error)); }
		const whole = decoded.value;
		const size = within(whole.width, whole.height, asked.maxWidth, asked.maxHeight);
		if (size.width == whole.width && size.height == whole.height) { return Result.ok({ pixels: whole, blocks: null, floats: null }); }
		const pixels = shrunk(whole.pixels, whole.width, whole.height, size.width, size.height);
		return Result.ok({ pixels: { pixels: pixels, width: size.width, height: size.height }, blocks: null, floats: null });
	}
}

struct DecodedImage {
	pixels: Pixels;
	blocks: BlockImage | null;
	floats: FloatPixels | null;
}

function blocksOf(file: Readonly<Span<uint8>>, codecs: Readonly<Ktx2Codecs> | null): Result<DecodedImage, string> {
	const read = readKtx2(file, codecs);
	if (!read.ok) { return Result.err(read.error.describe()); }
	return Result.ok({ pixels: { pixels: [], width: 0, height: 0 }, blocks: read.value, floats: null });
}

// What a decode needs besides the file, read before it goes to the pool.
struct DecodeAsked {
	maxWidth: int32;
	maxHeight: int32;
	exr: ExrDecoder | null;
	ktx2: Ktx2Codecs | null;
}

const EXR_CAUSE = "call useExr() from src/assets/exr before loading an OpenEXR picture";

function floatsOf(file: Readonly<Span<uint8>>, exr: ExrDecoder | null): Result<FloatPixels, string> {
	if (isHdr(file)) { return decodeHdr(file); }
	return exr !== null ? exr(file) : Result.err(EXR_CAUSE);
}

// A file no browser decodes, whose bytes the page hands over as they are.
function keptOf(file: Readonly<Span<uint8>>, asked: Readonly<DecodeAsked>): Result<DecodedImage, string> {
	if (isKtx2(file)) { return blocksOf(file, asked.ktx2); }
	const whole = floatsOf(file, asked.exr);
	if (!whole.ok) { return Result.err(whole.error); }
	const size = within(whole.value.width, whole.value.height, asked.maxWidth, asked.maxHeight);
	const same = size.width == whole.value.width && size.height == whole.value.height;
	const halves = same ? whole.value.halves
		: shrunkHalves(whole.value.halves, whole.value.width, whole.value.height, size.width, size.height);
	return Result.ok({
		pixels: { pixels: [], width: 0, height: 0 }, blocks: null,
		floats: { halves: halves, width: size.width, height: size.height },
	});
}

function refusal(error: ImageError): string {
	return match (error) {
		ImageError.UnknownFormat => "not a PNG, JPEG, WebP, KTX2, Radiance or OpenEXR picture",
		ImageError.TooLarge => `longer than ${MAX_IMAGE_SIDE} pixels a side`,
		_ => "undecodable",
	};
}

export class ImageEntry extends LoadEntry {
	width: int32 = 0;
	height: int32 = 0;
	externalImage: int32 = 0;
	pixels: uint32[] = [];
	blocks: BlockImage | null = null;
	private blockBytes: int64 = 0;
	// Set for a picture of floats, and still set, without its halves, once the GPU has them.
	floats: FloatPixels | null = null;
	// The file it is read from, which entries of other sizes share.
	fileUrl: string;
	private maxWidth: int32;
	private maxHeight: int32;
	private file: FileEntry | null = null;
	private sourceUrl: string = "";
	private offset: int32 = 0;
	private length: int32 = WHOLE_FILE;
	private mime: string = "";
	// True while loadAgain is on its way; the entry stays Ready.
	returning: boolean = false;
	private decoding: boolean = false;
	private decoded: Result<DecodedImage, string> | null = null;

	constructor(url: string, options: ImageLoadOptions = {}) {
		super(sizedName(url, options));
		this.fileUrl = url;
		this.maxWidth = options.maxWidth ?? 0;
		this.maxHeight = options.maxHeight ?? 0;
	}

	// An entry of the same file and size, not loaded yet.
	again(): ImageEntry { return new ImageEntry(this.fileUrl, { maxWidth: this.maxWidth, maxHeight: this.maxHeight }); }

	// Takes over the caller's hold on `file`. `mime` "" leaves the type to the response's header.
	decodeFrom(file: FileEntry, offset: int32 = 0, length: int32 = WHOLE_FILE, mime: string = ""): void {
		this.file = file;
		this.sourceUrl = file.url;
		this.offset = offset;
		this.length = length;
		this.mime = mime;
		when (emcc) {
			this.externalImage = voidImageDecode(file.source, offset, length, mime, this.maxWidth, this.maxHeight);
		} else {
			this.settle();
		}
	}

	settle(): void {
		if (this.decoding) { this.takeDecoded(); return; }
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
				} else if (decoded == 3) {
					const read: uint8[] = new Array<uint8>(voidImageBlocksSize(this.externalImage));
					voidImageBlocksTake(this.externalImage, read[0]);
					this.take(keptOf(read, this.asked()));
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

	private asked(): DecodeAsked { return { maxWidth: this.maxWidth, maxHeight: this.maxHeight, exr: exrDecoder(), ktx2: ktx2Codecs() }; }

	// The task has a copy of its own, since the file's other holders share its bytes.
	private async decodeOnPool(own: uint8[]): Promise<void> {
		when (!emcc) {
			this.decoding = true;
			const asked = this.asked();
			this.decoded = await spawn((): Result<DecodedImage, string> => decodedOf(own, asked));
		}
	}

	private takeDecoded(): void {
		const decoded = this.decoded;
		if (decoded === null) { return; }
		this.decoding = false;
		this.decoded = null;
		this.take(decoded);
	}

	private take(decoded: Result<DecodedImage, string>): void {
		if (decoded.ok) {
			const blocks = decoded.value.blocks;
			const floats = decoded.value.floats;
			this.blocks = blocks;
			this.blockBytes = blocks !== null ? blocks.blocks.length as int64 : 0;
			this.floats = floats;
			this.pixels = decoded.value.pixels.pixels;
			this.width = blocks !== null ? blocks.width : floats !== null ? floats.width : decoded.value.pixels.width;
			this.height = blocks !== null ? blocks.height : floats !== null ? floats.height : decoded.value.pixels.height;
			this.state = LoadState.Ready;
		} else {
			this.error = decoded.error;
			this.state = LoadState.Failed;
		}
	}

	hurry(): void {
		const file = this.file;
		if (file !== null && file.loadState() == LoadState.Pending) { file.hurry(); }
	}

	pendingProgress(): float32 { return this.decoding ? 1.0 : this.file?.progress() ?? 0.0; }

	letGo(): void { images.release(this); }

	byteSize(): int64 {
		if (this.blocks !== null) { return this.blockBytes; }
		return (this.width as int64) * (this.height as int64) * ((this.floats !== null ? FLOAT_TEXEL_BYTES : 4) as int64);
	}

	hasContents(): boolean {
		const blocks = this.blocks;
		const floats = this.floats;
		if (floats !== null) { return floats.halves.length > 0; }
		return blocks !== null ? blocks.blocks.length > 0 : this.externalImage != 0 || this.pixels.length > 0;
	}

	// Called once the GPU has them (Heaps bmp.dispose(), hxd/res/Image.hx:622). A browser's bitmap
	// stays, as in three.js: it is outside the program's memory.
	letGoOfPixels(): void {
		this.pixels = [];
		const blocks = this.blocks;
		if (blocks !== null) { this.blocks = { ...blocks, blocks: [] }; }
		const floats = this.floats;
		if (floats !== null) { this.floats = { ...floats, halves: [] }; }
	}

	// Loads the file again for a device that lost the image, then runs `arrived` (Heaps
	// tex.realloc = () -> loadTexture(), hxd/res/Image.hx:623). An image that no longer loads is Failed.
	loadAgain(arrived: () => void): void {
		if (this.returning) { return; }
		this.returning = true;
		const fresh = this.again();
		fresh.holders = 1;
		fresh.decodeFrom(loadFile(this.sourceUrl), this.offset, this.length, this.mime);
		fresh.whenSettled((): void => {
			this.returning = false;
			if (this.holders > 0) {
				if (fresh.state == LoadState.Ready) {
					this.takeContents(fresh);
				} else {
					this.error = `lost with the device, and not loaded again: ${fresh.error}`;
					this.state = LoadState.Failed;
					console.error(`${this.url} was ${this.error}`);
				}
				arrived();
			}
			fresh.letGo();
		});
	}

	takeContents(fresh: ImageEntry): void {
		const external = this.externalImage;
		this.externalImage = fresh.externalImage;
		fresh.externalImage = external;
		this.pixels = fresh.pixels;
		this.blocks = fresh.blocks;
		this.blockBytes = fresh.blockBytes;
		this.floats = fresh.floats;
		this.width = fresh.width;
		this.height = fresh.height;
	}

	drop(): void {
		dropDrawn(this);
		when (emcc) { voidImageDrop(this.externalImage); }
		this.externalImage = 0;
		this.pixels = [];
		this.blocks = null;
		this.floats = null;
		this.letGoOfFile();
	}

	private letGoOfFile(): void {
		const file = this.file;
		if (file === null) { return; }
		this.file = null;
		releaseFile(file);
	}
}

// Frees what the GPU holds of an entry (assets/imageTexture.ms), which this module does not know.
let dropDrawn: (entry: ImageEntry) => void = (entry: ImageEntry): void => {};

export function dropDrawnWith(drop: (entry: ImageEntry) => void): void { dropDrawn = drop; }

const images = new LoadTable<ImageEntry>(IDLE_IMAGE_BYTES, evictEverySize);

function evictEverySize(url: string): void {
	evictFile(url);
	images.evictInside(url);
}

// Each size is an entry of its own (Flutter ResizeImageKey, image_provider.dart:801 @f101991), named as
// a part of the file is.
function sizedName(url: string, options: ImageLoadOptions): string {
	const width = options.maxWidth ?? 0;
	const height = options.maxHeight ?? 0;
	return width <= 0 && height <= 0 ? url : `${url}#max${width}x${height}`;
}

function held(url: string, queued: boolean, options: ImageLoadOptions): ImageEntry {
	const found = images.hold(sizedName(url, options)) ?? images.hold(url);
	if (found !== null) { return found; }
	const entry = new ImageEntry(url, options);
	entry.decodeFrom(queued ? prefetchFile(url) : loadFile(url));
	return images.add(entry);
}

// The entry for `url`, held once more, starting its load the first time; a URL a prefetch still
// holds back starts now. Each call is paired with a releaseImage.
export function loadImage(url: string, options: ImageLoadOptions = {}): ImageEntry {
	const entry = held(url, false, options);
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
export function prefetchImages(urls: readonly string[], options: ImageLoadOptions = {}): ImageEntry[] {
	const entries: ImageEntry[] = [];
	for (const url of urls) { entries.push(held(url, true, options)); }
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
	keepLive<ImageEntry>(images, (entry: ImageEntry): string[] => [entry.fileUrl],
		(entry: ImageEntry): ImageEntry => {
			const fresh = entry.again();
			fresh.holders = 1;
			fresh.decodeFrom(loadFile(entry.fileUrl));
			return fresh;
		},
		(entry: ImageEntry, fresh: ImageEntry): void => { entry.takeContents(fresh); });
}

// The loaded images by URL: peek, evict, limitIdle (100 MiB of unheld ones at first), clearIdle.
export function imageCache(): LoadTable<ImageEntry> { return images; }
