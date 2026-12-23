// The program of a page's Worker that decodes glTF: what a thread of the pool runs natively, for the
// documents gltfWorkers.ms sends. The packaging step builds it and ships it beside a page that names it
// (loader/shipAssets.ms), with the codecs that page turned on.

import { wireWrite } from "../loader/wire";
import { answerWriter, askedPart, sendAnswer } from "../loader/workerServe";
import { voidAskedNumber, voidAskedParts, voidServe } from "../loader/workerServe.h";
import { GltfFile, GltfImages, GltfMaterialImport, gltfInputs } from "./gltf";
import { codecs, pooled } from "./gltfPooled";

when (voidGltfMeshopt) {
	import { useMeshopt } from "./meshopt";
	useMeshopt();
}
when (voidGltfDraco) {
	import { useDraco } from "./draco";
	useDraco();
}
// The Worker only chooses the KTX2 image; the page reads it.
when (voidGltfBasis) {
	import { decodeKtx2With } from "../assets/ktx2";
	decodeKtx2With(null, "gltfWorker.ms -d:voidGltfBasis");
}

// Sent: the import of materials; then the document's URL, its bytes, and the name and the bytes of each
// buffer file.
@exportName("voidWork")
export function work(): void {
	const parts = voidAskedParts();
	const url = askedPart(0).asString();
	const bytes = askedPart(1);
	let files: Vec<GltfFile> = [];
	for (let part = 2; part < parts; part += 2) { files.push({ name: askedPart(part).asString(), bytes: askedPart(part + 1) }); }
	const inputs = gltfInputs(files.length > 0 ? files : null, GltfImages.Left);
	const done = pooled(bytes, url, (voidAskedNumber(0) as int32) as GltfMaterialImport, inputs);
	const out = answerWriter();
	wireWrite(out, done);
	sendAnswer(out);
}

voidServe(codecs());
