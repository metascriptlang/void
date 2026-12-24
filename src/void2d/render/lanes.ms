import { Scene2D, Enclosure, LaneFrame } from "../node";
import {
	PaintIndex, PaintState, recordPaint, markPaintState, paintStateOf, paintStartOf, paintEndOf,
	layLanes, lanesReorderable, laneSourceHolding, laneOutputOf, laneOffsetOf, laneSourceOffsetOf,
	commandField, commandView, commandCount, targetCommandCount, Pipeline, BreakReason, CMD_SHADER,
	CMD_SHADER_BLOCK, CMD_EFFECT, CMD_VERTEX_OFFSET, CMD_INSTANCE_OFFSET, CMD_BREAK, CMD_BLEND,
	CMD_SAMPLER,
} from "../displayList";
import { paintIndex, splitRun, closeLaneRun, restoreLaneRun, reopenLast } from "../draw";
import { Bounds2D, vec2, emptyBounds } from "../types";
import { BlendMode } from "../../gpu/state";
import { shiftedBounds } from "./bounds";

let overlapRows: Vec<int32> = [];
let overlapBoxes: Vec<Bounds2D> = [];

function keyOf(b: Bounds2D, alongX: boolean): float32 { return alongX ? b.xMin : b.yMin; }

when (debug) {
	function checkNoOverlap(s: Scene2D, parent: int32): void {
		while ((overlapRows.length as int32) > 0) { overlapRows.pop(); }
		while ((overlapBoxes.length as int32) > 0) { overlapBoxes.pop(); }
		let spanX0: float32 = 1e30;
		let spanX1: float32 = -1e30;
		let spanY0: float32 = 1e30;
		let spanY1: float32 = -1e30;
		let widths: float32 = 0.0;
		let heights: float32 = 0.0;
		for (let k: int32 = 0; k < (s.children[parent].length as int32); k++) {
			const c: int32 = s.children[parent][k];
			if (!s.orders[c].visible) { continue; }
			let b: Bounds2D = emptyBounds();
			shiftedBounds(s, c, b, vec2(0.0, 0.0), true, false, s.worlds[c]);
			if (b.xMax <= b.xMin || b.yMax <= b.yMin) { continue; }
			overlapRows.push(c);
			overlapBoxes.push(b);
			if (b.xMin < spanX0) { spanX0 = b.xMin; }
			if (b.xMax > spanX1) { spanX1 = b.xMax; }
			if (b.yMin < spanY0) { spanY0 = b.yMin; }
			if (b.yMax > spanY1) { spanY1 = b.yMax; }
			widths = widths + (b.xMax - b.xMin);
			heights = heights + (b.yMax - b.yMin);
		}
		const alongX: boolean = widths * (spanY1 - spanY0) <= heights * (spanX1 - spanX0);
		const m: int32 = overlapRows.length as int32;
		for (let a: int32 = 1; a < m; a++) {
			const row: int32 = overlapRows[a];
			const box: Bounds2D = overlapBoxes[a];
			let k: int32 = a - 1;
			while (k >= 0 && keyOf(overlapBoxes[k], alongX) > keyOf(box, alongX)) {
				overlapRows[k + 1] = overlapRows[k];
				overlapBoxes[k + 1] = overlapBoxes[k];
				k = k - 1;
			}
			overlapRows[k + 1] = row;
			overlapBoxes[k + 1] = box;
		}
		for (let a: int32 = 0; a < m; a++) {
			const ba: Bounds2D = overlapBoxes[a];
			const reach: float32 = alongX ? ba.xMax : ba.yMax;
			for (let b: int32 = a + 1; b < m && keyOf(overlapBoxes[b], alongX) < reach; b++) {
				const bb: Bounds2D = overlapBoxes[b];
				if (ba.xMin < bb.xMax && bb.xMin < ba.xMax &&
					ba.yMin < bb.yMax && bb.yMin < ba.yMax) {
					console.log(
						`void2d: node ${parent} promised setNoOverlap, but its children ` +
						`${overlapRows[a]} and ${overlapRows[b]} overlap`,
					);
					unreachable;
				}
			}
		}
	}
} else {
	function checkNoOverlap(s: Scene2D, parent: int32): void {}
}

export function openLanes(s: Scene2D, i: int32, end: int32): void {
	const split: boolean = splitRun();
	s.lanes.push({
		row: i, marks: s.laneMarks.length as int32, opened: paintIndex(), openSplit: split,
		targets: targetCommandCount(),
	});
	s.maskEnds.push(end);
	s.maskKinds.push(Enclosure.Lanes);
}

export function closeLanes(s: Scene2D): void {
	const frame: LaneFrame = s.lanes.pop();
	const recorded: boolean = closeLaneRun();
	const c0: int32 = frame.opened.commands;
	const c1: int32 = commandCount();
	const end: int32 = s.laneMarks.length as int32;
	const reorder: boolean = targetCommandCount() == frame.targets &&
		end > frame.marks && s.laneMarks[frame.marks] == c0 && lanesReorderable(c0, c1);
	const pred: int32 = frame.openSplit ? c0 - 1 : -1;
	layLanes(c0, c1, s.laneMarks[frame.marks..end], reorder, pred, frame.opened);
	remapLaneRows(s, frame.row, c0, c1);
	if (recorded) {
		reopenLast();
	} else {
		restoreLaneRun();
	}
	while ((s.laneMarks.length as int32) > frame.marks) { s.laneMarks.pop(); }
	checkNoOverlap(s, frame.row);
}

function remapLaneRows(s: Scene2D, parent: int32, c0: int32, c1: int32): void {
	const top: int32 = s.slots[parent];
	for (let q: int32 = top + 1; q < s.orderEnd[top]; q++) {
		const r: int32 = s.order[q];
		if (paintStateOf(r) != PaintState.Painted) { continue; }
		const start: PaintIndex = paintStartOf(r);
		const end: PaintIndex = paintEndOf(r);
		const sprites: int32 = end.spriteInstances - start.spriteInstances;
		const ui: int32 = end.uiInstances - start.uiInstances;
		const vertices: int32 = end.vertices - start.vertices;
		const streams: int32 = (sprites > 0 ? 1 : 0) + (ui > 0 ? 1 : 0) + (vertices > 0 ? 1 : 0);
		if (streams == 0) { continue; }
		let pipeline: Pipeline = Pipeline.Vertex;
		let at: int32 = start.vertices;
		let count: int32 = vertices;
		if (sprites > 0) {
			pipeline = Pipeline.Sprite;
			at = start.spriteInstances;
			count = sprites;
		}
		if (ui > 0) { pipeline = Pipeline.Ui; at = start.uiInstances; count = ui; }
		const src: int32 = streams == 1 ? laneSourceHolding(pipeline, at, count, c0) : -1;
		if (src < 0) {
			markPaintState(r, PaintState.InLanes);
			continue;
		}
		const out: int32 = laneOutputOf(src, c0);
		const moved: int32 = laneOffsetOf(src, c0) + (at - laneSourceOffsetOf(src, c0));
		const effect: int32 = commandField(out, CMD_EFFECT) as int32;
		const lane: PaintIndex = {
			...start,
			commands: out,
			effects: start.effects,
			blocks: start.blocks,
			shader: commandField(out, CMD_SHADER) as int32,
			block: commandField(out, CMD_SHADER_BLOCK) as int32,
			runOpen: true,
			runStart: commandField(out,
				pipeline == Pipeline.Vertex ? CMD_VERTEX_OFFSET : CMD_INSTANCE_OFFSET) as int32,
			pipeline: pipeline,
			reason: (commandField(out, CMD_BREAK) as int32) as BreakReason,
			view: commandView(out),
			blend: (commandField(out, CMD_BLEND) as int32) as BlendMode,
			sampler: commandField(out, CMD_SAMPLER) as int32,
			effect: effect,
		};
		const placed: PaintIndex = match (pipeline) {
			Pipeline.Sprite => ({ ...lane, spriteInstances: moved }),
			Pipeline.Ui => ({ ...lane, uiInstances: moved }),
			Pipeline.Vertex => ({ ...lane, vertices: moved }),
		};
		const past: PaintIndex = match (pipeline) {
			Pipeline.Sprite => ({ ...placed, spriteInstances: moved + count }),
			Pipeline.Ui => ({ ...placed, uiInstances: moved + count }),
			Pipeline.Vertex => ({ ...placed, points: end.points, vertices: moved + count }),
		};
		recordPaint(r, placed, past);
	}
}
