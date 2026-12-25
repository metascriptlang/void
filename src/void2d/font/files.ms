import {
	FaceBytesError,
	FaceError,
	FaceSummary,
	SfntError,
	colourBuilt,
	glyphIndex,
	holdFaceBytes,
	loadFace,
	peekFace,
	platformFacesBuilt,
	summaryCovers,
} from "../face";
import { FontError, Presentation } from "./types";

struct LoadedPath {
	path: string;
	collectionIndex: int32;
	face: Result<int32, FaceError>;
}

struct PeekedPath {
	path: string;
	collectionIndex: int32;
	summary: Result<FaceSummary, SfntError>;
}

let loadedPaths: Vec<LoadedPath> = [];
let peekedPaths: Vec<PeekedPath> = [];
let heldNames: Vec<string> = [];

export function loadedFace(
	path: string, collectionIndex: int32,
): Result<int32, FaceError> | null {
	for (const loaded of loadedPaths) {
		if (loaded.collectionIndex == collectionIndex && loaded.path.equals(path)) {
			return loaded.face;
		}
	}
	return null;
}

export function loadFaceFile(path: string, collectionIndex: int32): Result<int32, FaceError> {
	const face = loadFace(path, collectionIndex);
	loadedPaths.push({ path, collectionIndex, face });
	return face;
}

export function summaryAtPath(
	path: string, collectionIndex: int32 = 0,
): Result<FaceSummary, SfntError> {
	for (const peeked of peekedPaths) {
		if (peeked.collectionIndex == collectionIndex && peeked.path.equals(path)) {
			return peeked.summary;
		}
	}
	const summary = peekFace(path, collectionIndex);
	peekedPaths.push({ path, collectionIndex, summary });
	return summary;
}

export function coversAtPath(path: string, collectionIndex: int32, codepoint: int32): boolean {
	const face = loadedFace(path, collectionIndex);
	if (face != null && face.ok) { return glyphIndex(face.value, codepoint) != 0; }
	const summary = summaryAtPath(path, collectionIndex);
	return summary.ok && summaryCovers(summary.value, codepoint);
}

export function hasColour(summary: FaceSummary): boolean {
	return summary.colourBitmap || summary.colourLayers;
}

export function presentationOfPath(path: string, collectionIndex: int32 = 0): Presentation {
	const summary = summaryAtPath(path, collectionIndex);
	return summary.ok && hasColour(summary.value) ? Presentation.Emoji : Presentation.Text;
}

export function drawableAt(path: string, collectionIndex: int32): boolean {
	const summary = summaryAtPath(path, collectionIndex);
	return summary.ok && (summary.value.drawable ||
		(hasColour(summary.value) && colourBuilt()) ||
		(summary.value.osOutlines && platformFacesBuilt()));
}

export function pathRead(path: string): boolean {
	for (const loaded of loadedPaths) { if (loaded.path.equals(path)) { return true; } }
	for (const peeked of peekedPaths) { if (peeked.path.equals(path)) { return true; } }
	return false;
}

export function holdBytes(
	name: string, bytes: Readonly<Span<uint8>>,
): Result<void, FontError> {
	let known: boolean = false;
	for (const held of heldNames) { known = known || held.equals(name); }
	if (!known && pathRead(name)) { return Result.err(FontError.NameHeld); }
	const held = holdFaceBytes(name, bytes);
	if (held.ok) {
		if (!known) { heldNames.push(name); }
		return Result.ok(null);
	}
	if (held.error == FaceBytesError.NameHeld) { return Result.err(FontError.NameHeld); }
	return Result.err(FontError.NotLoaded);
}
