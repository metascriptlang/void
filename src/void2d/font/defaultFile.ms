import { fontBytesFind } from "../fontBytes";
import { holdBytes } from "./files";

// The default font is a file the loader reads, never bytes in the program (ledger default-font.md).
when (!voidNoDefaultFont) {
	import { asset } from "../../loader/asset";
	import { FileEntry, releaseFile } from "../../loader/file";
	import { LoadState } from "../../loader/load";

	when (emcc) {
		import { holdFirstFrame } from "../../host/gpu";
	}
	when (emcc || js) {
		import { loadFile } from "../../loader/file";
	} else {
		import { loadFileNow } from "../../loader/file";
	}

	when (js) {
		import { forgetResolutions } from "./resolutions";
	}

	const DEFAULT_URL: string = asset("../../../assets/font.ttf");
}

// Names the held bytes; an app's own "assets/font.ttf" is another font.
export const DEFAULT_PATH: string = "void:default-font";

when (!voidNoDefaultFont) {
	let defaultEntry: FileEntry | null = null;

	function openDefault(): FileEntry {
		when (emcc || js) { return loadFile(DEFAULT_URL); } else { return loadFileNow(DEFAULT_URL); }
	}

	// Loaded until its bytes are held under DEFAULT_PATH; asked for after that, it would load again.
	function defaultFontEntry(): FileEntry {
		const known = defaultEntry;
		if (known !== null) { return known; }
		const entry = openDefault();
		defaultEntry = entry;
		when (js) { const _arriving = resolveAgainOnceLoaded(entry); }
		return entry;
	}

	when (js) {
		async function resolveAgainOnceLoaded(entry: FileEntry): Promise<void> {
			try { await entry.loaded; } catch (e) {}
			forgetResolutions();
		}
	}
}

// Whether the default font's bytes are held under DEFAULT_PATH: the app's own (defaultFontBytes),
// else those of DEFAULT_URL once its file arrived. Natively the file is read here, as Godot's
// load_threaded_get waits when asked early (doc/classes/ResourceLoader.xml:122-131).
export function defaultBytesHeld(): boolean {
	if (fontBytesFind(DEFAULT_PATH) >= 0) { return true; }
	when (!voidNoDefaultFont) {
		const entry = defaultFontEntry();
		if (entry.loadState() != LoadState.Ready) { return false; }
		const held = holdBytes(DEFAULT_PATH, entry.bytes());
		if (!held.ok) {
			console.log(
				`void2d: the default font ${DEFAULT_URL} was refused (${held.error as int32})`,
			);
			return false;
		}
		defaultEntry = null;
		releaseFile(entry);
		return true;
	} else {
		return false;
	}
}

export function defaultStillLoading(): boolean {
	when (!voidNoDefaultFont) {
		return fontBytesFind(DEFAULT_PATH) < 0 && defaultFontEntry().loadState() == LoadState.Pending;
	} else {
		return false;
	}
}

export function reportDefaultMissing(): void {
	when (!voidNoDefaultFont) {
		console.log(
			`void2d: the default font ${DEFAULT_URL} did not load (${defaultFontEntry().error}); ` +
			`text in it draws nothing`,
		);
	} else {
		console.log(
			`void2d: -d:voidNoDefaultFont left the default font out; ` +
			`supply its bytes with defaultFontBytes before any text reads it`,
		);
	}
}

// A page cannot wait where text first needs the font, so it loads beside the device setup and
// voidRun's first frame waits for it (Flutter web, engine initialization.dart:165-170).
when (emcc && !voidNoDefaultFont) {
	const _loading = defaultFontEntry();
	holdFirstFrame((): boolean => !defaultStillLoading());
}
