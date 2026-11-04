import { translation } from "../math/math3d";
import {
	DrawContext, DrawItem, DrawRange, MeshId, MaterialId, MESH_INSTANCE_STRIDE, cutListRows,
	endListRows,
} from "../void3d/draw";
import { Material, Phase, ShadowCasting } from "../void3d/material";
import { TextureId } from "../void3d/texture";
import { Program, ProgramKey } from "../void3d/gpu3d";
import { RenderState, Face } from "../gpu/state";
import { Bounds3D } from "../void3d/bounds";
import { Frustum3D } from "../void3d/frustum";
import { MeshData } from "../void3d/meshData";
import {
	PassList, collectCasters, filterFrustum, filterFrustumInto, sortBackToFront, sortByLayer,
	sortByMaterial, sortCasters, sortByBins, cutBinnedRows, cutBinnedIndices,
} from "../void3d/passList";
import { ItemCulls, writeItemCull } from "../void3d/itemCull";
import { Stencil } from "../gpu/state";
import { collect } from "./drawHelpers";

const NONE: TextureId = { store: 0, index: 0, generation: 0 };

function textured(index: int32): TextureId {
	return { store: 1, index: index, generation: 1 };
}

function itemOf(material: int32, order: int32, z: float32): DrawItem {
	const mesh: MeshId = { store: 1, index: 0, generation: 1 };
	const made: MaterialId = { store: 1, index: material, generation: 1 };
	return {
		mesh: mesh, material: made, world: translation(0.0, 0.0, z), order: order, skin: null,
		skinGeometry: null, skinPalette: 0, range: null, instances: null,
	};
}

function materialOf(program: Program, culling: Face, texture: TextureId, layer: int32): Material {
	const plain: Material = Material.plain(
		program, RenderState.defaults().withCulling(culling), Phase.Opaque);
	return { ...plain, texture: texture, layer: layer };
}

// Material 0 and 1 differ in render state, 2 in program, 3 and 4 in texture only.
function materials(): Vec<Material> {
	return [
		materialOf(Program.Lit, Face.Back, NONE, 0),
		materialOf(Program.Lit, Face.None, NONE, 0),
		materialOf(Program.UnlitTextured, Face.Back, textured(1), 0),
		materialOf(Program.UnlitTextured, Face.Back, textured(2), 0),
		materialOf(Program.UnlitTextured, Face.Back, textured(1), 0),
		materialOf(Program.Lit, Face.Back, NONE, 5),
		materialOf(Program.Lit, Face.Back, NONE, -5),
	];
}

function programsOf(list: Readonly<Span<Material>>): Vec<ProgramKey> {
	let drawn: Vec<ProgramKey> = [];
	for (const material of list) { drawn.push(material.program); }
	return drawn;
}

function sorted(items: Vec<DrawItem>): PassList {
	const table: Vec<Material> = materials();
	let list: PassList = PassList.forPhase(Phase.Opaque);
	collect(list, items, table);
	sortByMaterial(list, items, programsOf(table), table);
	return list;
}

function indicesOf(list: PassList): Vec<int32> {
	let out: Vec<int32> = [];
	for (let i = 0; i < list.count; i++) { out.push(list.indices[i]); }
	return out;
}

function same(a: Vec<int32>, b: Vec<int32>): boolean {
	if (a.length != b.length) { return false; }
	for (let i = 0; i < (a.length as int32); i++) { if (a[i] != b[i]) { return false; } }
	return true;
}

function switches(list: PassList, items: Vec<DrawItem>): int32 {
	const table: Vec<Material> = materials();
	let count: int32 = 0;
	for (let i = 1; i < list.count; i++) {
		const a: Material = table[items[list.indices[i - 1]].material.index];
		const b: Material = table[items[list.indices[i]].material.index];
		if (a.program != b.program || a.pass != b.pass) { count = count + 1; }
	}
	return count;
}

test "an opaque list groups one pipeline together and keeps item order inside a group" {
	const items: Vec<DrawItem> = [
		itemOf(0, 0, 0.0), itemOf(1, 0, 0.0), itemOf(0, 0, 0.0),
		itemOf(1, 0, 0.0), itemOf(0, 0, 0.0), itemOf(1, 0, 0.0),
	];
	const list: PassList = sorted(items);
	assert same(indicesOf(list), [0, 2, 4, 1, 3, 5]);
	assert switches(list, items) == 1;
}

test "an opaque list groups a program, then a texture, the group of the first item first" {
	const items: Vec<DrawItem> = [
		itemOf(2, 0, 0.0), itemOf(0, 0, 0.0), itemOf(3, 0, 0.0), itemOf(2, 0, 0.0),
		itemOf(0, 0, 0.0), itemOf(4, 0, 0.0), itemOf(3, 0, 0.0),
	];
	const list: PassList = sorted(items);
	assert same(indicesOf(list), [0, 3, 5, 2, 6, 1, 4]);
}

function meshItem(material: int32, mesh: int32): DrawItem {
	return { ...itemOf(material, 0, 0.0), mesh: { store: 1, index: mesh, generation: 1 } };
}

test "two meshes collected A, B, A, B come out A, A, B, B" {
	const items: Vec<DrawItem> = [
		meshItem(0, 0), meshItem(0, 1), meshItem(0, 0), meshItem(0, 1),
	];
	assert same(indicesOf(sorted(items)), [0, 2, 1, 3]);
}

test "two materials sharing a program and a texture group by material, then mesh" {
	const items: Vec<DrawItem> = [
		meshItem(2, 0), meshItem(4, 0), meshItem(2, 1), meshItem(4, 1), meshItem(2, 0),
	];
	assert same(indicesOf(sorted(items)), [0, 4, 2, 1, 3]);
}

test "casters collected A, B, A, B draw A, A, B, B, whatever their layer and order" {
	const items: Vec<DrawItem> = [
		meshItem(0, 0), { ...meshItem(0, 1), order: 7 }, meshItem(0, 0), meshItem(0, 1),
	];
	let list: PassList = PassList.forPhase(Phase.Opaque);
	const casting: Vec<Material> = [{ ...materials()[0], castShadows: ShadowCasting.On }];
	collectCasters(list, items, casting);
	assert list.count == 4;
	sortCasters(list, items);
	assert same(indicesOf(list), [0, 2, 1, 3]);
}

function boundedMeshes(): Vec<MeshData> {
	const cube: Bounds3D = Bounds3D.fromValues(-0.25, -0.25, -0.25, 0.5, 0.5, 0.5);
	return [
		{ vertices: [], indices: [], bounds: cube },
		{ vertices: [], indices: [], bounds: cube },
	];
}

function casterAt(material: int32, mesh: int32, x: float32): DrawItem {
	return { ...meshItem(material, mesh), world: translation(x, 0.0, 0.5) };
}

function layersAsBefore(items: Vec<DrawItem>, centres: Vec<float32>): boolean {
	const casting: Vec<Material> = [
		{ ...materials()[0], castShadows: ShadowCasting.On },
		{ ...materials()[1], castShadows: ShadowCasting.On },
		{ ...materials()[2], castShadows: ShadowCasting.On },
	];
	const meshes: Vec<MeshData> = boundedMeshes();
	let kept: PassList = PassList.forPhase(Phase.Opaque);
	let layer: PassList = PassList.forPhase(Phase.Opaque);
	let old: PassList = PassList.forPhase(Phase.Opaque);
	collectCasters(kept, items, casting);
	sortCasters(kept, items);
	const total: int32 = kept.count;
	for (const centre of centres) {
		const frustum: Frustum3D = Frustum3D.fromMatrix(translation(-centre, 0.0, 0.0));
		collectCasters(old, items, casting);
		const oldExcluded: int32 = filterFrustum(old, items, meshes, frustum);
		sortCasters(old, items);
		const excluded: int32 = filterFrustumInto(layer, kept, items, meshes, frustum);
		if (!same(indicesOf(layer), indicesOf(old)) || excluded != oldExcluded ||
			kept.count != total) { return false; }
	}
	return true;
}

test "each layer's casters filtered from the once-sorted list equal the per-layer sort" {
	const items: Vec<DrawItem> = [
		casterAt(2, 0, 0.0), casterAt(0, 1, 1.0), casterAt(1, 0, 2.0), casterAt(0, 0, 3.0),
		casterAt(2, 1, 4.0), casterAt(1, 1, 0.5), casterAt(0, 0, 2.5), casterAt(2, 0, 5.0),
		casterAt(1, 0, 9.0), casterAt(0, 1, 3.5), casterAt(2, 0, 1.5), casterAt(1, 1, 4.5),
	];
	assert layersAsBefore(items, [0.0, 2.0, 4.0, 6.0]);
}

test "a material cast only in a later layer still orders that layer as the per-layer sort" {
	const items: Vec<DrawItem> = [
		casterAt(0, 0, 0.0), casterAt(1, 0, 0.1), casterAt(0, 1, 0.2), casterAt(1, 1, 0.3),
		casterAt(2, 1, 4.0), casterAt(0, 0, 4.1), casterAt(2, 0, 4.2), casterAt(1, 1, 4.3),
	];
	assert layersAsBefore(items, [0.0, 4.0]);
}

test "equal keys keep item order" {
	const items: Vec<DrawItem> = [itemOf(0, 3, 0.0), itemOf(0, 3, 1.0), itemOf(0, 3, -1.0)];
	assert same(indicesOf(sorted(items)), [0, 1, 2]);
}

test "a render order comes before the pipeline, and a layer before both" {
	const byOrder: Vec<DrawItem> = [itemOf(0, 1, 0.0), itemOf(1, 0, 0.0), itemOf(0, 0, 0.0)];
	assert same(indicesOf(sorted(byOrder)), [2, 1, 0]);
	const byLayer: Vec<DrawItem> = [
		itemOf(5, -9, 0.0), itemOf(0, 0, 0.0), itemOf(6, 9, 0.0), itemOf(0, 0, 0.0),
	];
	assert same(indicesOf(sorted(byLayer)), [2, 1, 3, 0]);
}

// Materials 2 and 4 share a pipeline and a texture, so they are one group.
function groupOf(material: int32): int32 {
	return material == 4 ? 2 : material;
}

test "a large opaque list sorts into one run per order, pipeline and texture" {
	let items: Vec<DrawItem> = [];
	let seed: int64 = 12345;
	for (let i = 0; i < 4000; i++) {
		seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
		items.push(itemOf(((seed >> 8) % 5) as int32, ((seed >> 16) % 3) as int32, 0.0));
	}
	const list: PassList = sorted(items);
	assert list.count == 4000;
	let runs: int32 = 0;
	for (let i = 0; i < list.count; i++) {
		const here: DrawItem = items[list.indices[i]];
		if (i == 0) {
			runs = 1;
			continue;
		}
		const last: DrawItem = items[list.indices[i - 1]];
		assert last.order <= here.order;
		if (last.order != here.order || groupOf(last.material.index) != groupOf(here.material.index)) {
			runs = runs + 1;
		}
		if (last.order == here.order && last.material.index == here.material.index) {
			assert list.indices[i - 1] < list.indices[i];
		}
	}
	assert runs == 12;
}

function insertionOracle(items: Vec<DrawItem>, table: Vec<Material>): Vec<int32> {
	let out: Vec<int32> = [];
	let depths: Vec<float32> = [];
	for (let i = 0; i < (items.length as int32); i++) {
		out.push(i);
		depths.push(items[i].world.m43);
	}
	for (let i = 1; i < (out.length as int32); i++) {
		const at: int32 = out[i];
		const depth: float32 = depths[i];
		const layer: int32 = table[items[at].material.index].layer;
		const order: int32 = items[at].order;
		let j: int32 = i - 1;
		while (j >= 0 && (table[items[out[j]].material.index].layer > layer ||
			(table[items[out[j]].material.index].layer == layer && (items[out[j]].order > order ||
				(items[out[j]].order == order && depths[j] < depth))))) {
			out[j + 1] = out[j];
			depths[j + 1] = depths[j];
			j = j - 1;
		}
		out[j + 1] = at;
		depths[j + 1] = depth;
	}
	return out;
}

function farToNear(): Vec<float32> {
	return [1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 1.0];
}

test "back to front gives the insertion order, ties and layers included, over 3000 items" {
	let items: Vec<DrawItem> = [];
	let seed: int64 = 777;
	for (let i = 0; i < 3000; i++) {
		seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
		const z: float32 = (((seed >> 8) % 7) as float32) - 3.0;
		items.push(itemOf(((seed >> 16) % 7) as int32, ((seed >> 24) % 3) as int32, z));
	}
	const table: Vec<Material> = materials();
	let list: PassList = PassList.forPhase(Phase.Opaque);
	collect(list, items, table);
	sortBackToFront(list, items, farToNear());
	assert same(indicesOf(list), insertionOracle(items, table));
}

test "a layer and order sort keeps item order inside equal keys, over 3000 items" {
	let items: Vec<DrawItem> = [];
	let seed: int64 = 99;
	for (let i = 0; i < 3000; i++) {
		seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
		items.push(itemOf(((seed >> 16) % 7) as int32, ((seed >> 24) % 3) as int32, 0.0));
	}
	const table: Vec<Material> = materials();
	let list: PassList = PassList.forPhase(Phase.Opaque);
	collect(list, items, table);
	sortByLayer(list);
	let flat: Vec<DrawItem> = [];
	for (const item of items) { flat.push({ ...item, world: translation(0.0, 0.0, 0.0) }); }
	assert same(indicesOf(list), insertionOracle(flat, table));
}

// Materials 7 and 8 receive shadows, so a non-receiver of theirs draws another pipeline; 8 and 9
// hold a stencil, which no sort key reads.
function binnedMaterials(): Vec<Material> {
	let table: Vec<Material> = materials();
	const lit: Material = materialOf(Program.Lit, Face.Back, NONE, 0);
	const shadowed: ProgramKey = lit.program.withShadowed();
	const stencilled: RenderState = lit.pass.withStencil(Stencil.defaults());
	table.push({ ...lit, program: shadowed });
	table.push({ ...lit, program: shadowed, pass: stencilled });
	table.push({ ...lit, pass: stencilled });
	return table;
}

function randomItem(ref seed: int64): DrawItem {
	seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
	const pick: int64 = seed >> 4;
	const ranges: Vec<DrawRange | null> = [null, null, { base: 0, count: 0 }, { base: 0, count: 3 }];
	const item: DrawItem =
		itemOf((pick % 10) as int32, ((pick >> 4) % 3) as int32, ((pick >> 16) % 50) as float32);
	return {
		...item,
		mesh: { store: 1, index: ((pick >> 6) % 2) as int32, generation: 1 + ((pick >> 8) % 2) as int32 },
		material: { ...item.material, generation: 1 + ((pick >> 9) % 2) as int32 },
		range: ranges[((pick >> 10) % 4) as int32],
		notShadowReceiver: ((pick >> 12) % 3) == 0,
		instances: ((pick >> 14) % 9) == 0 ?
			{ stream: { store: 1, index: 3, generation: 1 }, first: 0, count: 1 } : null,
	};
}

// Keeps about two items in three of `list`, by `seed`, as a frustum would.
function thinned(ref list: PassList, ref seed: int64): void {
	let count: int32 = 0;
	for (let i = 0; i < list.count; i++) {
		seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
		if (((seed >> 8) % 3) == 0) { continue; }
		list.indices[count] = list.indices[i];
		list.layers[count] = list.layers[i];
		list.orders[count] = list.orders[i];
		count = count + 1;
	}
	list.count = count;
}

// Each index's row bin, as collectVisibleCulled places it.
function placeBins(ref list: PassList, culls: ItemCulls): void {
	for (let i = 0; i < list.count; i++) { list.bins[i] = culls.rows[list.indices[i]].bin; }
}

function binsFollow(list: PassList, culls: ItemCulls): boolean {
	for (let i = 0; i < list.count; i++) {
		if (list.bins[i] != culls.rows[list.indices[i]].bin) { return false; }
	}
	return true;
}

function sameLists(a: PassList, b: PassList): boolean {
	if (a.count != b.count) { return false; }
	for (let i = 0; i < a.count; i++) {
		if (a.indices[i] != b.indices[i] || a.layers[i] != b.layers[i] ||
			a.orders[i] != b.orders[i]) { return false; }
	}
	return true;
}

test "the bins order a visible list as sortByMaterial does, across rewritten rows" {
	const table: Vec<Material> = binnedMaterials();
	const drawn: Vec<ProgramKey> = programsOf(table);
	const meshes: Vec<MeshData> = [];
	let items: Vec<DrawItem> = [];
	let culls: ItemCulls = ItemCulls.create();
	let seed: int64 = 4242;
	for (let i = 0; i < 3000; i++) {
		items.push(randomItem(seed));
		culls.writeItemCull(i, items[i], meshes);
	}
	let bins: PassList = PassList.forPhase(Phase.Opaque);
	for (let frame = 0; frame < 6; frame++) {
		let oracle: PassList = PassList.forPhase(Phase.Opaque);
		collect(oracle, items, table);
		thinned(oracle, seed);
		let binned: PassList = PassList.forPhase(Phase.Opaque);
		collect(binned, items, table);
		binned.count = 0;
		for (let i = 0; i < oracle.count; i++) {
			binned.indices[i] = oracle.indices[i];
			binned.layers[i] = oracle.layers[i];
			binned.orders[i] = oracle.orders[i];
			binned.count = binned.count + 1;
		}
		placeBins(binned, culls);
		sortByMaterial(oracle, items, drawn, table);
		sortByBins(binned, bins, culls, drawn, table);
		assert sameLists(binned, oracle);
		assert binsFollow(binned, culls);
		for (let k = 0; k < 300; k++) {
			seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
			const at: int32 = ((seed >> 8) % 3000) as int32;
			items[at] = randomItem(seed);
			culls.writeItemCull(at, items[at], meshes);
		}
	}
}

test "rows cut from the bins equal the item walk's cut and rows" {
	const context: DrawContext = DrawContext.withUniformCapacity(0);
	const table: Vec<Material> = binnedMaterials();
	const drawn: Vec<ProgramKey> = programsOf(table);
	const meshes: Vec<MeshData> = [];
	let items: Vec<DrawItem> = [];
	let culls: ItemCulls = ItemCulls.create();
	let seed: int64 = 515;
	for (let i = 0; i < 3000; i++) {
		items.push(randomItem(seed));
		culls.writeItemCull(i, items[i], meshes);
	}
	for (let frame = 0; frame < 4; frame++) {
		let list: PassList = PassList.forPhase(Phase.Opaque);
		collect(list, items, table);
		thinned(list, seed);
		sortByMaterial(list, items, drawn, table);
		const floats: int32 = list.count * MESH_INSTANCE_STRIDE;
		cutListRows(context, items, list.indices[0..list.count]);
		let counts: Vec<int32> = [];
		for (const n of context.listCounts) { counts.push(n); }
		let expected: Vec<float32> = [];
		for (let i = 0; i < floats; i++) { expected.push(context.rows[i]); }
		endListRows(context);
		placeBins(list, culls);
		cutBinnedRows(context, list.indices[0..list.count], list.bins[0..list.count], culls);
		let got: Vec<int32> = [];
		for (const n of context.listCounts) { got.push(n); }
		assert counts.length > 100 && same(got, counts);
		let differing: int32 = 0;
		for (let i = 0; i < floats; i++) {
			if (context.rows[i] != expected[i]) { differing = differing + 1; }
		}
		assert differing == 0;
		endListRows(context);
		for (let k = 0; k < 300; k++) {
			seed = (seed * 1103515245 + 12345) & 0x7FFFFFFF;
			const at: int32 = ((seed >> 8) % 3000) as int32;
			items[at] = randomItem(seed);
			culls.writeItemCull(at, items[at], meshes);
		}
	}
}

test "an index stream cut from the bins makes the staged rows' batches over the same worlds" {
	const context: DrawContext = DrawContext.withUniformCapacity(0);
	const table: Vec<Material> = binnedMaterials();
	const meshes: Vec<MeshData> = [];
	let items: Vec<DrawItem> = [];
	let culls: ItemCulls = ItemCulls.create();
	let seed: int64 = 77;
	for (let i = 0; i < 3000; i++) {
		items.push(randomItem(seed));
		culls.writeItemCull(i, items[i], meshes);
	}
	let list: PassList = PassList.forPhase(Phase.Opaque);
	collect(list, items, table);
	thinned(list, seed);
	sortByMaterial(list, items, programsOf(table), table);
	placeBins(list, culls);
	cutBinnedRows(context, list.indices[0..list.count], list.bins[0..list.count], culls);
	let counts: Vec<int32> = [];
	for (const n of context.listCounts) { counts.push(n); }
	let rows: Vec<float32> = [];
	for (let i = 0; i < list.count * MESH_INSTANCE_STRIDE; i++) { rows.push(context.rows[i]); }
	endListRows(context);
	let indices: Vec<uint32> = [];
	cutBinnedIndices(context, list.indices[0..list.count], list.bins[0..list.count], culls, indices);
	let got: Vec<int32> = [];
	for (const n of context.listCounts) { got.push(n); }
	endListRows(context);
	assert counts.length > 100 && same(got, counts);
	let differing: int32 = 0;
	for (let p = 0; p < list.count; p++) {
		const base: int32 = (indices[p] as int32) * MESH_INSTANCE_STRIDE;
		for (let f = 0; f < MESH_INSTANCE_STRIDE; f++) {
			if (culls.worldRows[base + f] != rows[p * MESH_INSTANCE_STRIDE + f]) {
				differing = differing + 1;
			}
		}
	}
	assert differing == 0;
}
