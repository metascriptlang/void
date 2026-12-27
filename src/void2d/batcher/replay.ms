import { DrawCommand, VERTEX_FLOATS } from "../displayList";
import { CoveringBox, MAX_BUFFER_BYTES } from "../coverage";
import { UI_STRIDE, SPRITE_STRIDE, REC_SPRITE_FLOATS, UI_WORDS } from "../instanceLayout";
import { runningVulkan } from "../../webgpu/running.ms";
import { frame } from "./frame";
import {
	appendFrame, ensureIndexBuffer, ensureVertexBuffer, indexFrame, vertexFrame,
} from "./buffers";
import { uploadGlyphPages } from "./glyphPages";
import { replay } from "./input";
import { planFrame } from "./joins";
import {
	LIST_INDEX, LIST_VERTEX, LIST_SPRITE, LIST_UI, DisplayList, listAt, ensureListBuffer,
	keepListBoxes, writeListBuffer, writeUiRanges, writeListSlots,
} from "./lists";
import { runCommands } from "./runs";
import { BufferId } from "../../gpu/handles";

function dropFrame(): boolean {
	frame.dropped++;
	return false;
}

function dropList(l: DisplayList): boolean {
	l.stale = true;
	return dropFrame();
}

export function void2dReplayTargets(
	screenCommands: Readonly<Span<DrawCommand>>, screenCommandCount: int32,
	targetCommands: Readonly<Span<DrawCommand>>, targetCommandCount: int32,
	effects: Readonly<Span<float32>>, effectCount: int32, blocks: Readonly<Span<float32>>,
	scopes: Readonly<Span<float32>>, scopeCount: int32,
	points: Readonly<Span<float32>>, pointCount: int32, indices: Readonly<Span<uint32>>,
	vertexCount: int32,
	spriteInstances: Readonly<Span<float32>>, spriteCount: int32,
	uiInstances: Readonly<Span<uint32>>, uiCount: int32,
): boolean {
	replay.uploaded = false;
	const vertexBytes: int64 = (pointCount as int64) * VERTEX_FLOATS * 4;
	const indexBytes: int64 = (frame.indexBytes as int64) + (vertexCount as int64) * 4;
	const spriteBytes: int64 = (spriteCount as int64) * SPRITE_STRIDE;
	const uiBytes: int64 = (uiCount as int64) * UI_STRIDE;
	const slotBytes: int64 = planFrame(
		screenCommands, screenCommandCount, targetCommands, targetCommandCount, spriteCount,
	);
	const frameBytes: int64 = (frame.vertexBytes as int64) + vertexBytes + spriteBytes + uiBytes +
		slotBytes;
	if (Math.max(frameBytes, indexBytes) > (MAX_BUFFER_BYTES as int64)) {
		console.error(
			`void2d: frame needs ${frameBytes} bytes of geometry and ${indexBytes} of indices, cap is ${MAX_BUFFER_BYTES} — ` +
			"frame dropped",
		);
		return dropFrame();
	}
	if (!ensureVertexBuffer(frameBytes as int32) || !ensureIndexBuffer(indexBytes as int32)) {
		return dropFrame();
	}
	uploadGlyphPages();

	const vertexBase = appendFrame(points[0..pointCount * VERTEX_FLOATS]);
	if (vertexBase === null) { return false; }
	const indexBase = appendFrame(indices[0..vertexCount], indexFrame);
	if (indexBase === null) { return false; }
	const spriteBase = appendFrame(spriteInstances[0..spriteCount * REC_SPRITE_FLOATS]);
	if (spriteBase === null) { return false; }
	const uiBase = appendFrame(uiInstances[0..uiCount * UI_WORDS]);
	if (uiBase === null) { return false; }
	if (slotBytes > 0) {
		const slotBase = appendFrame(replay.slots[0..spriteCount]);
		if (slotBase === null) { return false; }
		replay.sources.slot = vertexFrame.id;
		replay.sources.slotBase = slotBase;
	}
	frame.vertexBytes = frameBytes as int32;
	frame.indexBytes = indexBytes as int32;
	const buffer: BufferId = vertexFrame.id;
	replay.sources = {
		...replay.sources, vertex: buffer, vertexBase, index: indexFrame.id, indexBase,
		sprite: buffer, spriteBase, ui: buffer, uiBase,
	};
	replay.uploaded = true;
	if (targetCommandCount > 0) {
		runCommands(
			targetCommands, targetCommandCount, replay.targetPlan, 0,
			{
				effects, effectCount, blocks, scopes, scopeCount, points, indices,
				sprites: spriteInstances, ui: uiInstances, covers: [],
			},
			0.0, 0.0, 0,
		);
	}
	return true;
}

export function void2dReplayList(
	list: int32,
	screenCommands: Readonly<Span<DrawCommand>>, screenCommandCount: int32,
	targetCommands: Readonly<Span<DrawCommand>>, targetCommandCount: int32,
	effects: Readonly<Span<float32>>, effectCount: int32, blocks: Readonly<Span<float32>>,
	scopes: Readonly<Span<float32>>, scopeCount: int32,
	points: Readonly<Span<float32>>, pointCount: int32, indices: Readonly<Span<uint32>>,
	vertexCount: int32, vertexDirtyNow: boolean,
	spriteInstances: Readonly<Span<float32>>, spriteCount: int32, spriteDirtyNow: boolean,
	uiInstances: Readonly<Span<uint32>>, uiCount: int32,
	uiRanges: Readonly<Span<int32>>, uiRangeCountNow: int32, skipsHidden: boolean,
): boolean {
	const l: DisplayList = listAt(list);
	let vertexDirty: boolean = vertexDirtyNow;
	let spriteDirty: boolean = spriteDirtyNow;
	let uiRangeCount: int32 = uiRangeCountNow;
	if (l.stale) {
		vertexDirty = true;
		spriteDirty = true;
		uiRangeCount = -1;
	}
	const dirty: boolean = vertexDirty || spriteDirty || uiRangeCount != 0;
	keepListBoxes(l, skipsHidden, uiInstances, uiCount, uiRanges, uiRangeCount);
	if (dirty && l.updatedFrame == frame.serial) {
		l.stale = true;
		return void2dReplayTargets(
			screenCommands, screenCommandCount, targetCommands, targetCommandCount,
			effects, effectCount, blocks, scopes, scopeCount, points, pointCount, indices, vertexCount,
			spriteInstances, spriteCount, uiInstances, uiCount,
		);
	}
	replay.uploaded = false;
	const slotBytes: int64 = planFrame(
		screenCommands, screenCommandCount, targetCommands, targetCommandCount, spriteCount,
	);
	if (slotBytes > 0 && !writeListSlots(l, spriteCount, l.stale)) { return dropList(l); }
	uploadGlyphPages();
	if (vertexDirty && !(writeListBuffer(l, LIST_VERTEX, points[0..pointCount * VERTEX_FLOATS]) &&
		writeListBuffer(l, LIST_INDEX, indices[0..vertexCount]))) {
		return dropList(l);
	}
	if (spriteDirty &&
		!writeListBuffer(l, LIST_SPRITE, spriteInstances[0..spriteCount * REC_SPRITE_FLOATS])) {
		return dropList(l);
	}
	if (uiRangeCount != 0 && uiCount > 0) {
		const before: BufferId = l.buf[LIST_UI];
		const fits: boolean = ensureListBuffer(l, LIST_UI, uiCount * UI_STRIDE);
		const whole: boolean = uiRangeCount < 0 || l.buf[LIST_UI] != before || runningVulkan();
		if (!fits || !(whole
			? writeListBuffer(l, LIST_UI, uiInstances[0..uiCount * UI_WORDS])
			: writeUiRanges(l, uiInstances, uiRanges, uiRangeCount, uiCount))) {
			return dropList(l);
		}
	}
	if (dirty) { l.updatedFrame = frame.serial; }
	l.stale = false;
	replay.sources = {
		...replay.sources, vertex: l.buf[LIST_VERTEX], vertexBase: 0, index: l.buf[LIST_INDEX],
		indexBase: 0, sprite: l.buf[LIST_SPRITE], spriteBase: 0, ui: l.buf[LIST_UI], uiBase: 0,
	};
	replay.uploaded = true;
	if (targetCommandCount > 0) {
		runCommands(
			targetCommands, targetCommandCount, replay.targetPlan, 0,
			{
				effects, effectCount, blocks, scopes, scopeCount, points, indices,
				sprites: spriteInstances, ui: uiInstances, covers: [],
			},
			0.0, 0.0, 0,
		);
	}
	return true;
}

export function void2dReplay(
	commands: Readonly<Span<DrawCommand>>, commandCount: int32, first: int32,
	effects: Readonly<Span<float32>>, effectCount: int32, blocks: Readonly<Span<float32>>,
	scopes: Readonly<Span<float32>>, scopeCount: int32,
	points: Readonly<Span<float32>>, indices: Readonly<Span<uint32>>,
	spriteInstances: Readonly<Span<float32>>,
	uiInstances: Readonly<Span<uint32>>,
	fbW: float32, fbH: float32, opening: int32, covers: Readonly<Span<CoveringBox>>,
): void {
	if (commandCount <= 0 || !replay.uploaded) { return; }
	runCommands(
		commands, commandCount, replay.screenPlan, first,
		{
			effects, effectCount, blocks, scopes, scopeCount, points, indices,
			sprites: spriteInstances, ui: uiInstances, covers,
		},
		fbW, fbH, opening,
	);
}
