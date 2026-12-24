import { at } from "std/serialize/json/accessors";
import { JsonValue } from "std/serialize/json/types";
import { Mat4, composeTransform, decomposed, inverseAffine, writeTo } from "../../math/math3d";
import { GltfError, countOf } from "../gltfJson";
import { GltfLevels, levelsFrom, namedLevels, writtenLevels } from "../gltfLevels";
import { GltfData, GltfTransform, NO_MESH, identityTransform } from "./data";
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

const SHEAR_TOLERANCE: float32 = 0.00001;

// `node` placed under `parent` where the file places it beside it, or null when no transform does.
function placedUnder(parent: GltfTransform, node: GltfTransform): GltfTransform | null {
	const outer: Mat4 = composeTransform(parent.position, parent.rotation, parent.scale);
	const own: Mat4 = composeTransform(node.position, node.rotation, node.scale);
	const wanted: Mat4 = own * outer.inverseAffine();
	const moved = wanted.decomposed();
	if (!moved.ok) { return null; }
	const { position, rotation, scale } = moved.value;
	let asked: Vec<float32> = new Array(16);
	let made: Vec<float32> = new Array(16);
	wanted.writeTo(asked, 0);
	composeTransform(position, rotation, scale).writeTo(made, 0);
	const size: float32 = Math.hypot(scale.x, scale.y, scale.z) as float32;
	for (let at = 0; at < 12; at++) {
		if (!(Math.abs(asked[at] - made[at]) <= size * SHEAR_TOLERANCE)) { return null; }
	}
	return { position: position, rotation: rotation, scale: scale };
}

function without(nodes: Readonly<Span<int32>>, left: int32): Vec<int32> {
	let kept: Vec<int32> = [];
	for (const node of nodes) {
		if (node != left) { kept.push(node); }
	}
	return move kept;
}

function leavePlace(ref data: GltfData, node: int32): void {
	data.sceneRoots = without(data.sceneRoots, node);
	for (let i = 0; i < data.nodes.length; i++) {
		if (data.nodes[i].children.includes(node)) {
			data.nodes[i].children = without(data.nodes[i].children, node);
		}
	}
}

// Leaves `node` and what stands under it in their place for the tracks that move them, drawing
// nothing.
function drawNothing(ref data: GltfData, node: int32, depth: int32): void {
	if (depth > data.nodes.length || node < 0 || node >= data.nodes.length) { return; }
	data.nodes[node].mesh = NO_MESH;
	data.nodes[node].skin = null;
	data.nodes[node].skinMeshes = [];
	data.nodes[node].morph = null;
	data.nodes[node].light = null;
	data.nodes[node].variants = [];
	for (const child of data.nodes[node].children) { drawNothing(data, child, depth + 1); }
}

function drawEach(data: Readonly<GltfData>, nodes: Readonly<Span<int32>>): boolean {
	for (const node of nodes) {
		if (data.nodes[node].mesh == NO_MESH && data.nodes[node].primitives == 0) { return false; }
	}
	return true;
}

function changeWhole(data: Readonly<GltfData>, nodes: Readonly<Span<int32>>): boolean {
	for (const node of nodes) {
		if (!changesWhole(data, node, 0)) { return false; }
	}
	return true;
}

function isMoved(data: Readonly<GltfData>, node: int32): boolean {
	return data.animations.some((clip) => clip.tracks.some((track) => track.sourceNode == node));
}

// The node that draws the mesh of `index` and nothing else, so that what stands under `index` stays
// when the level changes.
export function meshAlone(ref data: GltfData, index: int32): int32 {
	const parts: int32 = data.nodes[index].primitives;
	if (data.nodes[index].children.length == parts) { return index; }
	const holder = data.nodes.length as int32;
	const children: Vec<int32> = data.nodes[index].children;
	data.nodes.push({
		name: data.nodes[index].name, mesh: data.nodes[index].mesh, variants: data.nodes[index].variants,
		local: identityTransform(), children: [...children[0..parts]], primitives: parts,
	});
	data.nodes[index].mesh = NO_MESH;
	data.nodes[index].variants = [];
	data.nodes[index].primitives = 0;
	data.nodes[index].children = [holder, ...children[parts..children.length]];
	return holder;
}

// hxd.fmt.hmd.Library.makePrimitive: a level by name is drawn at the finest one's place, whatever
// stands under the finest one stays, and its own node is left with nothing to draw.
function placeNamed(ref data: GltfData, finest: int32, levels: GltfLevels): void {
	data.nodes[finest].levels = null;
	const holder: int32 = meshAlone(data, finest);
	let drawn: Vec<int32> = [];
	for (const node of levels.nodes) {
		drawn.push(data.nodes.length as int32);
		data.nodes.push({
			name: data.nodes[node].name, mesh: data.nodes[node].mesh, light: data.nodes[node].light,
			variants: data.nodes[node].variants, local: identityTransform(),
			children: data.nodes[node].children, primitives: data.nodes[node].primitives,
		});
		data.nodes[node].children = [];
		data.nodes[node].primitives = 0;
		drawNothing(data, node, 0);
	}
	for (const node of drawn) { data.nodes[holder].children.push(node); }
	data.nodes[holder].levels = { ...levels, nodes: drawn };
}

// MSFT_lod's levels are whole nodes, each where the file places it.
function placeWritten(ref data: GltfData, finest: int32, levels: GltfLevels): boolean {
	if (!changesWhole(data, finest, 0)) { return false; }
	let places: Vec<GltfTransform> = [];
	for (const node of levels.nodes) {
		const place = placedUnder(data.nodes[finest].local, data.nodes[node].local);
		if (place === null || isMoved(data, node)) { return false; }
		places.push(place);
	}
	for (let i = 0; i < levels.nodes.length; i++) {
		const node: int32 = levels.nodes[i];
		leavePlace(data, node);
		data.nodes[node].local = places[i];
		data.nodes[finest].children.push(node);
	}
	return true;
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

// Places the lower levels of every model under its finest one. A model that cannot change whole draws
// its finest level alone.
export function placeLevels(
	ref data: GltfData, written: JsonValue, source: string,
): Result<void, GltfDiagnostic> {
	const count: int32 = countOf(written);
	let lower: Vec<boolean> = new Array(data.nodes.length as int32);
	let named: Vec<boolean> = new Array(data.nodes.length as int32);
	let names: Vec<string> = [];
	for (const node of data.nodes) { names.push(node.name); }
	for (let i = 0; i < count; i++) {
		let cause: string = "";
		const levels = writtenLevels(written.at(i), cause);
		if (!levels.ok) {
			return Result.err(gltfFailure(levels.error, source, `$.nodes[${i}]`, names[i], cause));
		}
		const own: GltfLevels | null = levels.value;
		if (own !== null && !takeLower(data, lower, i, own)) {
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
			named[group.finest] = drawEach(data, [group.finest, ...group.lower]);
			const _taken: boolean = takeLower(data, lower, group.finest, levelsFrom(group.lower, []));
		}
	}
	for (let i = 0; i < count; i++) {
		const levels: GltfLevels | null = data.nodes[i].levels;
		if (levels === null) { continue; }
		const bends: boolean = data.nodes[i].skin !== null || data.nodes[i].morph !== null;
		if (!lower[i] && !bends && changeWhole(data, levels.nodes)) {
			if (named[i]) { placeNamed(data, i, levels); continue; }
			if (placeWritten(data, i, levels)) { continue; }
		}
		data.nodes[i].levels = null;
		for (const node of levels.nodes) { drawNothing(data, node, 0); }
	}
	return Result.ok(null);
}
