// A model's decode as a thread of the pool runs it, as gltfPooled.ms is a glTF's.

import { GltfFile, GltfImages, GltfMaterialImport } from "../gltf";
import { GltfCrossing, owned } from "../gltfCrossing";
import { EmbeddedImage, ModelRead, ModelReaders } from "../modelDocument";
import { isFbx } from "../modelText";
import { objLibraries, readObj } from "../objModel";

// The page decodes an image an ASCII FBX spells as base64 too; elsewhere it is decoded with the
// model.
when (emcc) {
	const LEFT = GltfImages.Left;
} else {
	const LEFT = GltfImages.LeftUnlessInline;
}

// What a pool thread made of a model: why it cannot be read, else the material libraries it names
// when it was handed none, else all of it.
export struct PooledModel {
	why: string;
	libraries: string[];
	crossing: GltfCrossing | null;
	embedded: Vec<EmbeddedImage>;
	leftOut: string[];
}

function without(why: string, libraries: string[]): PooledModel {
	return { why: why, libraries: libraries, crossing: null, embedded: [], leftOut: [] };
}

export function pooledModel(
	bytes: Readonly<Span<uint8>>, url: string, materials: GltfMaterialImport,
	libraries: Readonly<Vec<GltfFile> | null>, readers: Readonly<ModelReaders>,
): PooledModel {
	if (isFbx(bytes)) {
		const fbx = readers.fbx;
		if (fbx === null) {
			return without(`${url}: it is an FBX; ` +
				"call useFbx() from src/void3d/fbx before loading it", []);
		}
		let model = fbx(bytes, url, materials, LEFT);
		return pooledRead(model);
	}
	if (libraries === null) {
		const named = objLibraries(bytes);
		if (named.length > 0) { return without("", named); }
	}
	let model = readObj(bytes, url, materials, LEFT, libraries ?? []);
	return pooledRead(model);
}

function pooledRead(ref model: Result<ModelRead, string>): PooledModel {
	if (!model.ok) { return without(model.error, []); }
	return {
		why: "", libraries: [], crossing: owned(model.value.read),
		embedded: model.value.embedded, leftOut: model.value.leftOut,
	};
}
