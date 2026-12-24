import { ScissorRect, scissorRectOf, scopeAt } from "../coverage";
import { frame } from "./frame";

// spriteMulti joins of one command list (spriteRunsJoin): end[c] is the last command drawn with c,
// and every command of a joined group holds the group's views at tableAt, tableCount; tableCount
// is zero for a command drawn alone. A group cuts where a render target's flip changes or a
// sixteenth view would enter.
export class JoinPlan {
	end: Vec<int32> = [];
	tableAt: Vec<int32> = [];
	tableCount: Vec<int32> = [];
	views: Vec<uint32> = [];
	joined: int32 = 0;
}

export struct ReplaySources {
	vertex: uint32;
	vertexBase: int32;
	index: uint32;
	indexBase: int32;
	sprite: uint32;
	spriteBase: int32;
	ui: uint32;
	uiBase: int32;
	slot: uint32;
	slotBase: int32;
}

export const NO_SOURCES: ReplaySources = {
	vertex: 0, vertexBase: 0, index: 0, indexBase: 0, sprite: 0, spriteBase: 0, ui: 0, uiBase: 0, slot: 0, slotBase: 0,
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
}

export struct ReplayPass {
	width: float32;
	height: float32;
	target: boolean;
	deep: boolean;
}

export function runScope(cmd: Readonly<Span<float32>>, data: RecordedFrame): int32 {
	return scopeAt(cmd, data.scopeCount, data.scopes.length > 0);
}

export function runScissor(
	cmd: Readonly<Span<float32>>, pass: ReplayPass, data: RecordedFrame,
): ScissorRect {
	return scissorRectOf(
		cmd, data.scopes, runScope(cmd, data), frame.dpiScale, pass.width, pass.height,
	);
}
