import { copyFloats } from "../wordCopy";
import { VERTEX_FLOATS } from "./rowFields";
import { resetContext, activeContext } from "./context";
import { growTo, growWords } from "./grow";
import { vertexCount, pointCount, vertexField } from "./streamReads";

function vertexSlot(): int32 {
	if (!activeContext.limited || activeContext.vertexTotal < activeContext.limit.vertices) {
		return activeContext.vertexTotal;
	}
	const at: int32 = activeContext.spill.vertices;
	activeContext.spill = { ...activeContext.spill, vertices: at + 1 };
	return at;
}

function pointSlot(): int32 {
	if (!activeContext.limited || activeContext.pointTotal < activeContext.limit.points) {
		return activeContext.pointTotal;
	}
	const at: int32 = activeContext.spill.points;
	activeContext.spill = { ...activeContext.spill, points: at + 1 };
	return at;
}

// Draw one more vertex: its record goes to `points`, and the answer names it for repeatVertex.
export function pushVertex(
	x: float32,
	y: float32,
	u: float32,
	v: float32,
	r: float32,
	g: float32,
	b: float32,
	a: float32,
): int32 {
	const point: int32 = pointSlot();
	const base: int32 = point * VERTEX_FLOATS;
	growTo(activeContext.points, base + VERTEX_FLOATS);
	const record: float32[8] = [x, y, u, v, r, g, b, a];
	copyFloats(activeContext.points, base, record, 0, VERTEX_FLOATS);
	activeContext.pointTotal = activeContext.pointTotal + 1;
	repeatVertex(point);
	return point;
}

// Where a mesh's index words and point records go: at the end of the recording, or past it when the node
// being patched holds no room for all of them, which refuses the patch.
export struct MeshRoom {
	index: int32;
	point: int32;
}

export function reserveMesh(indices: int32, points: int32): MeshRoom {
	const ctx = activeContext;
	const fits: boolean = !ctx.limited || (ctx.vertexTotal + indices <= ctx.limit.vertices &&
		ctx.pointTotal + points <= ctx.limit.points);
	const room: MeshRoom = fits ? { index: ctx.vertexTotal, point: ctx.pointTotal }
		: { index: ctx.spill.vertices, point: ctx.spill.points };
	if (!fits) {
		ctx.spill = { ...ctx.spill, vertices: room.index + indices, points: room.point + points };
	}
	growWords(ctx.indices, room.index + indices);
	growTo(ctx.points, (room.point + points) * VERTEX_FLOATS);
	ctx.vertexTotal = ctx.vertexTotal + indices;
	ctx.pointTotal = ctx.pointTotal + points;
	return room;
}

export function repeatVertex(point: int32): void {
	const at: int32 = vertexSlot();
	growWords(activeContext.indices, at + 1);
	activeContext.indices[at] = point as uint32;
	activeContext.vertexTotal = activeContext.vertexTotal + 1;
}

// Exact binary fractions only: a float32 field compared against a float64 literal such as
// 0.4 fails on the last bit, and a harness test that fails for its own reasons is worse than
// no test.
test "vertices land where the offset says" {
	resetContext();
	pushVertex(1.0, 2.0, 0.25, 0.5, 0.125, 0.375, 0.625, 0.875);
	assert vertexCount() == 1;
	assert vertexField(0, 0) == 1.0;
	assert vertexField(0, 1) == 2.0;
	assert vertexField(0, 2) == 0.25;
	assert vertexField(0, 3) == 0.5;
	assert vertexField(0, 4) == 0.125;
	assert vertexField(0, 7) == 0.875;
}

test "a vertex drawn twice is stored once" {
	resetContext();
	pushVertex(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
	const point: int32 = pushVertex(3.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0);
	repeatVertex(point);
	assert vertexCount() == 3 && pointCount() == 2;
	assert vertexField(1, 0) == 3.0 && vertexField(2, 0) == 3.0;
}
