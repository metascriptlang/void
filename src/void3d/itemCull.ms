// Bevy's extracted render-side record (84e2d2c bevy_pbr/src/render/mesh.rs:1952-1975, written only
// for changed entities) for culling: one compact row per draw item, so the per-frame walk reads
// a 16-byte sphere an item instead of the 184-byte DrawItem, and the rest of the row only for
// the items the sphere keeps. collectVisibleCulled reads it.

import { Mat4, Vec3, Vec4, vec4 } from "../math/math3d";
import { Bounds3D, isEmpty, center } from "./bounds";
import { MESH_INSTANCE_STRIDE } from "./draw/gpuMesh";
import { MeshId, MaterialId } from "./draw/handles";
import { DrawItem, alone } from "./draw/item";
import { writeItemRow } from "./draw/rows";
import { MeshData } from "./meshData";

export struct ItemCull {
	mesh: int32;
	material: int32;
	pair: int32;
	bin: int32;
	order: int32;
	listedLod: boolean;
}

// A row's world sphere: its centre in x, y, z and its radius in w; NO_SPHERE when the row is
// culled item by item.
const NO_SPHERE: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: -1.0 };

export function bySphere(sphere: Vec4): boolean {
	return sphere.w >= 0.0;
}

// Bevy's retained bin key (84e2d2c bevy_pbr/src/material.rs:1193-1388, Opaque3dBatchSetKey and
// Opaque3dBinKey), made of what sortByMaterial and sameBatch read of an item: rows of one bin sort
// together and, when `alone`, draw as one batch. Indices and generations, not stores, as
// sameBatch compares them; `next` chains the bins of one mesh and material index.
export struct ItemBin {
	mesh: int32;
	meshGeneration: int32;
	material: int32;
	materialGeneration: int32;
	ranged: boolean;
	base: int32;
	count: int32;
	order: int32;
	notReceiver: boolean;
	morphed: boolean;
	alone: boolean;
	next: int32;
}

// A mesh and material some rows draw, checked once a frame for all of them; `rows` counts them.
export struct ItemPair {
	mesh: MeshId;
	material: MaterialId;
	rows: int32;
}

// `rows[i]` describes item i as the owner last wrote it and `spheres[i]` its world sphere;
// `bounds[m]` is the bounds of mesh m every row with a sphere was built from, so a frame whose
// mesh bounds differ culls those rows item by item.
// A row whose item is a plain mesh draw (no range, skin, instances or LOD) names its pair, whose
// checks are the item's; `itemChecks` counts the other rows, which need the per-item checks.
// `lods` lists, ascending, every row whose item was written with a LOD pick.
// `changed` lists the slots whose world row was written since residentRows.ms last uploaded them,
// each once (`marked`), in the order they were written.
// `bins` holds every bin a row was ever written into, `binOf` the first of each mesh and material
// index; like `pairs`, a bin no row names stays for the next row of its key.
export interface ItemCulls {
	rows: Vec<ItemCull>;
	spheres: Vec<Vec4>;
	bounds: Vec<Bounds3D>;
	pairs: Vec<ItemPair>;
	pairOf: Map<uint64, int32>;
	itemChecks: int32;
	lods: Vec<int32>;
	bins: Vec<ItemBin>;
	binOf: Map<uint64, int32>;
	worldRows: Vec<float32>;
	changed: Vec<int32>;
	marked: Vec<boolean>;
}

export function create(this typeof ItemCulls): ItemCulls {
	return {
		rows: [], spheres: [], bounds: [], pairs: [], pairOf: new Map<uint64, int32>(), itemChecks: 0, lods: [],
		bins: [], binOf: new Map<uint64, int32>(), worldRows: [], changed: [], marked: [],
	};
}

export function sameBatchBins(this culls: ItemCulls, first: int32, bin: int32): boolean {
	if (first == bin) { return culls.bins[bin].alone; }
	const a: ItemBin = culls.bins[first];
	const b: ItemBin = culls.bins[bin];
	return a.alone && b.alone && a.mesh == b.mesh && a.meshGeneration == b.meshGeneration &&
		a.material == b.material && a.materialGeneration == b.materialGeneration &&
		a.ranged == b.ranged && a.base == b.base && a.count == b.count &&
		a.notReceiver == b.notReceiver && a.morphed == b.morphed;
}

export function clearItemCulls(this culls: ItemCulls): void {
	culls.rows.shrink(0);
	culls.spheres.shrink(0);
	culls.lods.shrink(0);
	for (let i = 0; i < (culls.bounds.length as int32); i++) { culls.bounds[i] = Bounds3D.empty(); }
	for (let i = 0; i < (culls.pairs.length as int32); i++) { culls.pairs[i].rows = 0; }
	culls.itemChecks = 0;
}

function plain(item: Readonly<DrawItem>): boolean {
	return item.lod === null && item.skin === null && item.skinGeometry === null &&
		item.instances === null && item.range === null && item.morph === null;
}

function sameIds(pair: Readonly<ItemPair>, item: Readonly<DrawItem>): boolean {
	return pair.mesh.store == item.mesh.store && pair.mesh.index == item.mesh.index &&
		pair.mesh.generation == item.mesh.generation &&
		pair.material.store == item.material.store &&
		pair.material.index == item.material.index &&
		pair.material.generation == item.material.generation;
}

// The pair `item` draws, -1 when it needs the per-item checks: a plain item whose indices name
// a pair still drawn under other generations is checked per item.
function pairFor(culls: ItemCulls, item: Readonly<DrawItem>): int32 {
	if (!plain(item)) { return -1; }
	const key: uint64 = (((item.material.index as uint32) as uint64) << 32) |
		((item.mesh.index as uint32) as uint64);
	const known = culls.pairOf.get(key);
	if (known === null) {
		const at: int32 = culls.pairs.length as int32;
		culls.pairs.push({ mesh: item.mesh, material: item.material, rows: 0 });
		culls.pairOf.set(key, at);
		return at;
	}
	if (sameIds(culls.pairs[known], item)) { return known; }
	if (culls.pairs[known].rows > 0) { return -1; }
	culls.pairs[known].mesh = item.mesh;
	culls.pairs[known].material = item.material;
	return known;
}

function binKey(item: Readonly<DrawItem>): ItemBin {
	const range = item.range;
	return {
		mesh: item.mesh.index, meshGeneration: item.mesh.generation,
		material: item.material.index, materialGeneration: item.material.generation,
		ranged: range !== null, base: range === null ? 0 : range.base,
		count: range === null ? 0 : range.count, order: item.order,
		notReceiver: item.notShadowReceiver, morphed: item.morph !== null, alone: alone(item),
		next: -1,
	};
}

function sameBin(a: Readonly<ItemBin>, b: Readonly<ItemBin>): boolean {
	return a.mesh == b.mesh && a.meshGeneration == b.meshGeneration && a.material == b.material &&
		a.materialGeneration == b.materialGeneration && a.ranged == b.ranged && a.base == b.base &&
		a.count == b.count && a.order == b.order && a.notReceiver == b.notReceiver &&
		a.morphed == b.morphed && a.alone == b.alone;
}

function binFor(culls: ItemCulls, item: Readonly<DrawItem>): int32 {
	const wanted: ItemBin = binKey(item);
	const key: uint64 = (((item.material.index as uint32) as uint64) << 32) |
		((item.mesh.index as uint32) as uint64);
	const head = culls.binOf.get(key);
	const at: int32 = culls.bins.length as int32;
	if (head === null) {
		culls.binOf.set(key, at);
		culls.bins.push(wanted);
		return at;
	}
	let bin: int32 = head;
	while (true) {
		if (sameBin(culls.bins[bin], wanted)) { return bin; }
		if (culls.bins[bin].next < 0) { break; }
		bin = culls.bins[bin].next;
	}
	culls.bins[bin].next = at;
	culls.bins.push(wanted);
	return at;
}

function sameBounds(a: Bounds3D, b: Bounds3D): boolean {
	return a.min.x == b.min.x && a.min.y == b.min.y && a.min.z == b.min.z &&
		a.max.x == b.max.x && a.max.y == b.max.y && a.max.z == b.max.z;
}

// Whether mesh `m`'s rows may be culled by their spheres this frame.
export function trusts(
	this culls: ItemCulls,
	m: int32,
	meshes: Readonly<Span<MeshData>>,
): boolean {
	return m < (meshes.length as int32) && !culls.bounds[m].isEmpty() &&
		sameBounds(culls.bounds[m], meshes[m].bounds);
}

// The radius bounds every plane's box radius of frustum.ms intersectsPlane: by Cauchy-Schwarz
// sum|n.c_i|h_i <= |n| |h| |M|_F, widened past float32 rounding, so a sphere refusal implies the
// box test's and the culled set stays the box test's.
function sphereOf(
	culls: ItemCulls,
	item: Readonly<DrawItem>,
	meshes: Readonly<Span<MeshData>>,
): Vec4 {
	const m: int32 = item.mesh.index;
	if (item.lod !== null || item.skin !== null || item.skinGeometry !== null ||
		item.instances !== null || item.morph !== null || item.collider !== null || m < 0 ||
		m >= (meshes.length as int32)) {
		return NO_SPHERE;
	}
	const bounds: Bounds3D = meshes[m].bounds;
	if (bounds.isEmpty()) { return NO_SPHERE; }
	while ((culls.bounds.length as int32) <= m) { culls.bounds.push(Bounds3D.empty()); }
	if (culls.bounds[m].isEmpty()) { culls.bounds[m] = bounds; }
	if (!sameBounds(culls.bounds[m], bounds)) { return NO_SPHERE; }
	const world: Mat4 = item.world;
	const half: Vec3 = (bounds.max - bounds.min).scaled(0.5);
	const frobenius: float64 =
		(world.m11 * world.m11 + world.m12 * world.m12 + world.m13 * world.m13 +
		world.m21 * world.m21 + world.m22 * world.m22 + world.m23 * world.m23 +
		world.m31 * world.m31 + world.m32 * world.m32 + world.m33 * world.m33) as float64;
	const extent: float64 = (half.x * half.x + half.y * half.y + half.z * half.z) as float64;
	const radius: float64 = Math.sqrt(extent * frobenius) * 1.001;
	if (!Number.isFinite(radius) || radius > 1.0e30) { return NO_SPHERE; }
	const middle: Vec3 = bounds.center() * world;
	return vec4(middle.x, middle.y, middle.z, radius as float32);
}

export function writeItemCull(
	this culls: ItemCulls,
	at: int32,
	item: Readonly<DrawItem>,
	meshes: Readonly<Span<MeshData>>,
): void {
	let listed: boolean = false;
	if (at < (culls.rows.length as int32)) {
		listed = culls.rows[at].listedLod;
		const old: int32 = culls.rows[at].pair;
		if (old < 0) {
			culls.itemChecks = culls.itemChecks - 1;
		} else {
			culls.pairs[old].rows = culls.pairs[old].rows - 1;
		}
	}
	if (!listed && item.lod !== null) {
		listLod(culls, at);
		listed = true;
	}
	const row: ItemCull = {
		mesh: item.mesh.index, material: item.material.index, pair: pairFor(culls, item),
		bin: binFor(culls, item), order: item.order, listedLod: listed,
	};
	if (row.pair < 0) {
		culls.itemChecks = culls.itemChecks + 1;
	} else {
		culls.pairs[row.pair].rows = culls.pairs[row.pair].rows + 1;
	}
	if (at == (culls.rows.length as int32)) {
		culls.rows.push(row);
		culls.spheres.push(NO_SPHERE);
	} else {
		culls.rows[at] = row;
	}
	const floats: int32 = (at + 1) * MESH_INSTANCE_STRIDE;
	while ((culls.worldRows.length as int32) < floats) { culls.worldRows.push(0.0); }
	while ((culls.marked.length as int32) <= at) { culls.marked.push(false); }
	culls.moveItemCull(at, item, meshes);
}

// writeItemCull for an item whose world matrix alone changed: it keeps its pair and its bin, as
// Bevy re-queues an entity for a new mesh or material and not for a new transform (451aa55b1
// bevy_pbr/src/material.rs:912-939).
export function moveItemCull(
	this culls: ItemCulls,
	at: int32,
	item: Readonly<DrawItem>,
	meshes: Readonly<Span<MeshData>>,
): void {
	culls.spheres[at] = sphereOf(culls, item, meshes);
	writeItemRow(culls.worldRows, at, item);
	if (!culls.marked[at]) {
		culls.marked[at] = true;
		culls.changed.push(at);
	}
}

function listLod(culls: ItemCulls, at: int32): void {
	culls.lods.push(at);
	let i: int32 = (culls.lods.length as int32) - 1;
	while (i > 0 && culls.lods[i - 1] > at) {
		culls.lods[i] = culls.lods[i - 1];
		i = i - 1;
	}
	culls.lods[i] = at;
}

// The sphere lies wholly behind `plane`, whose normal is `normalLength` long.
export function sphereBehind(plane: Vec4, normalLength: float32, sphere: Vec4): boolean {
	const distance: float32 = plane.x * sphere.x + plane.y * sphere.y + plane.z * sphere.z +
		plane.w;
	return distance < -(sphere.w * normalLength);
}

// The world matrix writeWorldRow kept for row `at`, its fourth column as Vec3 * Mat4 ignores it,
// so a box test over it reads the kept rows and never the item.
export function keptWorld(this culls: Readonly<ItemCulls>, at: int32): Mat4 {
	const base: int32 = at * MESH_INSTANCE_STRIDE;
	const rows: Readonly<Vec<float32>> = culls.worldRows;
	return {
		m11: rows[base], m21: rows[base + 1], m31: rows[base + 2], m41: rows[base + 3],
		m12: rows[base + 4], m22: rows[base + 5], m32: rows[base + 6], m42: rows[base + 7],
		m13: rows[base + 8], m23: rows[base + 9], m33: rows[base + 10], m43: rows[base + 11],
		m14: 0.0, m24: 0.0, m34: 0.0, m44: 1.0,
	};
}
