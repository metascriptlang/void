// The program of a page's Worker that decodes glTF: what a thread of the pool runs natively, for the
// documents gltfWorkers.ms sends. The packaging step builds it and ships it beside a page that names it
// (loader/shipAssets.ms), with the codecs that page turned on.

import { WireWriter, wireWrite } from "../loader/wire";
import { GltfFile, GltfImages, GltfMaterialImport, gltfInputs } from "./gltf";
import { codecs, pooled } from "./gltfPooled";
import {
	voidGltfAnswer, voidGltfAskedMaterials, voidGltfAskedParts, voidGltfAskedSize, voidGltfAskedTake, voidGltfGive,
	voidGltfServe,
} from "./gltfWorker.h";

// As a page's own (host/gpu.wms): emscripten's 64 KB would overflow into the heap without a trap.
@passL("-sSTACK_SIZE=1048576");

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

function asked(part: int32): Vec<uint8> {
	const size = voidGltfAskedSize(part);
	let bytes: Vec<uint8> = new Array(size);
	if (size > 0) { voidGltfAskedTake(part, bytes[0]); }
	return move bytes;
}

@exportName("voidGltfWork")
export function work(): void {
	const parts = voidGltfAskedParts();
	const url = asked(0).asString();
	const bytes = asked(1);
	let files: Vec<GltfFile> = [];
	for (let part = 2; part < parts; part += 2) { files.push({ name: asked(part).asString(), bytes: asked(part + 1) }); }
	const inputs = gltfInputs(files.length > 0 ? files : null, GltfImages.Left);
	const done = pooled(bytes, url, voidGltfAskedMaterials() as GltfMaterialImport, inputs);
	const out = new WireWriter((from: Readonly<Ptr<uint8>>, size: int32): void => { voidGltfGive(from[0], size); });
	wireWrite(out, done);
	voidGltfAnswer(out.numbers[0], out.numbers.length as int32);
}

voidGltfServe(codecs());
