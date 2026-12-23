// OBJ and FBX models by URL, over the same table a glTF is (gltfLoad.ms): one entry per URL and
// material import, decoded on the pool, ready once every file it names is. Its `data` is a glTF's, so
// addGltfAssets, addGltfNodes and the rest draw it.

import { FileEntry, evictFile, loadFile, prefetchFile, releaseFile } from "../loader/file";
import { LoadEntry, LoadState, LoadTable } from "../loader/load";
import { ImageEntry, imageCache, loadImage, loadImageIn, prefetchImages, releaseImage } from "../assets/imageLoad";
import { GltfData, GltfFile, GltfImages, GltfMaterialImport } from "./gltf";
import { GltfCrossing, owned, shared } from "./gltfCrossing";
import { EMBEDDED, EmbeddedImage, ModelRead, ModelReaders, modelReaders } from "./modelDocument";
import { besideModel, elsewhere } from "./modelPath";
import { isFbx } from "./modelText";
import { objLibraries, readObj } from "./objModel";

// The page decodes an image an ASCII FBX spells as base64 too; elsewhere it is decoded with the model.
when (emcc) {
	const LEFT = GltfImages.Left;
} else {
	const LEFT = GltfImages.LeftUnlessInline;
}

// What a pool thread made of a model: why it cannot be read, else the material libraries it names
// when it was handed none, else all of it.
struct PooledModel {
	why: string;
	libraries: string[];
	crossing: GltfCrossing | null;
	embedded: Vec<EmbeddedImage>;
	leftOut: string[];
}

function without(why: string, libraries: string[]): PooledModel {
	return { why: why, libraries: libraries, crossing: null, embedded: [], leftOut: [] };
}

function pooledModel(
	bytes: Readonly<Span<uint8>>, url: string, materials: GltfMaterialImport, libraries: Readonly<Vec<GltfFile> | null>,
	readers: Readonly<ModelReaders>,
): PooledModel {
	if (isFbx(bytes)) {
		const fbx = readers.fbx;
		if (fbx === null) { return without(`${url}: it is an FBX; call useFbx() from src/void3d/fbx before loading it`, []); }
		let model = fbx(bytes, url, materials, LEFT);
		return pooledRead(model);
	}
	if (libraries === null) {
		const named = objLibraries(bytes);
		if (named.length > 0) { return without("", named); }
	}
	let model = readObj(bytes, url, materials, LEFT, libraries ?? []);
	return pooledRead(model);
}

function pooledRead(ref model: Result<ModelRead, string>): PooledModel {
	if (!model.ok) { return without(model.error, []); }
	return {
		why: "", libraries: [], crossing: owned(model.value.read), embedded: model.value.embedded, leftOut: model.value.leftOut,
	};
}

struct ModelLibrary {
	name: string;
	file: FileEntry;
}

// An image of the model and the path to try when it is not there, "" for none.
struct ModelImage {
	entry: ImageEntry;
	instead: string;
}

when (hcr || voidLiveAssets) {
	import { keepLive } from "../loader/live";

	const librariesOf: Map<string, string[]> = new Map<string, string[]>();

	function noteLibrary(model: string, library: string): void {
		const known = librariesOf.get(model);
		if (known === null) { librariesOf.set(model, [library]); return; }
		if (!known.includes(library)) { known.push(library); }
	}
}

export class ModelEntry extends LoadEntry {
	// Set once the model is decoded and every place an image may lie is known, which may be before the
	// entry is Ready, and still there when a library or an image of it failed. Whoever keeps a texture of
	// it past the entry's release holds it through addGltfAssets.
	data: GltfData | null = null;
	// What the file holds and `data` does not, by name.
	leftOut: string[] = [];
	materials: GltfMaterialImport;
	images: ImageEntry[] = [];
	private queued: boolean;
	private file: FileEntry | null;
	private libraries: ModelLibrary[] = [];
	private asked: boolean = false;
	private away: boolean = false;
	private pooled: PooledModel | null = null;
	private read: GltfData | null = null;
	private opened: ModelImage[] = [];
	// Of each texture, its place in `opened`, -1 for one decoded with the model.
	private imageOf: Vec<int32> = [];
	private missing: string = "";

	constructor(url: string, materials: GltfMaterialImport, queued: boolean) {
		super(url);
		this.materials = materials;
		this.queued = queued;
		this.file = queued ? prefetchFile(url) : loadFile(url);
	}

	settle(): void {
		const file = this.file;
		if (file !== null) {
			const state = file.loadState();
			if (state == LoadState.Failed) { this.fail(file.error); }
			if (state != LoadState.Ready || !this.decode(file)) { return; }
		}
		if (this.read !== null && !this.publish()) { return; }
		let missing = this.missing;
		for (const image of this.images) {
			const state = image.loadState();
			if (state == LoadState.Pending) { return; }
			if (state == LoadState.Failed && missing == "") { missing = `${image.url}: ${image.error}`; }
		}
		this.error = missing;
		this.state = missing == "" ? LoadState.Ready : LoadState.Failed;
	}

	// Half the files, half the images they lead to.
	pendingProgress(): float32 {
		const file = this.file;
		if (file !== null) {
			let sum: float32 = file.progress();
			for (const library of this.libraries) { sum += library.file.progress(); }
			return sum / ((this.libraries.length as float32) + 1.0) * 0.5;
		}
		const count = Math.max(this.opened.length as float32, 1.0) as float32;
		let sum: float32 = 0.0;
		for (const image of this.opened) { sum += image.entry.progress(); }
		return 0.5 + sum / count * 0.5;
	}

	// What its meshes take; its images count in their own cache.
	byteSize(): int64 {
		let bytes: int64 = 0;
		for (const mesh of this.data?.meshes ?? []) {
			bytes += (mesh.vertices.length as int64) * 4 + (mesh.indices.length as int64) * 2;
		}
		return bytes;
	}

	letGo(): void { modelCache(this.materials).release(this); }

	hurry(): void {
		this.queued = false;
		const file = this.file;
		if (file !== null && file.loadState() == LoadState.Pending) { file.hurry(); }
		for (const image of this.opened) {
			if (image.entry.loadState() == LoadState.Pending) { image.entry.hurry(); }
		}
	}

	drop(): void {
		this.letGoOfFiles();
		for (const image of this.opened) { image.entry.releaseImage(); }
		this.opened = [];
		this.images = [];
		this.read = null;
		this.data = null;
	}

	// Answers whether the model is decoded: not while a library it names is on its way.
	private decode(file: FileEntry): boolean {
		if (this.away) { return false; }
		let done = move this.pooled;
		if (done === null) {
			if (this.librariesArrived()) { this.send(file); }
			return false;
		}
		if (done.why != "") { this.fail(done.why); return false; }
		if (done.crossing === null) {
			this.asked = true;
			for (const name of done.libraries) {
				const beside = besideModel(this.url, name);
				this.libraries.push({ name: name, file: loadFile(beside) });
				when (hcr || voidLiveAssets) { noteLibrary(this.url, beside); }
			}
			return false;
		}
		this.take(done, file);
		return true;
	}

	private send(file: FileEntry): void {
		when (emcc || js) {
			this.pooled = pooledModel(file.bytes(), this.url, this.materials, this.libraryFiles(), modelReaders());
		} else {
			this.readOnPool(file);
		}
	}

	// The task has a copy of its own, since the file's other holders share its bytes.
	private async readOnPool(file: FileEntry): Promise<void> {
		when (!emcc && !js) {
			this.away = true;
			const own = Buffer.from(file.bytes());
			const url = this.url;
			const materials = this.materials;
			const libraries = this.libraryFiles();
			const readers = modelReaders();
			const done = await spawn((): PooledModel => pooledModel(own, url, materials, libraries, readers));
			this.away = false;
			if (this.file !== null) { this.pooled = done; }
		}
	}

	// A library that failed is named at the end, and the model is drawn without its materials.
	private librariesArrived(): boolean {
		for (const library of this.libraries) {
			if (library.file.loadState() == LoadState.Pending) { return false; }
		}
		return true;
	}

	// null until the model's libraries were asked for.
	private libraryFiles(): Vec<GltfFile> | null {
		if (!this.asked) { return null; }
		let files: Vec<GltfFile> = [];
		for (const library of this.libraries) {
			if (library.file.loadState() == LoadState.Ready) {
				files.push({ name: library.name, bytes: [...library.file.bytes()] });
			} else if (this.missing == "") {
				this.missing = `${library.file.url}: ${library.file.error}`;
			}
		}
		return files;
	}

	private open(path: string): ImageEntry {
		const url = path.startsWith("data:") ? path : besideModel(this.url, path);
		return this.queued ? prefetchImages([url])[0] : loadImage(url);
	}

	private openEmbedded(file: FileEntry, uri: string, embedded: Readonly<Span<EmbeddedImage>>): ImageEntry {
		const index = parseInt(uri.substring(EMBEDDED.length as int32)) as int32;
		const image = embedded[index];
		return loadImageIn(file, `${this.url}#Image${index}`, image.offset, image.length, image.mime);
	}

	// Opens each image once, however many textures share it.
	private take(ref done: PooledModel, file: FileEntry): void {
		if (done.crossing === null) { unreachable; }
		let read = shared(done.crossing);
		const places = new Map<int32, int32>();
		for (const image of read.left) {
			if (image === null) { this.imageOf.push(-1); continue; }
			const known = places.get(image.index);
			if (known !== null) { this.imageOf.push(known); continue; }
			const inside = image.uri.startsWith(EMBEDDED);
			const place = this.opened.length as int32;
			this.opened.push({
				entry: inside ? this.openEmbedded(file, image.uri, done.embedded) : this.open(image.uri),
				instead: inside ? "" : elsewhere(image.uri),
			});
			places.set(image.index, place);
			this.imageOf.push(place);
		}
		this.leftOut = done.leftOut;
		this.read = move read.data;
		this.letGoOfFiles();
	}

	// Answers whether `data` is there: not while an image may still have to be looked for elsewhere.
	private publish(): boolean {
		for (let i = 0; i < (this.opened.length as int32); i++) {
			const image = this.opened[i];
			if (image.instead == "") { continue; }
			const state = image.entry.loadState();
			if (state == LoadState.Pending) { return false; }
			if (state == LoadState.Failed) {
				const other = this.open(image.instead);
				image.entry.releaseImage();
				this.opened[i] = { entry: other, instead: "" };
			} else {
				this.opened[i] = { entry: image.entry, instead: "" };
			}
		}
		let data = move this.read;
		if (data === null) { unreachable; }
		let textureImages: Vec<ImageEntry | null> = [];
		for (const place of this.imageOf) { textureImages.push(place < 0 ? null : this.opened[place].entry); }
		for (const image of this.opened) { this.images.push(image.entry); }
		data.textureImages = textureImages;
		this.data = move data;
		return true;
	}

	// Takes the place of what it loaded for a newer reading of its file, which leaves with the old one.
	become(fresh: ModelEntry): void {
		const opened = this.opened;
		this.opened = fresh.opened;
		fresh.opened = opened;
		this.images = fresh.images;
		this.leftOut = fresh.leftOut;
		this.data = fresh.data;
	}

	private fail(why: string): void {
		this.drop();
		this.error = why;
		this.state = LoadState.Failed;
	}

	private letGoOfFiles(): void {
		const file = this.file;
		this.file = null;
		this.pooled = null;
		const libraries = this.libraries;
		this.libraries = [];
		if (file !== null) { releaseFile(file); }
		for (const library of libraries) { releaseFile(library.file); }
	}
}

const legacy = new LoadTable<ModelEntry>(0, outdateModel);
const pbr = new LoadTable<ModelEntry>(0, outdateModel);

function outdateModel(url: string): void {
	evictFile(url);
	imageCache().evictInside(url);
}

// The loaded models of one material import by URL: peek, evict, limitIdle (0 at first), clearIdle.
export function modelCache(materials: GltfMaterialImport = GltfMaterialImport.Legacy): LoadTable<ModelEntry> {
	return materials == GltfMaterialImport.Pbr ? pbr : legacy;
}

when (hcr || voidLiveAssets) {
	function keepModels(entries: LoadTable<ModelEntry>): void {
		keepLive<ModelEntry>(entries,
			(entry: ModelEntry): string[] => [entry.url, ...(librariesOf.get(entry.url) ?? [])],
			(entry: ModelEntry): ModelEntry => {
				// Its images were ranges of the file as it was; what still draws them holds them.
				imageCache().evictInside(entry.url);
				const fresh = new ModelEntry(entry.url, entry.materials, false);
				fresh.holders = 1;
				return fresh;
			},
			(entry: ModelEntry, fresh: ModelEntry): void => entry.become(fresh));
	}

	keepModels(legacy);
	keepModels(pbr);
}

function held(url: string, materials: GltfMaterialImport, queued: boolean): ModelEntry {
	const entries = modelCache(materials);
	return entries.hold(url) ?? entries.add(new ModelEntry(url, materials, queued));
}

// The entry for the .obj or .fbx at `url`, held once more, starting its load the first time; one a
// prefetch still holds back starts now. What it is, its bytes say; an FBX needs useFbx(). Each call is
// paired with a releaseModel.
export function loadModelFile(url: string, materials: GltfMaterialImport = GltfMaterialImport.Legacy): ModelEntry {
	const entry = held(url, materials, false);
	if (entry.state == LoadState.Pending) { entry.hurry(); }
	return entry;
}

// As prefetchGltfFiles.
export function prefetchModelFiles(
	urls: readonly string[], materials: GltfMaterialImport = GltfMaterialImport.Legacy,
): ModelEntry[] {
	const entries: ModelEntry[] = [];
	for (const url of urls) { entries.push(held(url, materials, true)); }
	return entries;
}

export function releaseModel(this entry: ModelEntry): void { modelCache(entry.materials).release(entry); }
