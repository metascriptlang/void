import { FaceError, syntheticFace } from "../face";
import { DEFAULT_PATH, defaultBytesHeld } from "./defaultFile";
import { loadFaceFile, loadedFace, summaryAtPath } from "./files";

struct Synthetic {
	base: int32;
	bold: boolean;
	italic: boolean;
	face: int32;
}

let synthetics: Vec<Synthetic> = [];

export function faceAtPath(path: string, collectionIndex: int32 = 0): Result<int32, FaceError> {
	const known = loadedFace(path, collectionIndex);
	if (known != null) { return known; }
	// A family resolved to the default face before its file arrived is asked again once it has.
	if (path.equals(DEFAULT_PATH) && !defaultBytesHeld()) {
		return Result.err(FaceError.Unreadable);
	}
	return loadFaceFile(path, collectionIndex);
}

function styled(face: int32, bold: boolean, italic: boolean): Result<int32, FaceError> {
	if (!bold && !italic) { return Result.ok(face); }
	for (const s of synthetics) {
		if (s.base == face && s.bold == bold && s.italic == italic) { return Result.ok(s.face); }
	}
	const synthetic: int32 = try syntheticFace(face, bold, italic);
	synthetics.push({ base: face, bold, italic, face: synthetic });
	return Result.ok(synthetic);
}

export function styledAt(
	path: string, collectionIndex: int32, bold: boolean, italic: boolean,
): Result<int32, FaceError> {
	const face: int32 = try faceAtPath(path, collectionIndex);
	return styled(face, bold, italic);
}

export function osOpens(path: string, collectionIndex: int32): boolean {
	const summary = summaryAtPath(path, collectionIndex);
	if (!summary.ok || !summary.value.osOutlines || summary.value.drawable) { return true; }
	return faceAtPath(path, collectionIndex).ok;
}
