// What the entry of a glTF document and the one of an OBJ or FBX model do alike.

import { evictFile } from "../../loader/file";
import { LoadState } from "../../loader/load";
import { ImageEntry, imageCache } from "../../assets/imageLoad";
import { GltfData } from "../gltf";

// What its meshes take; its images count in their own cache.
export function meshBytes(data: Readonly<GltfData | null>): int64 {
	if (data === null) { return 0; }
	let bytes: int64 = 0;
	for (const mesh of data.meshes) {
		bytes += (mesh.vertices.length as int64) * 4 + (mesh.indices.length as int64) * 2;
	}
	return bytes;
}

// False while an image is on its way; the first that failed is named in an empty `missing`.
export function imagesArrived(images: ImageEntry[], ref missing: string): boolean {
	for (const image of images) {
		const state = image.loadState();
		if (state == LoadState.Pending) { return false; }
		if (state == LoadState.Failed && missing == "") {
			missing = `${image.url}: ${image.error}`;
		}
	}
	return true;
}

// The images inside a file go with it (Bevy replaces the labelled parts of a file,
// server/info.rs:452-470).
export function outdateFile(url: string): void {
	evictFile(url);
	imageCache().evictInside(url);
}

when (hcr || voidLiveAssets) {
	// Keeps in `named` that `document` names `file`, since a change of one changes the document
	// (Bevy loader_dependents, server/mod.rs:1957-1967).
	export function noteNamed(
		named: Map<string, string[]>, document: string, file: string,
	): void {
		const known = named.get(document);
		if (known === null) { named.set(document, [file]); return; }
		if (!known.includes(file)) { known.push(file); }
	}
}
