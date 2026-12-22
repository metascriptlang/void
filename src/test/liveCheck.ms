// Files edited while the program runs (loader/live.ms), in a build with -d:voidLiveAssets:
//
//   msc test src/test/liveCheck.ms -d:voidLiveAssets -d:voidDummy

when (voidLiveAssets) {
	import { copyFile, mkdir, readFileBytes, remove, writeFile, writeFileBytes } from "std/fs";
	import { loadFile, releaseFile } from "../loader/file";
	import { whenReloaded } from "../loader/live";
	import { LoadEntry, LoadState } from "../loader/load";
	import { imageCache, loadImage, releaseImage } from "../assets/imageLoad";
	import { loadGltfFile, releaseGltf } from "../void3d/gltfLoad";

	const SCRATCH = "out/liveCheck";
	const SMALL = "tests/fixtures/png/alpha2x2.png";
	const LARGE = "assets/test.png";

	function pause(ms: int32): Promise<void> {
		return new Promise<void>((resolve, _reject) => { setTimeout((): void => { resolve(); }, ms); });
	}

	async function settled(entry: LoadEntry): Promise<void> {
		try { await entry.loaded; } catch (e) {}
	}

	// A change shows after two checks of 250 ms; a busy machine is given longer.
	async function until(done: () => boolean): Promise<boolean> {
		for (let i = 0; i < 100 && !done(); i++) { await pause(50); }
		return done();
	}

	test "an edited file is read again into the entry its holders have" {
		const _made = mkdir(SCRATCH);
		const path = `${SCRATCH}/a.txt`;
		assert writeFile(path, "one").ok;
		const entry = loadFile(path);
		await settled(entry);
		assert entry.bytes().toString() == "one";
		let told = 0;
		entry.whenReloaded((): void => { told++; });
		assert writeFile(path, "second").ok;
		assert await until((): boolean => entry.bytes().toString() == "second");
		assert told == 1 && entry.state == LoadState.Ready && loadFile(path) === entry;
		releaseFile(entry);
		releaseFile(entry);
	}

	test "an edited image keeps its entry, and one that is broken keeps what was drawn" {
		const _made = mkdir(SCRATCH);
		const path = `${SCRATCH}/a.png`;
		assert copyFile(SMALL, path).ok;
		const entry = loadImage(path);
		await settled(entry);
		assert entry.width == 2;
		assert copyFile(LARGE, path).ok;
		assert await until((): boolean => entry.width != 2);
		const width = entry.width;
		assert entry.state == LoadState.Ready && (entry.pixels.length as int32) == width * entry.height;
		assert writeFile(path, "not an image").ok;
		await pause(1000);
		assert entry.width == width && entry.state == LoadState.Ready && loadImage(path) === entry;
		assert copyFile(SMALL, path).ok;
		assert await until((): boolean => entry.width == 2);
		entry.releaseImage();
		entry.releaseImage();
	}

	test "a file that was missing is loaded once it appears" {
		const path = `${SCRATCH}/late.png`;
		const _gone = remove(path);
		const entry = loadImage(path);
		await settled(entry);
		assert entry.state == LoadState.Failed;
		assert copyFile(SMALL, path).ok;
		assert await until((): boolean => entry.state == LoadState.Ready);
		assert entry.width == 2;
		entry.releaseImage();
	}

	test "a document follows its buffer file and its picture" {
		const _made = mkdir(SCRATCH);
		for (const name of ["texturedSplit.gltf", "texturedSplit.bin", "texturedSplit.png"]) {
			assert copyFile(`tests/fixtures/gltf/${name}`, `${SCRATCH}/${name}`).ok;
		}
		const entry = loadGltfFile(`${SCRATCH}/texturedSplit.gltf`);
		await settled(entry);
		let told = 0;
		entry.whenReloaded((): void => { told++; });
		const image = entry.data!.textureImages![0]!;
		assert copyFile(LARGE, `${SCRATCH}/texturedSplit.png`).ok;
		assert await until((): boolean => image.width == 128);
		assert told == 0;
		assert writeFileBytes(`${SCRATCH}/texturedSplit.bin`, moved("tests/fixtures/gltf/texturedSplit.bin")).ok;
		assert await until((): boolean => told == 1);
		assert entry.data!.meshes.length == 5 && entry.state == LoadState.Ready;
		entry.releaseGltf();
	}

	// The same buffer with its first byte pair changed, which moves one vertex.
	function moved(path: string): uint8[] {
		const read = readFileBytes(path);
		if (!read.ok) { unreachable; }
		let bytes: uint8[] = [...read.value];
		bytes[2] = (bytes[2] ^ (1 as uint8)) as uint8;
		return bytes;
	}

	when (voidDummy) {
		import { openTestDevice, closeTestDevice } from "./drawHelpers";
		import { imageTexture, release } from "../assets/imageTexture";
		import { textureRevision } from "../gpu/texture";
		import { DrawContext, addImageTexture, closeContext, releaseTexture, takeArrivedImages, textureReady } from "../void3d/draw";
		import { FilterMode, Wrap } from "../gpu/state";

		test "a 2D texture and a 3D one show the edited image" {
			openTestDevice();
			defer closeTestDevice();
			const path = `${SCRATCH}/drawn.png`;
			assert copyFile(SMALL, path).ok;
			const entry = loadImage(path);
			await settled(entry);
			const flat = imageTexture(entry);
			assert flat.ok;
			const context: DrawContext = DrawContext.withUniformCapacity(0);
			const deep = addImageTexture(context, entry, FilterMode.Nearest, Wrap.Clamp);
			assert deep.ok;
			if (!flat.ok || !deep.ok) { return; }
			const revision = textureRevision();
			assert copyFile(LARGE, path).ok;
			assert await until((): boolean => entry.width != 2);
			assert flat.value.texture.width == entry.width && textureRevision() != revision;
			assert !context.textureReady(deep.value.index);
			takeArrivedImages(context);
			assert context.textureReady(deep.value.index) && context.textureData[deep.value.index].width == entry.width;
			assert releaseTexture(context, deep.value).ok;
			flat.value.release();
			entry.releaseImage();
			closeContext(context);
			imageCache().clearIdle();
		}
	}
}
