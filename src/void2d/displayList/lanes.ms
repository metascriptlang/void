import {
	COMMAND_FLOATS, CMD_BREAK, CMD_EFFECT, CMD_CLIP_X, CMD_CLIP_Y, CMD_CLIP_W, CMD_CLIP_H,
	CMD_RT_MODE, CMD_CLIP_U_X, CMD_CLIP_U_Y, CMD_CLIP_U_MIN, CMD_CLIP_U_MAX, CMD_CLIP_V_X,
	CMD_CLIP_V_Y, CMD_CLIP_V_MIN, CMD_CLIP_V_MAX, CMD_SCOPE, CMD_CLIP_ROUND_U, CMD_CLIP_ROUND_V,
	CMD_CLIP_RADII,
} from "../commandFields";
import { copyFloats, copyWords } from "../wordCopy";
import { UI_WORDS, REC_SPRITE_FLOATS } from "../instanceLayout";
import { Pipeline } from "./kinds";
import { NO_EFFECT } from "./rowFields";
import { PaintIndex } from "./records";
import { activeContext } from "./context";
import { growTo, growWords } from "./grow";
import {
	isDraw, pipelineAt, offsetField, countField, runOffset, runCount, sameRun, breakBetween,
} from "./runs";

const PLACE_FIELDS: int32[] = [
	CMD_CLIP_X, CMD_CLIP_Y, CMD_CLIP_W, CMD_CLIP_H, CMD_RT_MODE, CMD_CLIP_U_X, CMD_CLIP_U_Y,
	CMD_CLIP_U_MIN, CMD_CLIP_U_MAX, CMD_CLIP_V_X, CMD_CLIP_V_Y, CMD_CLIP_V_MIN, CMD_CLIP_V_MAX,
	CMD_SCOPE,
	CMD_CLIP_ROUND_U, CMD_CLIP_ROUND_U + 1, CMD_CLIP_ROUND_U + 2, CMD_CLIP_ROUND_U + 3,
	CMD_CLIP_ROUND_V, CMD_CLIP_ROUND_V + 1, CMD_CLIP_ROUND_V + 2, CMD_CLIP_ROUND_V + 3,
	CMD_CLIP_RADII, CMD_CLIP_RADII + 1, CMD_CLIP_RADII + 2, CMD_CLIP_RADII + 3,
];

function recordWidth(pipeline: Pipeline): int32 {
	return match (pipeline) {
		Pipeline.Sprite => REC_SPRITE_FLOATS,
		Pipeline.Ui => UI_WORDS,
		Pipeline.Vertex => 1,
	};
}

function streamTotal(pipeline: Pipeline): int32 {
	return match (pipeline) {
		Pipeline.Sprite => activeContext.spriteInstanceTotal,
		Pipeline.Ui => activeContext.uiInstanceTotal,
		Pipeline.Vertex => activeContext.vertexTotal,
	};
}

function sized(ref v: Vec<int32>, n: int32): void {
	while ((v.length as int32) < n) { v.push(0); }
}

export function lanesReorderable(c0: int32, c1: int32): boolean {
	if (c1 <= c0) { return false; }
	for (let c: int32 = c0; c < c1; c++) {
		const base: int32 = c * COMMAND_FLOATS;
		if (!isDraw(activeContext.commands, base)) { return false; }
		if ((activeContext.commands[base + CMD_EFFECT] as int32) != NO_EFFECT) { return false; }
		for (const f of PLACE_FIELDS) {
			if (activeContext.commands[base + f] !=
					activeContext.commands[c0 * COMMAND_FLOATS + f]) {
				return false;
			}
		}
	}
	return true;
}

function orderLanes(c0: int32, c1: int32, marks: Readonly<Span<int32>>, reorder: boolean): void {
	while ((activeContext.laneOrder.length as int32) > 0) { activeContext.laneOrder.pop(); }
	if (!reorder) {
		for (let c: int32 = c0; c < c1; c++) { activeContext.laneOrder.push(c); }
		return;
	}
	const children: int32 = marks.length as int32;
	let lane: int32 = 0;
	let any: boolean = true;
	while (any) {
		any = false;
		for (let k: int32 = 0; k < children; k++) {
			const to: int32 = k + 1 < children ? marks[k + 1] : c1;
			if (marks[k] + lane < to) {
				activeContext.laneOrder.push(marks[k] + lane);
				any = true;
			}
		}
		lane = lane + 1;
	}
}

function permuteStream(pipeline: Pipeline, lo: int32, c0: int32): void {
	const width: int32 = recordWidth(pipeline);
	const total: int32 = streamTotal(pipeline);
	if (total <= lo) { return; }
	const span: int32 = (total - lo) * width;
	if (pipeline == Pipeline.Sprite) {
		growTo(activeContext.laneScratch, span);
	} else {
		growWords(activeContext.laneScratchUi, span);
	}
	let covered: int32 = 0;
	for (const src of activeContext.laneOrder) {
		if (pipelineAt(activeContext.commands, src * COMMAND_FLOATS) == pipeline) {
			covered = covered + activeContext.laneSourceCounts[src - c0];
		}
	}
	if (covered != total - lo) {
		console.log(
			`void2d: a lane region's ${pipeline.toString()} runs cover ${covered} of its ` +
			`${total - lo} records`,
		);
		unreachable;
	}
	match (pipeline) {
		Pipeline.Sprite => {
			copyFloats(
				activeContext.laneScratch, 0, activeContext.spriteInstances, lo * width, span,
			);
		},
		Pipeline.Ui => {
			copyWords(activeContext.laneScratchUi, 0, activeContext.uiInstances, lo * width, span);
		},
		Pipeline.Vertex => {
			copyWords(activeContext.laneScratchUi, 0, activeContext.indices, lo * width, span);
		},
	}
	for (const src of activeContext.laneOrder) {
		if (pipelineAt(activeContext.commands, src * COMMAND_FLOATS) != pipeline) { continue; }
		const n: int32 = activeContext.laneSourceCounts[src - c0] * width;
		if (n == 0) { continue; }
		const from: int32 = (activeContext.laneSourceOffsets[src - c0] - lo) * width;
		const to: int32 = activeContext.laneOffsets[src - c0] * width;
		match (pipeline) {
			Pipeline.Sprite => {
				copyFloats(activeContext.spriteInstances, to, activeContext.laneScratch, from, n);
			},
			Pipeline.Ui => {
				copyWords(activeContext.uiInstances, to, activeContext.laneScratchUi, from, n);
			},
			Pipeline.Vertex => {
				copyWords(activeContext.indices, to, activeContext.laneScratchUi, from, n);
			},
		}
	}
}

export function layLanes(
	c0: int32,
	c1: int32,
	marks: Readonly<Span<int32>>,
	reorder: boolean,
	pred: int32,
	lo: PaintIndex,
): void {
	const sources: int32 = c1 - c0;
	sized(activeContext.laneSourceOffsets, sources);
	sized(activeContext.laneSourceCounts, sources);
	sized(activeContext.laneOutputs, sources);
	sized(activeContext.laneOffsets, sources);
	while ((activeContext.laneOut.length as int32) < sources * COMMAND_FLOATS) {
		activeContext.laneOut.push(0.0 as float32);
	}
	while ((activeContext.laneBySprite.length as int32) > 0) { activeContext.laneBySprite.pop(); }
	while ((activeContext.laneByUi.length as int32) > 0) { activeContext.laneByUi.pop(); }
	while ((activeContext.laneByVertex.length as int32) > 0) { activeContext.laneByVertex.pop(); }
	for (let c: int32 = c0; c < c1; c++) {
		const base: int32 = c * COMMAND_FLOATS;
		const drawn: boolean = isDraw(activeContext.commands, base);
		activeContext.laneSourceOffsets[c - c0] =
			drawn ? runOffset(activeContext.commands, base) : 0;
		activeContext.laneSourceCounts[c - c0] = drawn ? runCount(activeContext.commands, base) : 0;
		if (drawn) {
			match (pipelineAt(activeContext.commands, base)) {
				Pipeline.Sprite => { activeContext.laneBySprite.push(c); },
				Pipeline.Ui => { activeContext.laneByUi.push(c); },
				Pipeline.Vertex => { activeContext.laneByVertex.push(c); },
			}
		}
	}
	orderLanes(c0, c1, marks, reorder);
	let cursorSprite: int32 = lo.spriteInstances;
	let cursorUi: int32 = lo.uiInstances;
	let cursorVertex: int32 = lo.vertices;
	let outputs: int32 = 0;
	let previous: int32 = -1;
	for (const src of activeContext.laneOrder) {
		const sb: int32 = src * COMMAND_FLOATS;
		const count: int32 = activeContext.laneSourceCounts[src - c0];
		const pipeline: Pipeline = pipelineAt(activeContext.commands, sb);
		let at: int32 = activeContext.laneSourceOffsets[src - c0];
		if (reorder) {
			at = match (pipeline) {
				Pipeline.Sprite => cursorSprite,
				Pipeline.Ui => cursorUi,
				Pipeline.Vertex => cursorVertex,
			};
			match (pipeline) {
				Pipeline.Sprite => { cursorSprite = cursorSprite + count; },
				Pipeline.Ui => { cursorUi = cursorUi + count; },
				Pipeline.Vertex => { cursorVertex = cursorVertex + count; },
			}
		}
		activeContext.laneOffsets[src - c0] = at;
		const last: int32 = (outputs - 1) * COMMAND_FLOATS;
		if (outputs > 0 && sameRun(activeContext.laneOut, last, activeContext.commands, sb)
			&& runOffset(activeContext.laneOut, last) +
				runCount(activeContext.laneOut, last) == at) {
			activeContext.laneOut[last + countField(activeContext.laneOut, last)] =
				(runCount(activeContext.laneOut, last) + count) as float32;
			activeContext.laneOutputs[src - c0] = c0 + outputs - 1;
		} else {
			const ob: int32 = outputs * COMMAND_FLOATS;
			for (let f: int32 = 0; f < COMMAND_FLOATS; f++) {
				activeContext.laneOut[ob + f] = activeContext.commands[sb + f];
			}
			if (isDraw(activeContext.commands, sb)) {
				activeContext.laneOut[ob + offsetField(activeContext.laneOut, ob)] = at as float32;
			}
			if (outputs > 0 && previous != src - 1 && isDraw(activeContext.laneOut, last) &&
					isDraw(activeContext.laneOut, ob)) {
				activeContext.laneOut[ob + CMD_BREAK] =
					breakBetween(activeContext.laneOut, last, activeContext.laneOut, ob);
			}
			activeContext.laneOutputs[src - c0] = c0 + outputs;
			outputs = outputs + 1;
		}
		previous = src;
	}
	if (reorder) {
		permuteStream(Pipeline.Sprite, lo.spriteInstances, c0);
		permuteStream(Pipeline.Ui, lo.uiInstances, c0);
		permuteStream(Pipeline.Vertex, lo.vertices, c0);
	}
	let skip: int32 = 0;
	if (pred >= 0 && outputs > 0) {
		const pb: int32 = pred * COMMAND_FLOATS;
		if (sameRun(activeContext.commands, pb, activeContext.laneOut, 0)
			&& runOffset(activeContext.commands, pb) +
				runCount(activeContext.commands, pb) == runOffset(activeContext.laneOut, 0)) {
			activeContext.commands[pb + countField(activeContext.commands, pb)] =
				(runCount(activeContext.commands, pb) +
					runCount(activeContext.laneOut, 0)) as float32;
			skip = 1;
			for (let k: int32 = 0; k < sources; k++) {
				activeContext.laneOutputs[k] =
					activeContext.laneOutputs[k] == c0 ? pred : activeContext.laneOutputs[k] - 1;
			}
		}
	}
	for (let o: int32 = skip; o < outputs; o++) {
		for (let f: int32 = 0; f < COMMAND_FLOATS; f++) {
			activeContext.commands[(c0 + o - skip) * COMMAND_FLOATS + f] =
				activeContext.laneOut[o * COMMAND_FLOATS + f];
		}
	}
	activeContext.commandTotal = c0 + outputs - skip;
}

function holding(ids: Readonly<Span<int32>>, at: int32, count: int32, c0: int32): int32 {
	let low: int32 = 0;
	let high: int32 = (ids.length as int32) - 1;
	let found: int32 = -1;
	while (low <= high) {
		const middle: int32 = (low + high) / 2;
		if (activeContext.laneSourceOffsets[ids[middle] - c0] <= at) {
			found = middle;
			low = middle + 1;
		} else {
			high = middle - 1;
		}
	}
	if (found < 0) { return -1; }
	const src: int32 = ids[found];
	const end: int32 = activeContext.laneSourceOffsets[src - c0] +
		activeContext.laneSourceCounts[src - c0];
	return at + count <= end ? src : -1;
}

export function laneSourceHolding(pipeline: Pipeline, at: int32, count: int32, c0: int32): int32 {
	return match (pipeline) {
		Pipeline.Sprite => holding(activeContext.laneBySprite, at, count, c0),
		Pipeline.Ui => holding(activeContext.laneByUi, at, count, c0),
		Pipeline.Vertex => holding(activeContext.laneByVertex, at, count, c0),
	};
}

export function laneOutputOf(command: int32, c0: int32): int32 {
	return activeContext.laneOutputs[command - c0];
}
export function laneOffsetOf(command: int32, c0: int32): int32 {
	return activeContext.laneOffsets[command - c0];
}
export function laneSourceOffsetOf(command: int32, c0: int32): int32 {
	return activeContext.laneSourceOffsets[command - c0];
}
