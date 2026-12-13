// Void Asset — an image file's bytes and pixels, for the entries and checks that read one.

import { Buffer } from "std/core/buffer";
import { readFileBytes as readFile } from "std/fs";
import { decodeImage } from "./image";
import { Pixels } from "./imageTypes";

// A file that is not there or does not decode stops the program: the callers are demos and
// checks whose asset ships beside them.
export function readFileBytes(path: string): Buffer {
	const read = readFile(path);
	if (!read.ok) { throw new Error(`cannot read ${path}: ${read.error.message}`); }
	return read.value;
}

export function loadImageFile(path: string): Pixels {
	const decoded = decodeImage(readFileBytes(path));
	if (!decoded.ok) { throw new Error(`cannot decode ${path}: ${decoded.error}`); }
	return decoded.value;
}
