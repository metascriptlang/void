// glTF documents by URL: one entry per URL and material import, ready once every image its textures
// name is (Bevy's recursive_dependency_load_state, server/mod.rs:1129). Its meshes need not wait:
// `data` is set once the document is decoded, and a draw that samples an image still loading is
// skipped (draw.ms addImageTexture), as Bevy prepares each mesh by its own material. Each image is
// an entry of its own, decoded once however many textures share it (Babylon glTFLoader.pure.ts:2799), so a
// browser decodes it and the frame does not.

import { FileEntry, loadFile, outdateFile, percentDecoded, prefetchFile, releaseFile } from "../loader/file";
import { LoadEntry, LoadState, LoadTable } from "../loader/load";
import { ImageEntry, imageCache, loadImage, loadImageIn, prefetchImages, releaseImage } from "../assets/imageLoad";
import {
	GltfData, GltfDocument, GltfFileSystem, GltfImageSource, GltfMaterialImport, bufferUris,
	decodeDocument, describe, openDocument,
} from "./gltf";

// A URI of the document at `url`, resolved beside it (RFC 3986 §5.3, for the forms glTF writes).
function besideOf(url: string, uri: string): string {
	if (namesPaths(url)) { return besidePath(url, percentDecoded(uri)); }
	return besidePath(url, uri);
}

// Whether a URL's siblings are looked up by name, where a fetched one is sent as it is written.
when (emcc || js) {
	function namesPaths(url: string): boolean { return false; }
} else {
	function namesPaths(url: string): boolean {
		return !url.startsWith("http://") && !url.startsWith("https://") && !url.startsWith("file://");
	}
}

// A URI that starts with "/" stays on the document's own server (three.js LoaderUtils.js:36-41 @61de141).
function besidePath(url: string, uri: string): string {
	if (uri.indexOf("://") > 0 || uri.startsWith("data:") || uri.startsWith("blob:")) { return uri; }
	const scheme: int32 = url.indexOf("://") as int32;
	const origin: int32 = scheme < 0 ? 0 : originEnd(url, scheme + 3);
	if (uri.startsWith("//")) { return scheme < 0 ? uri : url.substring(0, scheme + 1) + uri; }
	if (uri.startsWith("/")) { return url.substring(0, origin) + withoutDots(uri); }
	const query: int32 = url.indexOf("?") as int32;
	const path: string = url.substring(origin, query < 0 ? url.length as int32 : query);
	return url.substring(0, origin) + withoutDots(path.substring(0, (path.lastIndexOf("/") as int32) + 1) + uri);
}

function originEnd(url: string, host: int32): int32 {
	const slash = url.indexOf("/", host) as int32;
	return slash < 0 ? url.length as int32 : slash;
}

// RFC 3986 §5.2.4; a ".." with nothing before it stays, since a path may lead above the working
// directory.
function withoutDots(path: string): string {
	const parts = path.split("/");
	const kept: string[] = [];
	for (let i = 0; i < (parts.length as int32); i++) {
		const part = parts[i];
		const last = i == (parts.length as int32) - 1;
		if (part == "." && !last) { continue; }
		const above = kept.length > 0 ? kept[kept.length - 1] : "..";
		if (part == ".." && above != "..") {
			if (above != "") { kept.pop(); }
			continue;
		}
		kept.push(part);
	}
	return kept.join("/");
}

struct GltfBufferFile {
	uri: string;
	file: FileEntry;
}

when (emcc) {
	function inlineImage(uri: string): ImageEntry | null { return loadImage(uri); }
} else {
	function inlineImage(uri: string): ImageEntry | null { return null; }
}

// `binaryStart` is where the .glb's binary chunk begins when it holds the image, else -1. An image
// in another buffer has no file range of its own and is decoded with the document.
function openedImage(
	file: FileEntry, url: string, image: GltfImageSource, binaryStart: int32, queued: boolean,
): ImageEntry | null {
	if (image.uri.startsWith("data:")) { return inlineImage(image.uri); }
	if (image.uri.length > 0) {
		const beside = besideOf(url, image.uri);
		return queued ? prefetchImages([beside])[0] : loadImage(beside);
	}
	if (binaryStart < 0) { return null; }
	return loadImageIn(file, `${url}#Image${image.index}`, binaryStart + image.offset, image.length, image.mime);
}

when (hcr || voidLiveAssets) {
	import { keepLive } from "../loader/live";

	// The buffer files each document names, since a change of one changes the document (Bevy
	// loader_dependents, server/mod.rs:1957-1967).
	const buffersOf: Map<string, string[]> = new Map<string, string[]>();

	function noteBuffer(document: string, buffer: string): void {
		const known = buffersOf.get(document);
		if (known === null) { buffersOf.set(document, [buffer]); return; }
		if (!known.includes(buffer)) { known.push(buffer); }
	}
}

export class GltfEntry extends LoadEntry {
	// Set once the document is decoded, which may be before the entry is Ready, and still there when
	// an image of it failed, so the rest is drawn (Bevy, server/mod.rs:1597-1655). Its textures name
	// images the entry holds, so whoever keeps a texture of them past the entry's release holds it
	// through addGltfAssets.
	data: GltfData | null = null;
	materials: GltfMaterialImport;
	private queued: boolean;
	private file: FileEntry | null;
	private document: GltfDocument | null = null;
	private buffers: GltfBufferFile[] = [];
	images: ImageEntry[] = [];

	constructor(url: string, materials: GltfMaterialImport, queued: boolean) {
		super(url);
		this.materials = materials;
		this.queued = queued;
		this.file = queued ? prefetchFile(url) : loadFile(url);
	}

	settle(): void {
		const file = this.file;
		if (file !== null) {
			if (!this.arrived(file)) { return; }
			if (!this.decode(file)) { return; }
		}
		let missing: string = "";
		for (const image of this.images) {
			const state = image.stateNow();
			if (state == LoadState.Pending) { return; }
			if (state == LoadState.Failed && missing == "") { missing = `${image.url}: ${image.error}`; }
		}
		this.error = missing;
		this.state = missing == "" ? LoadState.Ready : LoadState.Failed;
	}

	// Half the files, half the images they lead to (Godot _dependency_get_progress).
	pendingProgress(): float32 {
		const file = this.file;
		if (file !== null) {
			let sum: float32 = file.progressNow();
			for (const buffer of this.buffers) { sum += buffer.file.progressNow(); }
			return sum / ((this.buffers.length as float32) + 1.0) * 0.5;
		}
		let sum: float32 = 0.0;
		for (const image of this.images) { sum += image.progressNow(); }
		return 0.5 + sum / (this.images.length as float32) * 0.5;
	}

	// What its meshes take; its images count in their own cache.
	byteSize(): int64 {
		let bytes: int64 = 0;
		for (const mesh of this.data?.meshes ?? []) { 
			bytes += (mesh.vertices.length as int64) * 4 + (mesh.indices.length as int64) * 2;
		}
		return bytes;
	}

	letGo(): void { gltfCache(this.materials).release(this); }

	hurry(): void {
		this.queued = false;
		const file = this.file;
		if (file !== null && file.stateNow() == LoadState.Pending) { file.hurry(); }
		for (const image of this.images) {
			if (image.stateNow() == LoadState.Pending) { image.hurry(); }
		}
	}

	drop(): void {
		this.letGoOfFiles();
		for (const image of this.images) { image.releaseImage(); }
		this.images = [];
		this.data = null;
	}

	// False while `file` is pending, and after its failure, which fails the entry.
	private arrived(file: FileEntry): boolean {
		const state = file.stateNow();
		if (state == LoadState.Failed) { this.fail(file === this.file ? file.error : `${file.url}: ${file.error}`); }
		return state == LoadState.Ready;
	}

	// Answers whether the document is decoded: not while a buffer it names is on its way.
	private decode(file: FileEntry): boolean {
		const bytes = file.bytes();
		const document = this.document ?? this.open(bytes);
		if (document === null) { return false; }
		for (const buffer of this.buffers) {
			if (!this.arrived(buffer.file)) { return false; }
		}
		const read = decodeDocument(document, bytes, this.url, this.materials, this.fileSystem(file, document));
		if (!read.ok) { this.fail(read.error.describe()); return false; }
		this.data = read.value;
		this.letGoOfFiles();
		return true;
	}

	// Parses the document and starts the buffers it names.
	private open(bytes: Readonly<Span<uint8>>): GltfDocument | null {
		const opened = openDocument(bytes, this.url);
		if (!opened.ok) { this.fail(opened.error.describe()); return null; }
		this.document = opened.value;
		for (const uri of bufferUris(opened.value)) {
			const beside = besideOf(this.url, uri);
			this.buffers.push({ uri: percentDecoded(uri), file: loadFile(beside) });
			when (hcr || voidLiveAssets) { noteBuffer(this.url, beside); }
		}
		return opened.value;
	}

	private fileSystem(file: FileEntry, document: GltfDocument): GltfFileSystem {
		const buffers = this.buffers;
		const images = this.images;
		const url = this.url;
		const queued = this.queued;
		const binaryStart = document.binaryStart;
		const fromGlb = document.fromGlb;
		return {
			exists: (uri: string): boolean => buffers.some((held: GltfBufferFile): boolean => held.uri == uri),
			getBytes: (uri: string): Vec<uint8> => {
				for (const held of buffers) {
					if (held.uri == uri) { return [...held.file.bytes()]; }
				}
				return [];
			},
			openImage: (image: GltfImageSource): ImageEntry | null => {
				const entry = openedImage(file, url, image, fromGlb && image.buffer == 0 ? binaryStart : -1, queued);
				if (entry !== null) { images.push(entry); }
				return entry;
			},
		};
	}

	private fail(why: string): void {
		this.drop();
		this.error = why;
		this.state = LoadState.Failed;
	}

	private letGoOfFiles(): void {
		const file = this.file;
		this.file = null;
		this.document = null;
		const buffers = this.buffers;
		this.buffers = [];
		if (file !== null) { releaseFile(file); }
		for (const buffer of buffers) { releaseFile(buffer.file); }
	}
}

// Nothing unheld is kept: its images stay by their own idle limit, and the file by the browser's.
const legacy = new LoadTable<GltfEntry>(0, outdateDocument);
const pbr = new LoadTable<GltfEntry>(0, outdateDocument);

// The images inside a .glb go with it (Bevy replaces the labelled parts of a file, server/info.rs:452-470).
function outdateDocument(url: string): void {
	outdateFile(url);
	imageCache().evictInside(url);
}

// The loaded documents of one material import by URL: peek, evict, limitIdle (0 at first), clearIdle.
export function gltfCache(materials: GltfMaterialImport = GltfMaterialImport.Legacy): LoadTable<GltfEntry> {
	return materials == GltfMaterialImport.Pbr ? pbr : legacy;
}

when (hcr || voidLiveAssets) {
	function keepDocuments(entries: LoadTable<GltfEntry>): void {
		keepLive<GltfEntry>(entries,
			(entry: GltfEntry): string[] => [entry.url, ...(buffersOf.get(entry.url) ?? [])],
			(entry: GltfEntry): GltfEntry => {
				// Its images were ranges of the file as it was; what still draws them holds them.
				imageCache().evictInside(entry.url);
				const fresh = new GltfEntry(entry.url, entry.materials, false);
				fresh.holders = 1;
				return fresh;
			},
			(entry: GltfEntry, fresh: GltfEntry): void => {
				const images = entry.images;
				entry.images = fresh.images;
				fresh.images = images;
				entry.data = fresh.data;
			});
	}

	keepDocuments(legacy);
	keepDocuments(pbr);
}

function held(url: string, materials: GltfMaterialImport, queued: boolean): GltfEntry {
	const entries = gltfCache(materials);
	return entries.hold(url) ?? entries.add(new GltfEntry(url, materials, queued));
}

// The entry for the .glb or .gltf at `url`, held once more, starting its load the first time; one a
// prefetch still holds back starts now. Each call is paired with a releaseGltf.
export function loadGltfFile(
	url: string, materials: GltfMaterialImport = GltfMaterialImport.Legacy,
): GltfEntry {
	const entry = held(url, materials, false);
	if (entry.state == LoadState.Pending) { entry.hurry(); }
	return entry;
}

// As prefetchImages, for documents and the image files they name.
export function prefetchGltfFiles(
	urls: readonly string[], materials: GltfMaterialImport = GltfMaterialImport.Legacy,
): GltfEntry[] {
	const entries: GltfEntry[] = [];
	for (const url of urls) { entries.push(held(url, materials, true)); }
	return entries;
}

export function releaseGltf(this entry: GltfEntry): void {
	gltfCache(entry.materials).release(entry);
}
