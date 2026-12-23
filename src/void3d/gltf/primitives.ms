import { JsonValue } from "std/serialize/json/types";
import { GltfError, arrayOf, countOf, isNull } from "../gltfJson";
import { NO_MESH, GltfData, identityTransform } from "./data";

export function primitivesOf(mesh: JsonValue): Result<JsonValue, GltfError> {
	const primitives: JsonValue = arrayOf(mesh, "primitives");
	if (isNull(primitives) || countOf(primitives) < 1) {
		return Result.err(GltfError.Unsupported);
	}
	return Result.ok(primitives);
}

// Where one glTF mesh's primitives sit in `GltfData.meshes`.
export struct PrimitiveRun {
	names: Vec<string>;
	first: int32;
	count: int32;
	morph: int32;
}

// three.js createUniqueName (GLTFLoader.js:3810-3819): a name's first use is itself, later uses
// add `_1`, `_2`, counted over the whole file. Only mesh names take part here; three.js counts
// node names in the same table.
export function uniqueName(repeats: Map<string, int32>, base: string): string {
	const previous = repeats.get(base);
	if (previous === null) {
		repeats.set(base, 0);
		return base;
	}
	const repeat: int32 = previous + 1;
	repeats.set(base, repeat);
	return `${base}_${repeat}`;
}

// A node of a mesh with several primitives keeps its transform and children and gains one child
// per primitive ahead of them, named as three.js names a mesh's primitives (createUniqueName,
// GLTFLoader.js:3817): the mesh's name, then `_1`, `_2`. A mesh index with no run is left past
// the end of `meshes`, where validateGltfGraph refuses it as BadNode.
export function placePrimitives(
	ref data: GltfData,
	runs: Readonly<Span<PrimitiveRun>>,
	first: int32,
): void {
	const meshCount: int32 = data.meshes.length as int32;
	for (let i = 0; i < first; i++) {
		const mesh: int32 = data.nodes[i].mesh;
		if (mesh < 0) { continue; }
		if (mesh >= (runs.length as int32)) {
			data.nodes[i].mesh = meshCount;
			continue;
		}
		const run: Readonly<PrimitiveRun> = runs[mesh];
		if (data.nodes[i].skin !== null) {
			for (let primitive = 0; primitive < run.count; primitive++) {
				data.nodes[i].skinMeshes.push(run.first + primitive);
			}
			data.nodes[i].mesh = NO_MESH;
			continue;
		}
		data.nodes[i].mesh = run.first;
		if (run.count == 1) { continue; }
		let children: Vec<int32> = [];
		for (let k = 0; k < run.count; k++) {
			children.push(data.nodes.length as int32);
			data.nodes.push({
				name: run.names[k],
				mesh: run.first + k,
				local: identityTransform(),
				children: [],
			});
		}
		for (const child of data.nodes[i].children) { children.push(child); }
		data.nodes[i].mesh = NO_MESH;
		data.nodes[i].children = children;
		data.nodes[i].primitives = run.count;
	}
}
