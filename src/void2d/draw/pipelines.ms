import { void2dSetPipeline } from "../batcher";
import {
	Program2D, BLEND_MODES, COVERED_SCREEN, DEEP_SCREEN, PIPELINE_SLOTS, PIPELINE_TARGETS, pipelineWanted, pipelineSlot, wantPipelineSlot,
	wantedPipelineSlots,
} from "../displayList";
import { zeroFlags } from "../zeros";
import { PixelFormat, contextGeneration, startAskedPipelines } from "../../gpu/door";
import { layoutBase, shaderProgramBase } from "../programs.ms";
import {
	IndexType, PipelineCache, PipelineStanding, pipelineAhead, pipelineFor,
} from "../../gpu/pipeline";
import { RenderState, Face, Compare, Blend, BlendMode } from "../../gpu/state";
import { TargetLayout, SWAPCHAIN_LAYOUT } from "../../gpu/target";

const OFFSCREEN_LAYOUT: TargetLayout = {
	color0: PixelFormat.Rgba8,
	color1: PixelFormat.None,
	color2: PixelFormat.None,
	color3: PixelFormat.None,
	depth: PixelFormat.None,
	sampleCount: 1,
};

let pipelines: PipelineCache = PipelineCache.empty();
let resolvedPipelines: Vec<boolean> = zeroFlags(PIPELINE_SLOTS);

function premultipliedSource(factor: Blend): Blend {
	return factor == Blend.SourceAlpha ? Blend.One : factor;
}

export function premultipliedBlend(mode: BlendMode): RenderState {
	const straight: RenderState = RenderState.defaults()
		.withCulling(Face.None)
		.withDepth(false, Compare.Always)
		.withBlendMode(mode);
	if (mode == BlendMode.Erase) {
		return straight.withBlend(Blend.Zero, Blend.OneMinusSourceAlpha);
	}
	return {
		...straight,
		blendSource: premultipliedSource(straight.blendSource),
		blendAlphaSource: premultipliedSource(straight.blendAlphaSource),
	};
}

// The batcher draws the instanced programs over its four-corner unit quad and a mesh by the frame's
// own indices; the blur and a joined sprite run take their six vertices in order.
function indexTypeOf(program: Program2D): IndexType {
	return match (program) {
		Program2D.Sprite => IndexType.Uint16,
		Program2D.Ui => IndexType.Uint16,
		Program2D.SpritePlain => IndexType.Uint16,
		Program2D.UiPlain => IndexType.Uint16,
		Program2D.Vertex => IndexType.Uint32,
		Program2D.VertexPlain => IndexType.Uint32,
		Program2D.VertexProjective => IndexType.Uint32,
		Program2D.BoxInside => IndexType.Uint16,
		Program2D.Blur => IndexType.None,
		Program2D.SpriteMulti => IndexType.None,
		Program2D.SpriteMultiPlain => IndexType.None,
	};
}

struct SlotPipeline {
	program: int32;
	layout: int32;
	indices: IndexType;
	state: RenderState;
	targets: TargetLayout;
}

function depthState(flat: RenderState, target: int32): RenderState {
	if (target == DEEP_SCREEN) { return flat.withDepth(true, Compare.LessEqual); }
	return target == COVERED_SCREEN ? flat.withDepth(false, Compare.Less) : flat;
}

function slotPipeline(slot: int32): SlotPipeline {
	const program: int32 = (slot % PIPELINE_SLOTS) / (BLEND_MODES * PIPELINE_TARGETS);
	const target: int32 = (slot / BLEND_MODES) % PIPELINE_TARGETS;
	const flat: RenderState = premultipliedBlend((slot % BLEND_MODES) as BlendMode);
	return {
		program: shaderProgramBase(slot / PIPELINE_SLOTS) + program,
		layout: layoutBase + program,
		indices: indexTypeOf(program as Program2D),
		state: depthState(flat, target),
		targets: target == 1 ? OFFSCREEN_LAYOUT : SWAPCHAIN_LAYOUT,
	};
}

function forgetLostPipelines(): void {
	if (contextGeneration() == pipelines.generation) { return; }
	for (let slot: int32 = 0; slot < (resolvedPipelines.length as int32); slot++) {
		resolvedPipelines[slot] = false;
	}
}

export function resolvePipelines(): void {
	const slots: int32 = wantedPipelineSlots();
	while ((resolvedPipelines.length as int32) < slots) { resolvedPipelines.push(false); }
	forgetLostPipelines();
	for (let slot: int32 = 0; slot < slots; slot++) {
		if (resolvedPipelines[slot] || !pipelineWanted(slot)) { continue; }
		const p = slotPipeline(slot);
		void2dSetPipeline(slot, pipelineFor(
			pipelines, p.program, p.layout, p.indices != IndexType.None, p.state, p.targets,
			p.indices,
		));
		resolvedPipelines[slot] = true;
	}
}

// Whether the slot's pipeline is left to be made here, by resolvePipelines.
function prepareSlot(slot: int32): boolean {
	const p = slotPipeline(slot);
	const standing: PipelineStanding = pipelineAhead(
		pipelines, p.program, p.layout, p.indices != IndexType.None, p.state, p.targets, p.indices,
	);
	if (standing == PipelineStanding.Waits) { return false; }
	wantPipelineSlot(slot);
	return true;
}

const PREPARED_PROGRAMS: Vec<Program2D> = [
	Program2D.UiPlain, Program2D.VertexPlain, Program2D.SpritePlain,
	Program2D.Vertex, Program2D.Sprite, Program2D.Ui,
];

export function preparePipelines(modes: Readonly<Span<BlendMode>>): void {
	forgetLostPipelines();
	let left = false;
	for (let target: int32 = 0; target < 2; target++) {
		for (const program of PREPARED_PROGRAMS) {
			for (const mode of modes) {
				if (prepareSlot(pipelineSlot(program as int32, target, mode as int32))) {
					left = true;
				}
			}
		}
	}
	if (prepareSlot(pipelineSlot(Program2D.Blur as int32, 1, BlendMode.None as int32))) {
		left = true;
	}
	startAskedPipelines();
	if (left) { resolvePipelines(); }
}
