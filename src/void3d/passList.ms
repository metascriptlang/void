// Port of h3d.pass.PassList: the draw items one renderer pass draws, in drawing order.
//
// Heaps links PassObjects into a list that `filter` splits and `sort` reorders in place. Here
// a list holds indices into the frame's Span<DrawItem>: `collectVisible` keeps the items whose
// material is in the list's phase, in item order, `sortByMaterial` orders them as SortByMaterial
// does, by Pass.layer, then the item's render order, then its pipeline and texture, then its
// material, mesh and range, and `sortBackToFront` reorders them the way Renderer.depthSort does
// for the "alpha" pass. Each sort builds its keys per item and merge-sorts positions by them, so
// equal keys keep their order. The storage grows only when the item count does (a structural change), so a frame
// allocates nothing.

import {
	DrawContext,
	DrawItem,
	SceneTexture,
	programOf,
	drawnFor,
	drawBatchWith,
	drawItemWith,
	stageListRows,
	endListRows,
	stageRows,
	appendListRows,
	requireNoList,
	MESH_INSTANCE_STRIDE,
	appendSlots,
	drawKeptBatch,
	alone,
} from "./draw";
import { ResidentRows } from "./residentRows";
import { Feature, hasFeature } from "../gpu/feature";
import { TargetLayout } from "../gpu/target";
import { Material, UniformBlock } from "./material";
import { ProgramKey } from "./gpu3d";
import { sortKeyOf } from "./sortKey";
import { RenderState, bits } from "../gpu/state";
import { TextureId, isTexture } from "./texture";
import { center } from "./bounds";
import {
	STEP_DRAW_LOOP,
	STEP_STAGE_CUT,
	STEP_STAGE_ROWS,
	STEP_APPEND_ROWS,
	stepClock,
	endStep,
} from "./frameSteps";
import { ItemCulls, sameBatchBins } from "./itemCull";
import { Ranks, PassList, reserve } from "./passList/list";
import { place } from "./passList/collect";

export { PassList, forPhase } from "./passList/list";
export {
	CasterSet,
	collectCasters,
	filterFrustum,
	filterFrustumInto,
	collectVisible,
	collectVisibleCulled,
} from "./passList/collect";

// Float offsets of the view-projection column that yields clip z, in the camera block
// (shader3d.ms `VertexParams`, viewProj first): Heaps' cam._13, _23, _33, _43.
const CLIP_Z_X: int32 = 2;
const CLIP_Z_Y: int32 = 6;
const CLIP_Z_Z: int32 = 10;
const CLIP_Z_W: int32 = 14;

function clearRanks(ref table: Ranks, items: int32): void {
	let size: int32 = 16;
	while (size < 2 * items) { size = size * 2; }
	while ((table.keys.length as int32) < size) {
		table.keys.push(0);
		table.numbers.push(-1);
	}
	table.mask = size - 1;
	table.count = 0;
	for (let i = 0; i < size; i++) { table.numbers[i] = -1; }
}

function rankOf(ref table: Ranks, key: uint64): int32 {
	let at: int32 = (((((key >> 32) ^ key) * 2654435761) >> 16) & (table.mask as uint64)) as int32;
	while (table.numbers[at] >= 0) {
		if (table.keys[at] == key) { return table.numbers[at]; }
		at = (at + 1) & table.mask;
	}
	table.keys[at] = key;
	table.numbers[at] = table.count;
	table.count = table.count + 1;
	return table.numbers[at];
}

const KEY_BIAS: int64 = 2147483648;

function layerOrderKey(layer: int32, order: int32): uint64 {
	return ((((layer as int64) + KEY_BIAS) as uint64) << 32) |
		(((order as int64) + KEY_BIAS) as uint64);
}

function before(list: PassList, a: int32, b: int32): boolean {
	if (list.highs[a] != list.highs[b]) { return list.highs[a] < list.highs[b]; }
	if (list.lows[a] != list.lows[b]) { return list.lows[a] < list.lows[b]; }
	if (list.tails[a] != list.tails[b]) { return list.tails[a] < list.tails[b]; }
	return list.ends[a] < list.ends[b];
}

// The last tie-breaks of every sort that groups: the material, then the mesh, then the range, so
// items drawn with the same batch key sit next to each other for drawPassList's sameBatch.
function groupKeys(ref list: PassList, at: int32, item: Readonly<DrawItem>): void {
	list.tails[at] = (((item.material.index as uint32) as uint64) << 32) |
		((item.mesh.index as uint32) as uint64);
	const range = item.range;
	list.ends[at] = range === null ? 0 : (((range.base as uint32) as uint64) << 32) |
		((range.count as uint32) as uint64);
}

function noGroupKeys(ref list: PassList, at: int32): void {
	list.tails[at] = 0;
	list.ends[at] = 0;
}

// Reorders the list by (highs, lows), ascending, equal keys in their present order: a bottom-up
// merge of positions that takes the right run only when it is strictly before the left.
function orderByKeys(ref list: PassList): void {
	const count: int32 = list.count;
	reserve(list, count);
	for (let i = 0; i < count; i++) { list.positions[i] = i; }
	let width: int32 = 1;
	while (width < count) {
		let start: int32 = 0;
		while (start < count) {
			const middle: int32 = start + width < count ? start + width : count;
			const end: int32 = start + 2 * width < count ? start + 2 * width : count;
			let left: int32 = start;
			let right: int32 = middle;
			for (let at = start; at < end; at++) {
				if (left < middle && (right >= end ||
					!before(list, list.positions[right], list.positions[left]))) {
					list.spare[at] = list.positions[left];
					left = left + 1;
				} else {
					list.spare[at] = list.positions[right];
					right = right + 1;
				}
			}
			start = start + 2 * width;
		}
		for (let i = 0; i < count; i++) { list.positions[i] = list.spare[i]; }
		width = width * 2;
	}
	for (let i = 0; i < count; i++) { list.spare[i] = list.indices[list.positions[i]]; }
	for (let i = 0; i < count; i++) { list.indices[i] = list.spare[i]; }
	for (let i = 0; i < count; i++) { list.spare[i] = list.bins[list.positions[i]]; }
	for (let i = 0; i < count; i++) { list.bins[i] = list.spare[i]; }
	for (let i = 0; i < count; i++) { list.spareDepths[i] = list.depths[list.positions[i]]; }
	for (let i = 0; i < count; i++) { list.depths[i] = list.spareDepths[i]; }
	for (let i = 0; i < count; i++) { list.spare[i] = list.layers[list.positions[i]]; }
	for (let i = 0; i < count; i++) { list.layers[i] = list.spare[i]; }
	for (let i = 0; i < count; i++) { list.spare[i] = list.orders[list.positions[i]]; }
	for (let i = 0; i < count; i++) { list.orders[i] = list.spare[i]; }
}

function depthOf(item: Readonly<DrawItem>, camera: Readonly<Span<float32>>): float32 {
	let x: float32 = item.world.m41;
	let y: float32 = item.world.m42;
	let depth: float32 = item.world.m43;
	const geometry = item.skinGeometry;
	if (geometry !== null) {
		const middle = geometry.bounds.center();
		x = middle.x; y = middle.y; depth = middle.z;
	}
	let z: float32 = x * camera[CLIP_Z_X] + y * camera[CLIP_Z_Y] +
		depth * camera[CLIP_Z_Z] + camera[CLIP_Z_W];
	let w: float32 = x * camera[3] + y * camera[7] + depth * camera[11] + camera[15];
	return w > 0.0 ? z / w : -z / w;
}

// Renderer.depthSort, back to front: lower layers first, then lower render orders, then
// farthest first; items at the same layer, order and depth keep their order.
export function sortBackToFront(
	ref list: PassList,
	items: Readonly<Span<DrawItem>>,
	camera: Readonly<Span<float32>>,
): void {
	reserve(list, list.count);
	for (let i = 0; i < list.count; i++) {
		let depth: float32 = depthOf(items[list.indices[i]], camera);
		if (depth == 0.0) { depth = 0.0; }
		list.depths[i] = depth;
		list.highs[i] = layerOrderKey(list.layers[i], list.orders[i]);
		list.lows[i] = (~(sortKeyOf(depth) as uint64)) & 0xFFFFFFFF;
		noGroupKeys(list, i);
	}
	orderByKeys(list);
}

// The layer and render order alone, item order kept inside both: for a list whose draws
// commute with each other's state, and for one with no program to group by.
export function sortByLayer(ref list: PassList): void {
	reserve(list, list.count);
	for (let i = 0; i < list.count; i++) {
		list.highs[i] = layerOrderKey(list.layers[i], list.orders[i]);
		list.lows[i] = 0;
		noGroupKeys(list, i);
	}
	orderByKeys(list);
}

// The shadow casters, grouped by material, mesh and range with nothing else ordering them: depth
// writes commute, so only the batches matter.
export function sortCasters(ref list: PassList, items: Readonly<Span<DrawItem>>): void {
	reserve(list, list.count);
	for (let i = 0; i < list.count; i++) {
		list.highs[i] = 0;
		list.lows[i] = 0;
		groupKeys(list, i, items[list.indices[i]]);
	}
	orderByKeys(list);
}

// SortByMaterial: lower layers first, then lower render orders (void3d's own key, before any
// material's), then the items of one pipeline (its program and render state), then those of
// one texture, then of one material, one mesh and one range, which SortByMaterial leaves in
// item order and drawPassList's neighbour batching needs together.
// Pipelines and textures are numbered by first appearance in the list, as SortByMaterial numbers
// its shaders and textures, so a group sits where its first item was.
// `drawn` is indexed like `materials`.
export function sortByMaterial(
	ref list: PassList,
	items: Readonly<Span<DrawItem>>,
	drawn: Readonly<Span<ProgramKey>>,
	materials: Readonly<Span<Material>>,
): void {
	reserve(list, list.count);
	clearRanks(list.pipelines, list.count);
	clearRanks(list.textures, list.count);
	for (let i = 0; i < list.count; i++) {
		const index: int32 = list.indices[i];
		const state: RenderState = { ...materials[items[index].material.index].pass };
		const image: TextureId = materials[items[index].material.index].texture;
		const pipeline: uint64 =
			(((items[index].programOf(drawn).bits() as uint32) as uint64) << 32) |
			(state.bits() as uint64);
		const texture: uint64 = image.isTexture() ? ((image.index as uint32) as uint64) + 1 : 0;
		list.highs[i] = layerOrderKey(list.layers[i], list.orders[i]);
		list.lows[i] = (((rankOf(list.pipelines, pipeline) as uint32) as uint64) << 32) |
			((rankOf(list.textures, texture) as uint32) as uint64);
		groupKeys(list, i, items[index]);
	}
	orderByKeys(list);
}

function sameKeys(list: PassList, a: int32, b: int32): boolean {
	return list.highs[a] == list.highs[b] && list.lows[a] == list.lows[b] &&
		list.tails[a] == list.tails[b] && list.ends[a] == list.ends[b];
}

export function sortByBins(
	ref list: PassList,
	ref bins: PassList,
	culls: ItemCulls,
	drawn: Readonly<Span<ProgramKey>>,
	materials: Readonly<Span<Material>>,
): void {
	while ((bins.binCounts.length as int32) < (culls.bins.length as int32)) {
		bins.binCounts.push(0);
		bins.binGroups.push(0);
	}
	bins.count = 0;
	for (let i = 0; i < list.count; i++) {
		const bin: int32 = list.bins[i];
		if (bins.binCounts[bin] == 0) { place(bins, bin, 0, 0, -1); }
		bins.binCounts[bin] = bins.binCounts[bin] + 1;
	}
	reserve(bins, bins.count);
	clearRanks(bins.pipelines, bins.count);
	clearRanks(bins.textures, bins.count);
	for (let t = 0; t < bins.count; t++) {
		const bin: int32 = bins.indices[t];
		const m: int32 = culls.bins[bin].material;
		const state: RenderState = { ...materials[m].pass };
		const image: TextureId = materials[m].texture;
		const program: ProgramKey = drawnFor(
			drawn[m], culls.bins[bin].notReceiver, culls.bins[bin].morphed);
		const pipeline: uint64 =
			(((program.bits() as uint32) as uint64) << 32) | (state.bits() as uint64);
		const texture: uint64 = image.isTexture() ? ((image.index as uint32) as uint64) + 1 : 0;
		bins.layers[t] = materials[m].layer;
		bins.orders[t] = culls.bins[bin].order;
		bins.highs[t] = layerOrderKey(bins.layers[t], bins.orders[t]);
		bins.lows[t] = (((rankOf(bins.pipelines, pipeline) as uint32) as uint64) << 32) |
			((rankOf(bins.textures, texture) as uint32) as uint64);
		bins.tails[t] = (((m as uint32) as uint64) << 32) |
			((culls.bins[bin].mesh as uint32) as uint64);
		bins.ends[t] = culls.bins[bin].ranged ?
			(((culls.bins[bin].base as uint32) as uint64) << 32) |
			((culls.bins[bin].count as uint32) as uint64) : 0;
	}
	orderByKeys(bins);
	while ((bins.groupEnds.length as int32) < bins.count) { bins.groupEnds.push(0); }
	let group: int32 = -1;
	let next: int32 = 0;
	for (let t = 0; t < bins.count; t++) {
		if (t == 0 || !sameKeys(bins, bins.positions[t - 1], bins.positions[t])) {
			group = group + 1;
			bins.groupEnds[group] = next;
		}
		const bin: int32 = bins.indices[t];
		bins.binGroups[bin] = group;
		next = next + bins.binCounts[bin];
		bins.binCounts[bin] = 0;
	}
	reserve(list, list.count);
	for (let i = 0; i < list.count; i++) {
		const g: int32 = bins.binGroups[list.bins[i]];
		list.spare[bins.groupEnds[g]] = list.indices[i];
		list.positions[bins.groupEnds[g]] = list.bins[i];
		bins.groupEnds[g] = bins.groupEnds[g] + 1;
	}
	for (let i = 0; i < list.count; i++) { list.indices[i] = list.spare[i]; }
	for (let i = 0; i < list.count; i++) { list.bins[i] = list.positions[i]; }
	let from: int32 = 0;
	for (let t = 0; t < bins.count; t++) {
		const g: int32 = bins.binGroups[bins.indices[t]];
		if (t + 1 < bins.count && bins.binGroups[bins.indices[t + 1]] == g) { continue; }
		for (let i = from; i < bins.groupEnds[g]; i++) {
			list.layers[i] = bins.layers[t];
			list.orders[i] = bins.orders[t];
		}
		from = bins.groupEnds[g];
	}
}

export function stageBinnedRows(
	context: DrawContext,
	order: Readonly<Span<int32>>,
	bins: Readonly<Span<int32>>,
	culls: ItemCulls,
): void {
	cutBinnedRows(context, order, bins, culls);
	appendListRows(context, order.length as int32);
}

// `bins[i]` is the bin of `order[i]`'s row, as collectVisibleCulled placed it.
export function cutBinnedRows(
	context: DrawContext,
	order: Readonly<Span<int32>>,
	bins: Readonly<Span<int32>>,
	culls: ItemCulls,
): void {
	context.requireNoList("stageBinnedRows");
	const count: int32 = order.length as int32;
	let stepStart: float64 = stepClock();
	cutBins(context, bins, culls);
	stepStart = endStep(STEP_STAGE_CUT, stepStart);
	stageRows(context, count);
	let row: int32 = 0;
	while (row < count) {
		let end: int32 = row + 1;
		while (end < count && order[end] == order[end - 1] + 1) { end = end + 1; }
		const from: int32 = order[row] * MESH_INSTANCE_STRIDE - row * MESH_INSTANCE_STRIDE;
		for (let f = row * MESH_INSTANCE_STRIDE; f < end * MESH_INSTANCE_STRIDE; f++) {
			context.rows[f] = culls.worldRows[from + f];
		}
		row = end;
	}
	const _rows: float64 = endStep(STEP_STAGE_ROWS, stepStart);
}

// The batches over `bins` into the context's listCounts: neighbours whose bins sameBatchBins pairs.
function cutBins(context: DrawContext, bins: Readonly<Span<int32>>, culls: ItemCulls): void {
	const count: int32 = bins.length as int32;
	let i: int32 = 0;
	while (i < count) {
		const first: int32 = bins[i];
		let end: int32 = i + 1;
		while (end < count && culls.sameBatchBins(first, bins[end])) { end = end + 1; }
		context.listCounts.push(end - i);
		i = end;
	}
}

// cutBinnedRows for rows kept on the GPU (residentRows.ms): the same batches, and in place of each
// instance's 64-byte world row its row's index into the kept rows, which the vertex stage reads
// (Bevy's 8-byte work item per visible entity, gpu_preprocessing.rs:2228-2310). `indices` is
// the instance stream; endListRows ends the cut.
export function cutBinnedIndices(
	context: DrawContext,
	order: Readonly<Span<int32>>,
	bins: Readonly<Span<int32>>,
	culls: ItemCulls,
	ref indices: Vec<uint32>,
): void {
	context.requireNoList("cutBinnedIndices");
	cutBins(context, bins, culls);
	const count: int32 = order.length as int32;
	while ((indices.length as int32) < count) { indices.push(0); }
	for (let i = 0; i < count; i++) { indices[i] = order[i] as uint32; }
}

// Output.draw: the collected items, in the list's order, into the current pass, each with its
// program (programOf over `drawn`, which is indexed like the context's materials) and its pass.
// Neighbours that differ only in their world matrices draw as one batch, whose instances keep the
// list's order. With `culls`, `bins[i]` is the bin of `order[i]`'s row and the bins cut the
// batches, so a batch's items are not read again to check it.
export function drawPassList(
	context: DrawContext,
	order: Readonly<Span<int32>>,
	bins: Readonly<Span<int32>>,
	items: Readonly<Span<DrawItem>>,
	drawn: Readonly<Span<ProgramKey>>,
	targets: TargetLayout,
	globals: Readonly<Span<UniformBlock>>,
	scene: SceneTexture,
	culls: ItemCulls | null = null,
	resident: ResidentRows | null = null,
): void {
	if (culls !== null && resident !== null && hasFeature(Feature.VertexStorage)) {
		drawKeptList(context, order, bins, items, drawn, targets, globals, scene, culls, resident);
		return;
	}
	if (culls === null) {
		stageListRows(context, items, order);
	} else {
		stageBinnedRows(context, order, bins, culls);
	}
	const drawStart: float64 = stepClock();
	let i: int32 = 0;
	for (let batch = 0; batch < (context.listCounts.length as int32); batch++) {
		const index: int32 = order[i];
		const program: ProgramKey = items[index].programOf(drawn);
		const pass: RenderState = context.materials[items[index].material.index].pass;
		const end: int32 = i + context.listCounts[batch];
		if (end - i == 1) {
			drawItemWith(context, items[index], program, pass, targets, globals, scene);
		} else {
			drawBatchWith(context, items, order[i..end], program, pass,
				targets, globals, scene, culls !== null);
		}
		i = end;
	}
	endListRows(context);
	const _drawn: float64 = endStep(STEP_DRAW_LOOP, drawStart);
}

// drawPassList over the rows kept on the GPU: one slot per instance in place of its row, each
// batch drawn by its key's LitResident program; a key with none keeps its rows.
function drawKeptList(
	context: DrawContext,
	order: Readonly<Span<int32>>,
	bins: Readonly<Span<int32>>,
	items: Readonly<Span<DrawItem>>,
	drawn: Readonly<Span<ProgramKey>>,
	targets: TargetLayout,
	globals: Readonly<Span<UniformBlock>>,
	scene: SceneTexture,
	culls: ItemCulls,
	resident: ResidentRows,
): void {
	if (resident.capacity < (culls.rows.length as int32)) {
		console.log(`void3d: ${culls.rows.length} cull rows and ${resident.capacity} kept rows; ` +
			"prepareFrame uploads every row before the lists draw");
		unreachable;
	}
	let stepStart: float64 = stepClock();
	cutBinnedIndices(context, order, bins, culls, resident.slots);
	stepStart = endStep(STEP_STAGE_ROWS, stepStart);
	const count: int32 = order.length as int32;
	const base: int32 = count == 0 ? 0 : appendSlots(context, resident.slots[0..count]);
	stepStart = endStep(STEP_APPEND_ROWS, stepStart);
	let i: int32 = 0;
	for (let batch = 0; batch < (context.listCounts.length as int32); batch++) {
		const index: int32 = order[i];
		const program: ProgramKey = items[index].programOf(drawn);
		const pass: RenderState = context.materials[items[index].material.index].pass;
		const end: int32 = i + context.listCounts[batch];
		const kept: ProgramKey | null = alone(items[index]) ? program.residentOf() : null;
		if (kept !== null) {
			drawKeptBatch(context, items[index], end - i, base + i * 4, kept, pass,
				targets, globals, scene, resident.buffer);
		} else if (end - i == 1) {
			drawItemWith(context, items[index], program, pass, targets, globals, scene);
		} else {
			drawBatchWith(context, items, order[i..end], program, pass,
				targets, globals, scene, true);
		}
		i = end;
	}
	endListRows(context);
	const _drawn: float64 = endStep(STEP_DRAW_LOOP, stepStart);
}
