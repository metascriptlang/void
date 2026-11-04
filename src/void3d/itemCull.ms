// Bevy's extracted render-side record (84e2d2c bevy_pbr/src/render/mesh.rs:1952-1975, written only
// for changed entities) for culling: one compact row per draw item, so the per-frame walk reads
// 28 bytes an item instead of the 184-byte DrawItem. collectVisibleCulled reads it.

import { Mat4, Vec3, Vec4, vec3 } from "../math/math3d";
import { Bounds3D, isEmpty, center } from "./bounds";
import { DrawItem, MeshId, MaterialId } from "./draw";
import { MeshData } from "./meshData";

export struct ItemCull {
	center: Vec3;
	radius: float32;
	mesh: int32;
	material: int32;
	bySphere: boolean;
	pair: int32;
	listedLod: boolean;
}

// A mesh and material some rows draw, checked once a frame for all of them; `rows` counts them.
export struct ItemPair {
	mesh: MeshId;
	material: MaterialId;
	rows: int32;
}

// `rows[i]` describes item i as the owner last wrote it; `bounds[m]` is the bounds of mesh m every
// row with `bySphere` was built from, so a frame whose mesh bounds differ culls those rows item by
// item.
// A row whose item is a plain mesh draw (no range, skin, instances or LOD) names its pair, whose
// checks are the item's; `itemChecks` counts the other rows, which need the per-item checks.
// `lods` lists, ascending, every row whose item was written with a LOD pick.
export interface ItemCulls {
	rows: Vec<ItemCull>;
	bounds: Vec<Bounds3D>;
	pairs: Vec<ItemPair>;
	pairOf: Map<uint64, int32>;
	itemChecks: int32;
	lods: Vec<int32>;
}

export function create(this typeof ItemCulls): ItemCulls {
	return {
		rows: [], bounds: [], pairs: [], pairOf: new Map<uint64, int32>(), itemChecks: 0, lods: [],
	};
}

export function clearItemCulls(this culls: ItemCulls): void {
	while ((culls.rows.length as int32) > 0) { culls.rows.pop(); }
	while ((culls.lods.length as int32) > 0) { culls.lods.pop(); }
	for (let i = 0; i < (culls.bounds.length as int32); i++) { culls.bounds[i] = Bounds3D.empty(); }
	for (let i = 0; i < (culls.pairs.length as int32); i++) { culls.pairs[i].rows = 0; }
	culls.itemChecks = 0;
}

function plain(item: Readonly<DrawItem>): boolean {
	return item.lod === null && item.skin === null && item.skinGeometry === null &&
		item.instances === null && item.range === null;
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

function perItem(item: Readonly<DrawItem>): ItemCull {
	return {
		center: vec3(0.0, 0.0, 0.0), radius: 0.0, mesh: item.mesh.index,
		material: item.material.index, bySphere: false, pair: -1, listedLod: false,
	};
}

// The radius bounds every plane's box radius of frustum.ms intersectsPlane: by Cauchy-Schwarz
// sum|n.c_i|h_i <= |n| |h| |M|_F, widened past float32 rounding, so a sphere refusal implies the
// box test's and the culled set stays the box test's.
function rowOf(
	culls: ItemCulls,
	item: Readonly<DrawItem>,
	meshes: Readonly<Span<MeshData>>,
): ItemCull {
	const m: int32 = item.mesh.index;
	if (item.lod !== null || item.skin !== null || item.skinGeometry !== null ||
		item.instances !== null || m < 0 || m >= (meshes.length as int32)) {
		return perItem(item);
	}
	const bounds: Bounds3D = meshes[m].bounds;
	if (bounds.isEmpty()) { return perItem(item); }
	while ((culls.bounds.length as int32) <= m) { culls.bounds.push(Bounds3D.empty()); }
	if (culls.bounds[m].isEmpty()) { culls.bounds[m] = bounds; }
	if (!sameBounds(culls.bounds[m], bounds)) { return perItem(item); }
	const world: Mat4 = item.world;
	const half: Vec3 = (bounds.max - bounds.min).scaled(0.5);
	const frobenius: float64 =
		(world.m11 * world.m11 + world.m12 * world.m12 + world.m13 * world.m13 +
		world.m21 * world.m21 + world.m22 * world.m22 + world.m23 * world.m23 +
		world.m31 * world.m31 + world.m32 * world.m32 + world.m33 * world.m33) as float64;
	const extent: float64 = (half.x * half.x + half.y * half.y + half.z * half.z) as float64;
	const radius: float64 = Math.sqrt(extent * frobenius) * 1.001;
	if (!Number.isFinite(radius) || radius > 1.0e30) { return perItem(item); }
	return {
		center: bounds.center() * world, radius: radius as float32, mesh: m,
		material: item.material.index, bySphere: true, pair: -1, listedLod: false,
	};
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
		...rowOf(culls, item, meshes), pair: pairFor(culls, item), listedLod: listed,
	};
	if (row.pair < 0) {
		culls.itemChecks = culls.itemChecks + 1;
	} else {
		culls.pairs[row.pair].rows = culls.pairs[row.pair].rows + 1;
	}
	if (at == (culls.rows.length as int32)) {
		culls.rows.push(row);
	} else {
		culls.rows[at] = row;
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
export function sphereBehind(
	plane: Vec4,
	normalLength: float32,
	row: Readonly<ItemCull>,
): boolean {
	const distance: float32 = plane.x * row.center.x + plane.y * row.center.y +
		plane.z * row.center.z + plane.w;
	return distance < -(row.radius * normalLength);
}
