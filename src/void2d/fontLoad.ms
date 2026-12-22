// Void2D — fonts loaded from a URL (loader/file.ms): one entry per URL, its FontId usable at once.
// Text in a font still on its way draws in the default font and is laid out again once it arrives,
// as CSS `font-display: swap` and Flutter's google_fonts do. A font is never unloaded, as in Expo
// (expo-font Font.ts loadAsync), because labels keep its id.

import { LoadEntry, LoadState, LoadTable } from "../loader/load";
import { FileEntry, loadFile, outdateFile, releaseFile } from "../loader/file";
import { FontId, awaitedFont, fontArrived } from "./font";

const KEEP_ALL: int64 = 1;

export class FontFileEntry extends LoadEntry {
	font: FontId;
	private file: FileEntry | null;

	constructor(url: string, font: FontId) {
		super(url);
		this.font = font;
		this.file = loadFile(url);
	}

	settle(): void {
		const file = this.file;
		if (file === null) { return; }
		const arrived = file.stateNow();
		if (arrived == LoadState.Pending) { return; }
		if (arrived == LoadState.Failed) {
			this.error = file.error;
			this.state = LoadState.Failed;
		} else {
			const taken = fontArrived(this.font, this.url, [...file.bytes()]);
			if (!taken.ok) { this.error = `not a font Void can draw (${taken.error.toString()})`; }
			this.state = taken.ok ? LoadState.Ready : LoadState.Failed;
		}
		this.drop();
	}

	hurry(): void { this.file?.hurry(); }

	pendingProgress(): float32 { return this.file?.progressNow() ?? 0.0; }

	letGo(): void { entries.release(this); }

	drop(): void {
		const file = this.file;
		if (file === null) { return; }
		this.file = null;
		releaseFile(file);
	}
}

const entries = new LoadTable<FontFileEntry>(KEEP_ALL, outdateFile);
const ids: Map<string, FontId> = new Map<string, FontId>();

// Settles the entry though nobody reads it, so a label given only its `font` still changes.
async function arrive(entry: FontFileEntry): Promise<void> {
	try { await entry.loaded; } catch (e) {}
}

// The entry of the font at `url`, held once more; each call is paired with a releaseFont. A load
// after a failed one tries again under the same FontId, so labels already in it take the font.
export function loadFont(url: string): FontFileEntry {
	const found = entries.hold(url);
	if (found !== null) { return found; }
	const known = ids.get(url);
	const font = known ?? awaitedFont();
	if (known === null) { ids.set(url, font); }
	const entry = entries.add(new FontFileEntry(url, font));
	const _arriving = arrive(entry);
	return entry;
}

export function releaseFont(entry: FontFileEntry): void { entries.release(entry); }
