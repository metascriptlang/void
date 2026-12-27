// The instances a view draws, chosen on the GPU: the row of each kept instance is copied behind the
// others of its batch and counted in the record that draws them, as Bevy's
// mesh_preprocess.wesl:350-398 (@451aa55b1) does. Bevy packs a batch's late rows behind its early
// ones and draws both by one record, whose first instance the GPU writes; here each pass has rows
// and a record of its own, because a vertex stage that reads vertex_index takes only records whose
// last three words are 0 (doorDrawCounted).

import {
	AtomicU32, Mat4x4f, Texture2d, Vec3u, Vec4f, access, atomicAdd, atomicLoad, binding, builtin,
	clamp, dot, max, min, sampleType, textureLoad, vec2i, vec4f,
} from "../../shader/std";

export const OCCLUSION_GROUP: int32 = 64;

export const PHASE_EARLY: float32 = 0.0;
export const PHASE_LATE: float32 = 1.0;

// The 64 bytes draw/rows.ms writes for an instance.
export struct InstanceRow {
	a: Vec4f;
	b: Vec4f;
	c: Vec4f;
	d: Vec4f;
}

// A batch of the opaque list: the box of its mesh, the first of its rows in the output, and how
// many rows each pass has for it, the late one's behind the early one's.
export struct DrawRun {
	center: Vec4f;
	half: Vec4f;
	first: uint32;
	count: uint32;
	spareX: uint32;
	spareY: uint32;
}

// An instance of the list: the slot of its kept row, and its run.
export struct RunItem {
	slot: uint32;
	run: uint32;
}

// The indexed indirect draw of one pass over one run, at twice the run's place and the pass.
export struct RunRecord {
	indexCount: uint32;
	instances: AtomicU32;
	firstIndex: uint32;
	baseVertex: uint32;
	firstInstance: uint32;
}

// The farthest depth under each cell of a view, level behind level from the finest: a cell of the
// first holds the farthest of every depth texel it touches, one of the next the farthest of four.
// Bevy keeps it in a texture's levels (bevy_core_pipeline downsample_depth.wesl @451aa55b1); in a
// buffer no device limits how many levels a pass may write, and the CPU's checks read it.
export struct PyramidCell {
	v: float32;
}

export const PYRAMID_LEVELS: int32 = 15;

export struct PyramidParams {
	// x width, y height and z first cell of the level read. For the finest: the depth's own size,
	// and in z and w which powers of two the level's sides are, a shader having no division of
	// integers.
	read: Vec4f;
	// The same of the level written, and w what a depth is multiplied by, so that farther is more:
	// 1, or -1 for a reversed depth.
	write: Vec4f;
}

export struct PyramidFirstBindings {
	@binding(0) params: PyramidParams;
	@binding(0) @sampleType(unfilterable_float) depth: Texture2d;
	@binding(1) @access(read_write) cells: PyramidCell[];
}

export function pyramidFirstCs(input: OcclusionInput, b: PyramidFirstBindings): void {
	const at = vec2i(input.id.xy);
	const x = at.x;
	const y = at.y;
	const width = b.params.write.x as int32;
	const height = b.params.write.y as int32;
	if (x >= width || y >= height) { return; }
	const readWidth = b.params.read.x as int32;
	const readHeight = b.params.read.y as int32;
	const across = b.params.read.z as int32;
	const down = b.params.read.w as int32;
	const left = (x * readWidth) >> across;
	const right = ((x + 1) * readWidth + width - 1) >> across;
	const top = (y * readHeight) >> down;
	const bottom = ((y + 1) * readHeight + height - 1) >> down;
	let far: float32 = -2.0;
	for (let v = top; v < bottom; v++) {
		for (let u = left; u < right; u++) {
			far = max(far, textureLoad(b.depth, vec2i(u, v), 0).x * b.params.write.w);
		}
	}
	b.cells[(b.params.write.z as int32) + y * width + x].v = far;
}

export struct PyramidNextBindings {
	@binding(0) params: PyramidParams;
	@binding(0) @access(read_write) cells: PyramidCell[];
}

export function pyramidNextCs(input: OcclusionInput, b: PyramidNextBindings): void {
	const at = vec2i(input.id.xy);
	const x = at.x;
	const y = at.y;
	const width = b.params.write.x as int32;
	if (x >= width || y >= (b.params.write.y as int32)) { return; }
	const readWidth = b.params.read.x as int32;
	const from = b.params.read.z as int32;
	const right = min(x * 2 + 1, readWidth - 1);
	const upper = from + min(y * 2, (b.params.read.y as int32) - 1) * readWidth;
	const lower = from + min(y * 2 + 1, (b.params.read.y as int32) - 1) * readWidth;
	const left = min(x * 2, readWidth - 1);
	const far = max(
		max(b.cells[upper + left].v, b.cells[upper + right].v),
		max(b.cells[lower + left].v, b.cells[lower + right].v),
	);
	b.cells[(b.params.write.z as int32) + y * width + x].v = far;
}

export struct OcclusionInput {
	@builtin(globalInvocationId) id: Vec3u;
}

export struct OcclusionParams {
	// x how many items, y how many runs, z the phase.
	counts: Vec4f;
	// x what the depth is multiplied by (PyramidParams.write), y how many levels the pyramid has,
	// 0 when nothing is hidden by it yet.
	depth: Vec4f;
	// World to the clip space of the view whose depth the pyramid holds.
	toClip: Mat4x4f;
	// x width, y height and z first cell of each level.
	levels: Vec4f[PYRAMID_LEVELS];
}

export struct Tally {
	v: AtomicU32;
}

export struct ChooseBindings {
	@binding(0) params: OcclusionParams;
	@binding(0) @access(read) items: RunItem[];
	@binding(1) @access(read) rows: InstanceRow[];
	@binding(2) @access(read) runs: DrawRun[];
	@binding(3) @access(read_write) output: InstanceRow[];
	@binding(4) @access(read) cells: PyramidCell[];
	@binding(5) @access(read_write) rejected: RunItem[];
	@binding(6) @access(read_write) tally: Tally[];
	@binding(7) @access(read_write) records: RunRecord[];
}

// The rectangle a box covers, in 0 to 1 from the top left, and its nearest depth as the pyramid
// holds depths: nearer than any it holds for a box that reaches past the near plane, or behind the
// eye.
export struct BoxOnScreen {
	rect: Vec4f;
	near: float32;
}

function boxOnScreen(
	row: InstanceRow, center: Vec4f, half: Vec4f, toClip: Mat4x4f, sign: float32,
): BoxOnScreen {
	let rect: Vec4f = vec4f(1.0, 1.0, 0.0, 0.0);
	let near: float32 = 2.0;
	for (let i = 0; i < 8; i++) {
		const local = vec4f(
			center.x + half.x * (((i & 1) * 2 - 1) as float32),
			center.y + half.y * ((((i >> 1) & 1) * 2 - 1) as float32),
			center.z + half.z * ((((i >> 2) & 1) * 2 - 1) as float32),
			1.0,
		);
		const clip = toClip * vec4f(dot(row.a, local), dot(row.b, local), dot(row.c, local), 1.0);
		const w = max(clip.w, 0.000001);
		const u = clamp(clip.x / w * 0.5 + 0.5, 0.0, 1.0);
		const v = clamp(0.5 - clip.y / w * 0.5, 0.0, 1.0);
		rect = vec4f(min(rect.x, u), min(rect.y, v), max(rect.z, u), max(rect.w, v));
		near = min(near, clip.z / w * sign);
	}
	return { rect: rect, near: near };
}

// The least level whose cells the rectangle covers at most two of a side: Bevy's
// get_occluder_depth (occlusion_culling.wesl:12), held to the last level.
function levelFor(rect: Vec4f, finest: Vec4f, levels: int32): int32 {
	const cells = max((rect.z - rect.x) * finest.x, (rect.w - rect.y) * finest.y);
	let level = 0;
	let reach: float32 = 1.0;
	for (let i = 1; i < levels; i++) {
		if (reach < cells) {
			level = i;
			reach = reach * 2.0;
		}
	}
	return level;
}

// One of a frame's two passes over a view's instances. The early one tests against the depth of the
// frame before, seen from its view, and hands on what that depth hides; the late one tests those
// against this frame's own. Bevy's mesh_preprocess.wesl:162-398 (@451aa55b1).
export function chooseCs(input: OcclusionInput, b: ChooseBindings): void {
	const i = input.id.x;
	const isLate = b.params.counts.z == PHASE_LATE;
	const handed = atomicLoad(b.tally[0].v);
	if (isLate) {
		if (i >= handed) { return; }
	} else {
		if ((i as float32) >= b.params.counts.x) { return; }
	}
	const item = b.items[i];
	const row = b.rows[item.slot];
	const levels = b.params.depth.y as int32;
	if (levels > 0) {
		const box = boxOnScreen(row, b.runs[item.run].center, b.runs[item.run].half,
			b.params.toClip, b.params.depth.x);
		const at = b.params.levels[levelFor(box.rect, b.params.levels[0], levels)];
		const width = at.x as int32;
		const lastX = width - 1;
		const lastY = (at.y as int32) - 1;
		const left = min((box.rect.x * at.x) as int32, lastX);
		const top = min((box.rect.y * at.y) as int32, lastY);
		const upper = (at.z as int32) + top * width;
		const lower = (at.z as int32) + min(top + 1, lastY) * width;
		const right = min(left + 1, lastX);
		const far = max(
			max(b.cells[upper + left].v, b.cells[upper + right].v),
			max(b.cells[lower + left].v, b.cells[lower + right].v),
		);
		if (box.near > far) {
			if (!isLate) {
				const n = atomicAdd(b.tally[0].v, 1);
				b.rejected[n].slot = item.slot;
				b.rejected[n].run = item.run;
			}
			return;
		}
	}
	let record: uint32 = item.run * 2;
	let to: uint32 = b.runs[item.run].first;
	if (isLate) {
		record = record + 1;
		to = to + b.runs[item.run].count;
	}
	const place = atomicAdd(b.records[record].instances, 1);
	to = to + place;
	b.output[to].a = row.a;
	b.output[to].b = row.b;
	b.output[to].c = row.c;
	b.output[to].d = row.d;
}
