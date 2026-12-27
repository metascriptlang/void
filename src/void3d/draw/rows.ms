import { Mat4 } from "../../math/math3d";
import { stop } from "../stop";
import { makeTransientBuffer, appendBuffer } from "../gpu3d";
import { contextGeneration, frameIndex } from "../../gpu/door";
import {
	STEP_STAGE_CUT,
	STEP_STAGE_ROWS,
	STEP_APPEND_ROWS,
	stepClock,
	endStep,
} from "../frameSteps";
import { doorAppendBufferOf } from "../../gpu/doorGpu.ms";
import { DrawItem, alone, jointBase, takesIn } from "./item";
import { DrawContext, requireOpen } from "./context";
import { MESH_INSTANCE_STRIDE } from "./gpuMesh";
import { doom } from "./doomed";
import { NO_BUFFER } from "../../gpu/handles";

// The rows of every draw drawPassList or drawCasters will make over `order`, in one append: the
// batches are cut as those loops cut them, and each draw takes its rows by its place in the list
// (Bevy's one MeshUniform buffer per phase, each batch reading its range). endListRows ends it.
export function stageListRows(
	context: DrawContext,
	items: Readonly<Span<DrawItem>>,
	order: Readonly<Span<int32>>,
): void {
	cutListRows(context, items, order);
	appendListRows(context, order.length as int32);
}

export function cutListRows(
	context: DrawContext,
	items: Readonly<Span<DrawItem>>,
	order: Readonly<Span<int32>>,
): void {
	context.requireNoList("stageListRows");
	const count: int32 = order.length as int32;
	let stepStart: float64 = stepClock();
	let i: int32 = 0;
	while (i < count) {
		let end: int32 = i + 1;
		if (alone(items[order[i]])) {
			while (end < count && items[order[i]].takesIn(items[order[end]])) { end = end + 1; }
		}
		context.listCounts.push(end - i);
		i = end;
	}
	stepStart = endStep(STEP_STAGE_CUT, stepStart);
	stageRows(context, count);
	for (let row = 0; row < count; row++) {
		writeItemRow(context.rows, row, items[order[row]]);
	}
	const _rows: float64 = endStep(STEP_STAGE_ROWS, stepStart);
}

export function requireNoList(this context: DrawContext, call: string): void {
	context.requireOpen(call);
	if (context.listActive) { stopOnNestedList(); }
}

export function appendListRows(context: DrawContext, count: int32): void {
	if (count == 0) { return; }
	const stepStart: float64 = stepClock();
	const offset: int32 = appendRows(context, count);
	const _appended: float64 = endStep(STEP_APPEND_ROWS, stepStart);
	context.listBuffer = context.rowBuffer;
	context.listOffset = offset;
	context.listNext = 0;
	context.listCursor = 0;
	context.listActive = true;
}

export function endListRows(context: DrawContext): void {
	context.listActive = false;
	context.listCounts.shrink(0);
}

export function takeListRows(this context: DrawContext, count: int32): int32 {
	if (context.listNext >= (context.listCounts.length as int32) ||
		context.listCounts[context.listNext] != count) {
		stopOnListMismatch(context.listNext, count);
	}
	const offset: int32 = context.listOffset + context.listCursor * MESH_INSTANCE_STRIDE * 4;
	context.listCursor = context.listCursor + count;
	context.listNext = context.listNext + 1;
	return offset;
}

function stopOnNestedList(): void {
	stop("stageListRows with a list already staged; endListRows ends it");
}

function stopOnListMismatch(at: int32, count: int32): void {
	stop(`draw ${at} of a staged list takes ${count} rows and the list staged ` +
		"another number; draw the items stageListRows was given, in its order");
}

export function stageRows(context: DrawContext, count: int32): void {
	const floats: int32 = count * MESH_INSTANCE_STRIDE;
	while ((context.rows.length as int32) < floats) { context.rows.push(0.0); }
}

// Heaps' Mat4 holds the translation in m41..m43, so row i of the affine is column i of the
// fields; the colour is white.
export function writeWorldRow(ref rows: Vec<float32>, at: int32, world: Mat4): void {
	const base: int32 = at * MESH_INSTANCE_STRIDE;
	rows[base] = world.m11;
	rows[base + 1] = world.m21;
	rows[base + 2] = world.m31;
	rows[base + 3] = world.m41;
	rows[base + 4] = world.m12;
	rows[base + 5] = world.m22;
	rows[base + 6] = world.m32;
	rows[base + 7] = world.m42;
	rows[base + 8] = world.m13;
	rows[base + 9] = world.m23;
	rows[base + 10] = world.m33;
	rows[base + 11] = world.m43;
	for (let i = 12; i < MESH_INSTANCE_STRIDE; i++) { rows[base + i] = 1.0; }
}

// A skinned instance's row names its skin's first joint in the x of the first vec4; its joints
// already include the world. A morphed one names its descriptor in the x of its colour.
export function writeItemRow(ref rows: Vec<float32>, at: int32, item: Readonly<DrawItem>): void {
	writeWorldRow(rows, at, item.world);
	const base: int32 = item.jointBase();
	if (base >= 0) { rows[at * MESH_INSTANCE_STRIDE] = base as float32; }
	const color = item.color;
	if (color !== null) {
		rows[at * MESH_INSTANCE_STRIDE + 12] = color.x;
		rows[at * MESH_INSTANCE_STRIDE + 13] = color.y;
		rows[at * MESH_INSTANCE_STRIDE + 14] = color.z;
		rows[at * MESH_INSTANCE_STRIDE + 15] = color.w;
	}
	const morph = item.morph;
	if (morph !== null) { rows[at * MESH_INSTANCE_STRIDE + 12] = morph.descriptor as float32; }
}

const MIN_ROW_FLOATS: int32 = 1024 * MESH_INSTANCE_STRIDE;

// Appends the `count` staged rows to the frame's row buffer and answers their byte offset. A
// frame that outgrows the buffer moves on to one twice as large; draws already made keep
// reading the old one, which goes at the next buryDoomed.
export function appendRows(context: DrawContext, count: int32): int32 {
	const floats: int32 = count * MESH_INSTANCE_STRIDE;
	reserveStream(context, floats);
	const offset: int32 = appendBuffer(context.rowBuffer, context.rows[0..floats]);
	if (offset < 0) {
		stop(`drawItem appended ${floats} row floats past the ` +
			`${context.rowFloats} its buffer holds`);
	}
	context.rowsUsed = context.rowsUsed + floats;
	return offset;
}

// The byte offset of `slots` in the frame's stream buffer, which the draws of the list read
// until it ends (a later append may move the stream to a new buffer: `listBuffer` keeps this one).
export function appendSlots(context: DrawContext, slots: Readonly<Span<uint32>>): int32 {
	const count: int32 = slots.length as int32;
	reserveStream(context, count);
	const offset: int64 = doorAppendBufferOf(context.rowBuffer, slots);
	if (offset < 0) {
		stop(`appendSlots appended ${count} slots past the ` +
			`${context.rowFloats} words its buffer holds`);
	}
	context.rowsUsed = context.rowsUsed + count;
	context.listBuffer = context.rowBuffer;
	return offset as int32;
}

function reserveStream(context: DrawContext, floats: int32): void {
	const generation: int32 = contextGeneration();
	if (context.rowBuffer != NO_BUFFER && context.rowGeneration != generation) {
		context.rowBuffer = NO_BUFFER;
	}
	const frame: uint32 = frameIndex();
	if (context.rowFrame != frame) {
		context.rowFrame = frame;
		context.rowsUsed = 0;
	}
	if (context.rowBuffer == NO_BUFFER || context.rowsUsed + floats > context.rowFloats) {
		let size: int32 = Math.max(context.rowFloats * 2, MIN_ROW_FLOATS);
		while (size < floats) { size = size * 2; }
		doom(context, context.rowBuffer, context.rowGeneration);
		context.rowBuffer = makeTransientBuffer(size);
		if (context.rowBuffer == NO_BUFFER) {
			stop(`drawItem could not make a row buffer of ${size} floats`);
		}
		context.rowGeneration = generation;
		context.rowFloats = size;
		context.rowsUsed = 0;
	}
}
