import { at } from "std/serialize/json/accessors";
import { JsonValue } from "std/serialize/json/types";
import { Mat4, composeTransform, decomposed, inverseAffine } from "../../math/math3d";
import { GltfError, countOf } from "../gltfJson";
import { GltfLevels, levelsFrom, namedLevels, writtenLevels } from "../gltfLevels";
import { GltfData, GltfTransform } from "./data";
import { GltfDiagnostic, gltfFailure } from "./diagnostic";

// Whether `node` and all under it can change together: nothing bends, and no level stands within.
function changesWhole(data: Readonly<GltfData>, node: int32, depth: int32): boolean {
	if (depth > data.nodes.length || node < 0 || node >= data.nodes.length) { return true; }
	if (data.nodes[node].skin !== null || data.nodes[node].morph !== null) { return false; }
	for (const child of data.nodes[node].children) {
		if (data.nodes[child].levels !== null || !changesWhole(data, child, depth + 1)) { return false; }
	}
	return true;
}

// `node` placed under `parent` where the file places it beside it.
function placedUnder(parent: GltfTransform, node: GltfTransform): Result<GltfTransform, GltfError> {
	const outer: Mat4 = composeTransform(parent.position, parent.rotation, parent.scale);
	const own: Mat4 = composeTransform(node.position, node.rotation, node.scale);
	const moved = (own * outer.inverseAffine()).decomposed();
	if (!moved.ok) { return Result.err(GltfError.BadNode); }
	return Result.ok({
		position: moved.value.position, rotation: moved.value.rotation, scale: moved.value.scale,
	});
}

function takeLower(
	ref data: GltfData, ref lower: Vec<boolean>, finest: int32, levels: GltfLevels,
): boolean {
	for (const node of levels.nodes) {
		if (node < 0 || node >= data.nodes.length || node == finest) { return false; }
		lower[node] = true;
	}
	data.nodes[finest].levels = levels;
	return true;
}

function withoutLower(nodes: Readonly<Span<int32>>, lower: Readonly<Span<boolean>>): Vec<int32> {
	let kept: Vec<int32> = [];
	for (const node of nodes) {
		if (node < 0 || node >= lower.length || !lower[node]) { kept.push(node); }
	}
	return move kept;
}

// Each lower level leaves the place the file gives it and stands under the node it is a level of. A
// model that cannot change whole draws its finest level alone.
export function placeLevels(
	ref data: GltfData, written: JsonValue, source: string,
): Result<void, GltfDiagnostic> {
	const count: int32 = countOf(written);
	let lower: Vec<boolean> = new Array(data.nodes.length as int32);
	let names: Vec<string> = [];
	for (const node of data.nodes) { names.push(node.name); }
	for (let i = 0; i < count; i++) {
		let cause: string = "";
		const levels = writtenLevels(written.at(i), cause);
		if (!levels.ok) {
			return Result.err(gltfFailure(levels.error, source, `$.nodes[${i}]`, names[i], cause));
		}
		const named: GltfLevels | null = levels.value;
		if (named !== null && !takeLower(data, lower, i, named)) {
			return Result.err(gltfFailure(GltfError.BadReference, source, `$.nodes[${i}]`, names[i],
				"MSFT_lod names a node that is not another of the document's"));
		}
	}
	for (let parent = -1; parent < count; parent++) {
		const siblings: Vec<int32> = [...(parent < 0 ? data.sceneRoots : data.nodes[parent].children)];
		for (const node of siblings) {
			if (node < 0 || node >= data.nodes.length) { return Result.ok(null); }
		}
		for (const group of namedLevels(siblings, names)) {
			if (data.nodes[group.finest].levels !== null || lower[group.finest]) { continue; }
			const _taken: boolean = takeLower(data, lower, group.finest, levelsFrom(group.lower, []));
		}
	}
	data.sceneRoots = withoutLower(data.sceneRoots, lower);
	for (let i = 0; i < data.nodes.length; i++) {
		data.nodes[i].children = withoutLower(data.nodes[i].children, lower);
	}
	for (let i = 0; i < count; i++) {
		const levels: GltfLevels | null = data.nodes[i].levels;
		if (levels === null) { continue; }
		let whole: boolean = !lower[i] && changesWhole(data, i, 0);
		for (const node of levels.nodes) { whole = whole && changesWhole(data, node, 0); }
		if (!whole) { data.nodes[i].levels = null; continue; }
		for (const node of levels.nodes) {
			const local = placedUnder(data.nodes[i].local, data.nodes[node].local);
			if (!local.ok) {
				return Result.err(gltfFailure(local.error, source, `$.nodes[${node}]`, names[node],
					"this level of detail is sheared against the finest one"));
			}
			data.nodes[node].local = local.value;
			data.nodes[i].children.push(node);
		}
	}
	return Result.ok(null);
}
