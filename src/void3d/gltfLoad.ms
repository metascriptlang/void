// glTF documents by URL: one entry per URL and material import, ready once every image its textures
// name is (Bevy's recursive_dependency_load_state, server/mod.rs:1129). Each image is an entry of
// its own, decoded once however many textures share it (Babylon glTFLoader.pure.ts:2799), so a
// browser decodes it and the frame does not.

import { FileEntry, loadFile, prefetchFile, releaseFile } from "../loader/file";
import { LoadEntry, LoadState, LoadTable } from "../loader/load";
import { ImageEntry, loadImage, loadImageIn, prefetchImages, releaseImage } from "../assets/imageLoad";
import {
	GltfData, GltfDocument, GltfFileSystem, GltfImageSource, GltfMaterialImport, bufferUris,
	decodeDocument, describe, openDocument,
} from "./gltf";

// A URI of the document at `url`, resolved beside it (RFC 3986 §5.3, for the forms glTF writes).
function besideOf(url: string, uri: string): string {
	if (uri.indexOf("://") > 0 || uri.startsWith("/") || uri.startsWith("data:")) { return uri; }
	const query: int32 = url.indexOf("?") as int32;
	const path: string = query < 0 ? url : url.substring(0, query);
	return path.substring(0, (path.lastIndexOf("/") as int32) + 1) + uri;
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

export class GltfEntry extends LoadEntry {
	// Set once the entry is Ready. Its textures name images the entry holds, so whoever keeps a
	// texture of them past the entry's release holds it through addGltfAssets.
	data: GltfData | null = null;
	materials: GltfMaterialImport;
	private queued: boolean;
	private file: FileEntry | null;
	private document: GltfDocument | null = null;
	private buffers: GltfBufferFile[] = [];
	private images: ImageEntry[] = [];
	private decoded: GltfData | null = null;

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
		let pending: boolean = false;
		for (const image of this.images) {
			const state = image.loadState();
			if (state == LoadState.Failed) { this.fail(`${image.url}: ${image.error}`); return; }
			if (state == LoadState.Pending) { pending = true; }
		}
		if (pending) { return; }
		this.data = this.decoded;
		this.decoded = null;
		this.state = LoadState.Ready;
	}

	hurry(): void {
		this.queued = false;
		const file = this.file;
		if (file !== null && file.loadState() == LoadState.Pending) { file.hurry(); }
		for (const image of this.images) {
			if (image.loadState() == LoadState.Pending) { image.hurry(); }
		}
	}

	drop(): void {
		this.letGoOfFiles();
		for (const image of this.images) { image.releaseImage(); }
		this.images = [];
		this.data = null;
		this.decoded = null;
	}

	// False while `file` is pending, and after its failure, which fails the entry.
	private arrived(file: FileEntry): boolean {
		const state = file.loadState();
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
		this.decoded = read.value;
		this.letGoOfFiles();
		return true;
	}

	// Parses the document and starts the buffers it names.
	private open(bytes: Readonly<Span<uint8>>): GltfDocument | null {
		const opened = openDocument(bytes, this.url);
		if (!opened.ok) { this.fail(opened.error.describe()); return null; }
		this.document = opened.value;
		for (const uri of bufferUris(opened.value)) {
			this.buffers.push({ uri: uri, file: loadFile(besideOf(this.url, uri)) });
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
const legacy = new LoadTable<GltfEntry>(0);
const pbr = new LoadTable<GltfEntry>(0);

function held(url: string, materials: GltfMaterialImport, queued: boolean): GltfEntry {
	const entries = materials == GltfMaterialImport.Pbr ? pbr : legacy;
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
	(entry.materials == GltfMaterialImport.Pbr ? pbr : legacy).release(entry);
}
