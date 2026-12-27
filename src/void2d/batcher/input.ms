import { CoveringBox, ScissorRect, scissorRectOf, scopeAt } from "../coverage";
import { DrawCommand } from "../displayList";
import { frame } from "./frame";
import { BufferId, ImageViewId, NO_BUFFER } from "../../gpu/handles";

// spriteMulti joins of one command list (spriteRunsJoin): end[c] is the last command drawn with c,
// and every command of a joined group holds the group's views at tableAt, tableCount; tableCount
// is zero for a command drawn alone. A group cuts where a render target's flip changes or a
// sixteenth view would enter.
export class JoinPlan {
	end: Vec<int32> = [];
	tableAt: Vec<int32> = [];
	tableCount: Vec<int32> = [];
	views: Vec<ImageViewId> = [];
	joined: int32 = 0;
}

export struct ReplaySources {
	vertex: BufferId;
	vertexBase: int32;
	index: BufferId;
	indexBase: int32;
	sprite: BufferId;
	spriteBase: int32;
	ui: BufferId;
	uiBase: int32;
	slot: BufferId;
	slotBase: int32;
}

export const NO_SOURCES: ReplaySources = {
	vertex: NO_BUFFER, vertexBase: 0,
	index: NO_BUFFER, indexBase: 0,
	sprite: NO_BUFFER, spriteBase: 0,
	ui: NO_BUFFER, uiBase: 0,
	slot: NO_BUFFER, slotBase: 0,
};

class ReplayInput {
	sources: ReplaySources = NO_SOURCES;
	uploaded: boolean = false;
	screenPlan: JoinPlan = new JoinPlan();
	pendingPlan: JoinPlan = new JoinPlan();
	targetPlan: JoinPlan = new JoinPlan();
	slots: Vec<float32> = [];
}

export const replay: ReplayInput = new ReplayInput();

export struct RecordedFrame {
	effects: Readonly<Span<float32>>;
	effectCount: int32;
	blocks: Readonly<Span<float32>>;
	scopes: Readonly<Span<float32>>;
	scopeCount: int32;
	points: Readonly<Span<float32>>;
	indices: Readonly<Span<uint32>>;
	sprites: Readonly<Span<float32>>;
	ui: Readonly<Span<uint32>>;
	covers: Readonly<Span<CoveringBox>>;
}

export struct ReplayPass {
	width: float32;
	height: float32;
	target: boolean;
	deep: boolean;
	covered: boolean;
}

export function runScope(cmd: DrawCommand, data: RecordedFrame): int32 {
	return scopeAt(cmd, data.scopeCount, data.scopes.length > 0);
}

export function runScissor(
	cmd: DrawCommand, pass: ReplayPass, data: RecordedFrame,
): ScissorRect {
	return scissorRectOf(
		cmd, data.scopes, runScope(cmd, data), frame.dpiScale, pass.width, pass.height,
	);
}
