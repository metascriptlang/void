// A document's decode as a thread beside the frame runs it: a thread of the pool natively (gltfLoad.ms),
// a Worker of the page in a browser (gltfWorker.ms).

import { GltfInputs, GltfMaterialImport, bufferUris, describe, openDocument, readDocument } from "./gltf";
import { GltfCrossing, owned } from "./gltfCrossing";
import { dracoCodec } from "./gltfPackedMesh";
import { meshoptCodec } from "./gltfPackedView";
import { ktx2Codec } from "../assets/ktx2";

// Why the document cannot be read, else the buffer files it names when it was handed none, else all of it.
export struct Pooled {
	why: string;
	buffers: string[];
	crossing: GltfCrossing | null;
}

export function pooled(
	bytes: Readonly<Span<uint8>>, url: string, materials: GltfMaterialImport, inputs: Readonly<GltfInputs>,
): Pooled {
	const opened = openDocument(bytes, url);
	if (!opened.ok) { return { why: opened.error.describe(), buffers: [], crossing: null }; }
	const buffers = inputs.files === null ? bufferUris(opened.value, inputs.meshopt) : [];
	if (buffers.length > 0) { return { why: "", buffers: buffers, crossing: null }; }
	let read = readDocument(opened.value, bytes, url, materials, inputs);
	if (!read.ok) { return { why: read.error.describe(), buffers: [], crossing: null }; }
	return { why: "", buffers: [], crossing: owned(read.value) };
}

// The codecs turned on in this program, each by the name its module gives it and a line end.
export function codecs(): string {
	let named = "";
	for (const codec of [meshoptCodec(), dracoCodec(), ktx2Codec()]) {
		if (codec !== null) { named += codec + "\n"; }
	}
	return named;
}
