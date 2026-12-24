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
import { UniformBlock } from "./material";
import { ProgramKey } from "./gpu3d";
import { RenderState } from "../gpu/state";
import {
	STEP_DRAW_LOOP,
	STEP_STAGE_CUT,
	STEP_STAGE_ROWS,
	STEP_APPEND_ROWS,
	stepClock,
	endStep,
} from "./frameSteps";
import { ItemCulls, sameBatchBins } from "./itemCull";

export { PassList, forPhase } from "./passList/list";
export {
	CasterSet,
	collectCasters,
	filterFrustum,
	filterFrustumInto,
	collectVisible,
	collectVisibleCulled,
} from "./passList/collect";
export {
	sortBackToFront,
	sortByLayer,
	sortCasters,
	sortByMaterial,
	sortByBins,
} from "./passList/sort";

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
