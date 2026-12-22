// Void Loader — a loaded file edited while the program runs is loaded again and its entry takes the
// new contents, so every holder shows them (Godot Resource::reload_from_file and copy_from,
// core/io/resource.cpp:234-276; Bevy's file_watcher). Present in a build with --hcr or
// -d:voidLiveAssets only: elsewhere no program checks a file twice.

import { LoadEntry, LoadState, LoadTable } from "./load";

when (hcr || voidLiveAssets) {
	import { forgetLoaded } from "./load";

	const CHECK_EVERY_MS: int32 = 250;

	interface LiveKind {
		// The URLs of the entries, or of the held ones only.
		sources: (heldOnly: boolean) => string[];
		reload: (url: string) => void;
		settle: () => void;
		clearIdle: () => void;
	}

	interface Replacing<T> {
		entry: T;
		fresh: T;
	}

	// The stamp a load read, and one seen since that has to stay the same for a second check, as a
	// writer may still be at work (Heaps LocalFileSystem.checkNext, lastCheck).
	interface Seen {
		read: string | null;
		next: string | null;
	}

	struct Listening {
		entry: LoadEntry;
		listener: () => void;
	}

	const kinds: LiveKind[] = [];
	const seen: Map<string, Seen> = new Map<string, Seen>();
	let listening: Listening[] = [];
	let checking = false;
	let sourceStamp: (url: string) => string | null = (url: string): string | null => null;
	let outdateFile: (url: string) => void = (url: string): void => {};

	// How a file's version is named ("" for one that is gone, null while that is not known), and how
	// the next load of a URL is told to ask for it again.
	export function checkWith(stamp: (url: string) => string | null, outdate: (url: string) => void): void {
		sourceStamp = stamp;
		outdateFile = outdate;
	}

	// `again` starts the load of an entry of the kind anew, held once and outside the table; `take`
	// moves what it loaded into the entry its holders have.
	export function keepLive<T extends LoadEntry>(
		table: LoadTable<T>,
		sources: (entry: T) => string[],
		again: (entry: T) => T,
		take: (entry: T, fresh: T) => void,
	): void {
		let replacing: Replacing<T>[] = [];
		kinds.push({
			sources: (heldOnly: boolean): string[] => {
				const urls: string[] = [];
				for (const entry of table.entries.values()) {
					if (heldOnly && entry.holders == 0) { continue; }
					for (const url of sources(entry)) { urls.push(url); }
				}
				return urls;
			},
			reload: (url: string): void => {
				const stale: T[] = [];
				for (const entry of table.entries.values()) {
					if (sources(entry).includes(url)) { stale.push(entry); }
				}
				for (const entry of stale) {
					if (entry.holders == 0) { table.evict(entry.url); continue; }
					const kept: Replacing<T>[] = [];
					for (const one of replacing) {
						if (one.entry === entry) { one.fresh.letGo(); } else { kept.push(one); }
					}
					kept.push({ entry: entry, fresh: again(entry) });
					replacing = kept;
				}
			},
			settle: (): void => {
				const waiting: Replacing<T>[] = [];
				for (const one of replacing) {
					const arrived = one.fresh.loadState();
					if (arrived == LoadState.Pending) { waiting.push(one); continue; }
					if (one.entry.holders > 0) {
						const current = table.peek(one.entry.url);
						if (current === null || current === one.fresh) { table.entries.set(one.entry.url, one.entry); }
						if (arrived == LoadState.Failed) {
							console.error(`${one.entry.url} changed and did not load (${one.fresh.error}); what was loaded before stays`);
						} else {
							take(one.entry, one.fresh);
							one.entry.state = LoadState.Ready;
							one.entry.error = "";
							forgetLoaded(one.entry);
							tellReloaded(one.entry);
						}
					}
					one.fresh.letGo();
				}
				replacing = waiting;
			},
			clearIdle: (): void => { table.clearIdle(); },
		});
	}

	function tellReloaded(entry: LoadEntry): void {
		listening = listening.filter((one: Listening): boolean => one.entry.holders > 0);
		for (const one of listening) {
			if (one.entry === entry) { one.listener(); }
		}
	}

	export function whenReloaded(this entry: LoadEntry, listener: () => void): void {
		listening.push({ entry: entry, listener: listener });
	}

	// Called as a load starts, so an edit right after it is seen.
	export function noteRead(url: string): void {
		const stamp = sourceStamp(url);
		seen.set(url, { read: stamp, next: stamp });
		if (!checking) {
			checking = true;
			setTimeout(checkFiles, CHECK_EVERY_MS);
		}
	}

	function checkFiles(): void {
		const urls = new Set<string>();
		for (const kind of kinds) {
			kind.settle();
			for (const url of kind.sources(false)) { urls.add(url); }
		}
		for (const url of [...urls.values()]) {
			const known = seen.get(url);
			const stamp = sourceStamp(url);
			if (known === null || stamp === null || stamp == "" || stamp == known.read) {
				if (known !== null && known.read === null) { known.read = stamp; }
				continue;
			}
			if (known.read === null) { known.read = stamp; continue; }
			if (known.next != stamp) { known.next = stamp; continue; }
			known.read = stamp;
			outdateFile(url);
			for (const kind of kinds) { kind.reload(url); }
		}
		// The checks end with the last holder, so a program that is done can exit; what nobody holds is
		// freed then, since nothing would notice its file change.
		checking = kinds.some((kind: LiveKind): boolean => kind.sources(true).length > 0);
		if (checking) { setTimeout(checkFiles, CHECK_EVERY_MS); return; }
		for (const kind of kinds) { kind.clearIdle(); }
	}
} else {
	// Runs `listener` each time the entry takes new contents, in a build that watches its files; for
	// what was made from the contents once, such as the nodes of a document.
	export function whenReloaded(this entry: LoadEntry, listener: () => void): void {}
}
