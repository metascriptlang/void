// A frame's runs: the batches of the opaque list whose instances the GPU chooses, cut on the CPU.
import { DrawRun, RunItem, RunRecord } from "./kernels";
import { DepthPyramid, empty } from "./levels";
import { BufferId, NO_BUFFER } from "../../gpu/handles";
import { vec4f } from "../../shader/std";
import { Vec3 } from "../../math/math3d";
import { Bounds3D, center, isEmpty } from "../bounds";
import { DrawContext, DrawItem, MESH_INSTANCE_STRIDE, RecordedRows } from "../draw";
import { ItemCulls, sameBatchBins } from "../itemCull";

export const RECORD_BYTES: int64 = 20;
export const ROW_BYTES: int32 = MESH_INSTANCE_STRIDE * 4;
// The early and the late pass, each with rows and a record of its own a run.
export const PHASES: int32 = 2;

// `runOf[b]` is the run of the list's batch b, -1 for one the CPU's rows draw, `taken[i]` whether
// the batch of the list's place i has one, and `leads[r]` the place of run r's first item.
export interface OcclusionRuns {
	items: Vec<RunItem>;
	runs: Vec<DrawRun>;
	records: Vec<RunRecord>;
	runOf: Vec<int32>;
	taken: Vec<boolean>;
	leads: Vec<int32>;
	itemBuffer: BufferId;
	rowBuffer: BufferId;
	runBuffer: BufferId;
	recordBuffer: BufferId;
	// What the first test turned down, and how many.
	rejectedBuffer: BufferId;
	tallyBuffer: BufferId;
	pyramid: DepthPyramid;
	itemCapacity: int32;
	runCapacity: int32;
	generation: int32;
}

export function create(this typeof OcclusionRuns): OcclusionRuns {
	return {
		items: [], runs: [], records: [], runOf: [], taken: [], leads: [],
		itemBuffer: NO_BUFFER, rowBuffer: NO_BUFFER, runBuffer: NO_BUFFER, recordBuffer: NO_BUFFER,
		rejectedBuffer: NO_BUFFER, tallyBuffer: NO_BUFFER, pyramid: DepthPyramid.empty(),
		itemCapacity: 0, runCapacity: 0, generation: 0,
	};
}

function boxed(item: Readonly<DrawItem>, context: DrawContext): boolean {
	const range = item.range;
	return (range === null || range.base == 0) &&
		item.skin === null && item.skinGeometry === null && item.morph === null &&
		context.meshes[item.mesh.index].isIndexed() &&
		!context.meshes[item.mesh.index].hasNothingToDraw() &&
		!context.meshData[item.mesh.index].bounds.isEmpty();
}

function runFor(
	item: Readonly<DrawItem>, context: DrawContext, first: int32, count: int32,
): DrawRun {
	const bounds: Bounds3D = context.meshData[item.mesh.index].bounds;
	const middle: Vec3 = bounds.center();
	const half: Vec3 = (bounds.max - bounds.min).scaled(0.5);
	return {
		center: vec4f(middle.x, middle.y, middle.z, 1.0), half: vec4f(half.x, half.y, half.z, 0.0),
		first: first as uint32, count: count as uint32, spareX: 0, spareY: 0,
	};
}

function recordFor(item: Readonly<DrawItem>, context: DrawContext): RunRecord {
	const range = item.range;
	const indices: int32 =
		range === null ? context.meshes[item.mesh.index].elementCount() : range.count;
	return {
		indexCount: indices as uint32, instances: { value: 0 }, firstIndex: 0, baseVertex: 0,
		firstInstance: 0,
	};
}

// Cuts a list as passList/draw.ms does, `bins[i]` being the bin of `order[i]`'s row, and gives a
// run to each batch whose material `takes` admits.
export function cut(
	this set: OcclusionRuns,
	context: DrawContext,
	order: Readonly<Span<int32>>,
	bins: Readonly<Span<int32>>,
	culls: ItemCulls,
	items: Readonly<Span<DrawItem>>,
	takes: (material: int32) => boolean,
): void {
	set.items.shrink(0);
	set.runs.shrink(0);
	set.records.shrink(0);
	set.runOf.shrink(0);
	set.taken.shrink(0);
	set.leads.shrink(0);
	const count: int32 = order.length as int32;
	let i: int32 = 0;
	while (i < count) {
		const bin: int32 = bins[i];
		const lead: int32 = order[i];
		let end: int32 = i + 1;
		while (end < count && culls.sameBatchBins(bin, bins[end])) { end = end + 1; }
		const taken: boolean =
			culls.bins[bin].alone && boxed(items[lead], context) &&
			takes(items[lead].material.index);
		for (let k = i; k < end; k++) { set.taken.push(taken); }
		if (taken) {
			const run: int32 = set.runs.length as int32;
			set.runs.push(
				runFor(items[lead], context, (set.items.length as int32) * PHASES, end - i));
			for (let p = 0; p < PHASES; p++) { set.records.push(recordFor(items[lead], context)); }
			for (let k = i; k < end; k++) {
				set.items.push({ slot: order[k] as uint32, run: run as uint32 });
			}
			set.runOf.push(run);
			set.leads.push(i);
		} else {
			set.runOf.push(-1);
		}
		i = end;
	}
}

// The rows and the record one pass has for run `at`, for a draw of its lead's mesh.
export function recorded(
	this set: Readonly<OcclusionRuns>, at: int32, late: boolean,
): RecordedRows {
	const run: DrawRun = set.runs[at];
	const first: int32 = (run.first as int32) + (late ? run.count as int32 : 0);
	return {
		rows: set.rowBuffer, rowOffset: first * ROW_BYTES, records: set.recordBuffer,
		offset: ((at * PHASES + (late ? 1 : 0)) as int64) * RECORD_BYTES,
	};
}
