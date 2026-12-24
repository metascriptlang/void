import { stop } from "../stop";
import { DrawItem, localBounds } from "../draw";
import { Material, Phase, ShadowCasting } from "../material";
import { MeshData } from "../meshData";
import { Frustum3D, inFrustum, intersectsBounds } from "../frustum";
import { identity } from "../../math/math3d";
import { isEmpty } from "../bounds";
import { ItemCulls, trusts } from "../itemCull";
import { VisibleRange } from "../visibleRange";
import { cullRanges } from "../cullFanOut";
import { PassList, reserve } from "./list";

// Which casters a shadow map's pass draws: every one, or by their material's staticShadows.
export enum CasterSet {
	All,
	StaticOnly,
	DynamicOnly,
}

function takes(set: CasterSet, isStatic: boolean): boolean {
	return match (set) {
		CasterSet.All => true,
		CasterSet.StaticOnly => isStatic,
		CasterSet.DynamicOnly => !isStatic,
	};
}

// The "shadow" pass list: the items whose material casts, in item order.
export function collectCasters(
	ref list: PassList,
	items: Readonly<Span<DrawItem>>,
	materials: Readonly<Span<Material>>,
	set: CasterSet = CasterSet.All,
): void {
	reserve(list, items.length as int32);
	let count: int32 = 0;
	for (let i = 0; i < (items.length as int32); i++) {
		const material: int32 = items[i].material.index;
		if (materials[material].castShadows != ShadowCasting.Off && !items[i].notShadowCaster &&
			takes(set, materials[material].staticShadows)) {
			list.indices[count] = i;
			list.layers[count] = materials[material].layer;
			list.orders[count] = items[i].order;
			count = count + 1;
		}
	}
	list.count = count;
}

function visibleIn(
	item: Readonly<DrawItem>,
	meshes: Readonly<Span<MeshData>>,
	frustum: Frustum3D,
): boolean {
	const geometry = item.skinGeometry;
	const collider = item.collider;
	if (collider !== null) { return !item.lodCulled && collider.inFrustum(frustum); }
	if (item.instances !== null) { return !item.lodCulled; }
	return !item.lodCulled && (geometry === null ?
		frustum.intersectsBounds(item.localBounds(meshes), item.world) :
		frustum.intersectsBounds(geometry.bounds, identity()));
}

export function filterFrustum(
	ref list: PassList,
	items: Readonly<Span<DrawItem>>,
	meshes: Readonly<Span<MeshData>>,
	frustum: Frustum3D,
): int32 {
	let count: int32 = 0;
	let excluded: int32 = 0;
	for (let i = 0; i < list.count; i++) {
		let index: int32 = list.indices[i];
		if (visibleIn(items[index], meshes, frustum)) {
			list.indices[count] = index;
			list.layers[count] = list.layers[i];
			list.orders[count] = list.orders[i];
			count = count + 1;
		} else {
			excluded = excluded + 1;
		}
	}
	list.count = count;
	return excluded;
}

export function filterFrustumInto(
	ref list: PassList,
	from: PassList,
	items: Readonly<Span<DrawItem>>,
	meshes: Readonly<Span<MeshData>>,
	frustum: Frustum3D,
): int32 {
	reserve(list, from.count);
	let count: int32 = 0;
	for (let i = 0; i < from.count; i++) {
		const index: int32 = from.indices[i];
		if (visibleIn(items[index], meshes, frustum)) {
			list.indices[count] = index;
			list.layers[count] = from.layers[i];
			list.orders[count] = from.orders[i];
			count = count + 1;
		}
	}
	list.count = count;
	return from.count - count;
}

export function place(
	ref list: PassList,
	index: int32,
	layer: int32,
	order: int32,
	bin: int32,
): void {
	if (list.count == (list.indices.length as int32)) {
		list.indices.push(index);
		list.bins.push(bin);
		list.depths.push(0.0);
		list.layers.push(layer);
		list.orders.push(order);
	} else {
		list.indices[list.count] = index;
		list.bins[list.count] = bin;
		list.layers[list.count] = layer;
		list.orders[list.count] = order;
	}
	list.count = list.count + 1;
}

// PassList.init + filter in Heaps' emitRec walk: one read of the items fills every phase's list
// with the visible items whose material draws in it (a shadow-only caster draws in none), and
// returns how many the frustum excluded.
export function collectVisible(
	ref opaque: PassList,
	ref alpha: PassList,
	ref additive: PassList,
	ref decal: PassList,
	ref decalAfterToneMap: PassList,
	ref beforeToneMap: PassList,
	ref afterToneMap: PassList,
	ref overlay: PassList,
	items: Readonly<Span<DrawItem>>,
	materials: Readonly<Span<Material>>,
	meshes: Readonly<Span<MeshData>>,
	frustum: Frustum3D,
): int32 {
	opaque.count = 0;
	alpha.count = 0;
	additive.count = 0;
	decal.count = 0;
	decalAfterToneMap.count = 0;
	beforeToneMap.count = 0;
	afterToneMap.count = 0;
	overlay.count = 0;
	let excluded: int32 = 0;
	for (let i = 0; i < (items.length as int32); i++) {
		const material: int32 = items[i].material.index;
		if (materials[material].castShadows == ShadowCasting.Only) { continue; }
		if (!visibleIn(items[i], meshes, frustum)) {
			excluded = excluded + 1;
			continue;
		}
		const layer: int32 = materials[material].layer;
		const order: int32 = items[i].order;
		match (materials[material].phase) {
			Phase.Opaque => place(opaque, i, layer, order, -1),
			Phase.Alpha => place(alpha, i, layer, order, -1),
			Phase.Additive => place(additive, i, layer, order, -1),
			Phase.Decal => place(decal, i, layer, order, -1),
			Phase.DecalAfterToneMap => place(decalAfterToneMap, i, layer, order, -1),
			Phase.BeforeToneMap => place(beforeToneMap, i, layer, order, -1),
			Phase.AfterToneMap => place(afterToneMap, i, layer, order, -1),
			Phase.Overlay => place(overlay, i, layer, order, -1),
		};
	}
	return excluded;
}

function stopOnRowCount(rows: int32, items: int32): void {
	stop(`${rows} cull rows for ${items} items; the rows describe the items their ` +
		"owner's refresh wrote");
}

// collectVisible over `culls`, the rows its items' owner wrote (itemCull.ms): a row with a sphere
// of a trusted mesh is refused by its sphere first and, when the sphere survives, by its box over
// the world the rows kept (keptWorld), so it never reads its item; any other row is culled as
// collectVisible culls it. When every sphere's mesh is trusted and no material is shadow-only, a
// refused sphere counts as excluded before the rest of its row is read, so the walk over every
// item reads 16 bytes of each. Each kept index carries its row's bin. `trusted` is scratch.
export function collectVisibleCulled(
	ref opaque: PassList,
	ref alpha: PassList,
	ref additive: PassList,
	ref decal: PassList,
	ref decalAfterToneMap: PassList,
	ref beforeToneMap: PassList,
	ref afterToneMap: PassList,
	ref overlay: PassList,
	items: Readonly<Span<DrawItem>>,
	materials: Readonly<Span<Material>>,
	meshes: Readonly<Span<MeshData>>,
	frustum: Frustum3D,
	culls: ItemCulls,
	ref trusted: Vec<boolean>,
): int32 {
	if ((culls.rows.length as int32) != (items.length as int32)) {
		stopOnRowCount(culls.rows.length as int32, items.length as int32);
	}
	opaque.count = 0;
	alpha.count = 0;
	additive.count = 0;
	decal.count = 0;
	decalAfterToneMap.count = 0;
	beforeToneMap.count = 0;
	afterToneMap.count = 0;
	overlay.count = 0;
	while ((trusted.length as int32) < (culls.bounds.length as int32)) { trusted.push(false); }
	let early: boolean = true;
	for (let m = 0; m < (culls.bounds.length as int32); m++) {
		trusted[m] = culls.trusts(m, meshes);
		if (!trusted[m] && !culls.bounds[m].isEmpty()) { early = false; }
	}
	for (let m = 0; m < (materials.length as int32); m++) {
		if (materials[m].castShadows == ShadowCasting.Only) { early = false; }
	}
	let shadowOnly: Vec<boolean> = [];
	for (let m = 0; m < (materials.length as int32); m++) {
		shadowOnly.push(materials[m].castShadows == ShadowCasting.Only);
	}
	let excluded: int32 = 0;
	const ranges: VisibleRange[] = cullRanges(culls, frustum, trusted, shadowOnly, early);
	for (let r = 0; r < (ranges.length as int32); r++) {
		excluded = excluded + ranges[r].excluded;
		for (const entry of ranges[r].kept) {
			const i: int32 = entry < 0 ? -entry - 1 : entry;
			if (entry < 0 && !visibleIn(items[i], meshes, frustum)) {
				excluded = excluded + 1;
				continue;
			}
			const material: int32 = culls.rows[i].material;
			const layer: int32 = materials[material].layer;
			const order: int32 = culls.rows[i].order;
			const bin: int32 = culls.rows[i].bin;
			match (materials[material].phase) {
				Phase.Opaque => place(opaque, i, layer, order, bin),
				Phase.Alpha => place(alpha, i, layer, order, bin),
				Phase.Additive => place(additive, i, layer, order, bin),
				Phase.Decal => place(decal, i, layer, order, bin),
				Phase.DecalAfterToneMap => place(decalAfterToneMap, i, layer, order, bin),
				Phase.BeforeToneMap => place(beforeToneMap, i, layer, order, bin),
				Phase.AfterToneMap => place(afterToneMap, i, layer, order, bin),
				Phase.Overlay => place(overlay, i, layer, order, bin),
			};
		}
	}
	return excluded;
}
