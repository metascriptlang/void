import { BlendMode } from "../../gpu/state";
import { NO_SHADER, NO_SCOPE } from "../commandFields";
import { Homography2D, identityHomography } from "../homography";
import { Color, Vec2, rgba, vec2 } from "../types";
import { BreakReason, CommandKind, Pipeline } from "./kinds";
import { NO_EFFECT } from "./rowFields";
import { ImageViewId, NO_VIEW } from "../../gpu/handles";

// A rounded Mask in its own frame: a world point P sits at (dot(P, (ux, uy)) - uOffset,
// dot(P, (vx, vy)) - vOffset) from the shape's centre, in the Mask's local units times its
// geometric-mean world scale, the units the UI box's SDF is antialiased in. Zero radii: no shape.
export struct RoundClip {
	ux: float32;
	uy: float32;
	uOffset: float32;
	uHalf: float32;
	vx: float32;
	vy: float32;
	vOffset: float32;
	vHalf: float32;
	topLeft: float32;
	topRight: float32;
	bottomRight: float32;
	bottomLeft: float32;
}

export const NO_ROUND_CLIP: RoundClip = {
	ux: 0.0, uy: 0.0, uOffset: 0.0, uHalf: 0.0,
	vx: 0.0, vy: 0.0, vOffset: 0.0, vHalf: 0.0,
	topLeft: 0.0, topRight: 0.0, bottomRight: 0.0, bottomLeft: 0.0,
};

export struct Clip {
	x: float32;
	y: float32;
	w: float32;
	h: float32;
	ux: float32;
	uy: float32;
	uMin: float32;
	uMax: float32;
	vx: float32;
	vy: float32;
	vMin: float32;
	vMax: float32;
	round: RoundClip;
}

export const NO_CLIP: Clip = {
	x: 0.0, y: 0.0, w: 0.0, h: 0.0,
	ux: 0.0, uy: 0.0, uMin: 0.0, uMax: 0.0,
	vx: 0.0, vy: 0.0, vMin: 0.0, vMax: 0.0,
	round: NO_ROUND_CLIP,
};

export const EMPTY_CLIP: Clip = { ...NO_CLIP, w: -1.0, h: -1.0 };

export struct DrawCommand {
	kind: CommandKind;
	reason: BreakReason;
	pipeline: Pipeline;
	view: ImageViewId;
	blend: BlendMode;
	sampler: int32;
	effect: int32;
	shader: int32;
	block: int32;
	// The range a Draw takes from the stream its pipeline reads: indices, sprites or UI instances.
	first: int32;
	count: int32;
	scope: int32;
	// Zero for the swapchain; otherwise the render target's physical-pixels-per-logical-pixel
	// scale. The replay uses nonzero to choose the offscreen pipeline and the value to scale
	// logical scissors.
	targetScale: float32;
	clip: Clip;
	// The plane a vertex run is drawn through; identity when the run is on the pass already.
	homography: Homography2D;
	// A blur's direction, or the size of the target a TargetBegin opens.
	extent: Vec2;
	clear: Color;
}

export const NO_COMMAND: DrawCommand = {
	kind: CommandKind.Draw, reason: BreakReason.First, pipeline: Pipeline.Vertex, view: NO_VIEW,
	blend: BlendMode.None, sampler: 0, effect: NO_EFFECT, shader: NO_SHADER, block: 0, first: 0,
	count: 0, scope: NO_SCOPE, targetScale: 0.0, clip: NO_CLIP, homography: identityHomography(),
	extent: vec2(0.0, 0.0), clear: rgba(0.0, 0.0, 0.0, 0.0),
};

export struct MaskClip {
	x0: float32;
	y0: float32;
	x1: float32;
	y1: float32;
	ux: float32;
	uy: float32;
	uMin: float32;
	uMax: float32;
	vx: float32;
	vy: float32;
	vMin: float32;
	vMax: float32;
	round: RoundClip;
}

export const NO_MASK_CLIP: MaskClip = {
	x0: 0.0, y0: 0.0, x1: 0.0, y1: 0.0,
	ux: 0.0, uy: 0.0, uMin: 0.0, uMax: 0.0,
	vx: 0.0, vy: 0.0, vMin: 0.0, vMax: 0.0,
	round: NO_ROUND_CLIP,
};

export const NO_MASK: int32 = -1;

export enum PaintState {
	Unpainted,
	Painted,
	InTarget,
	InLanes,
}

export struct PaintIndex {
	commands: int32;
	effects: int32;
	blocks: int32;
	points: int32;
	vertices: int32;
	uiInstances: int32;
	spriteInstances: int32;
	runOpen: boolean;
	runStart: int32;
	pipeline: Pipeline;
	reason: BreakReason;
	view: ImageViewId;
	blend: BlendMode;
	sampler: int32;
	effect: int32;
	shader: int32;
	block: int32;
	mask: int32;
	scope: int32;
}

export const NO_DEPTH: float32 = -1.0e30;

export struct ScopeRecord {
	row: int32;
	parent: int32;
	scale: float32;
	dx: float32;
	dy: float32;
	x: float32;
	y: float32;
	w: float32;
	h: float32;
	// The depth of the node `row`, or NO_DEPTH for a scroll's or a camera's scope.
	depth: float32;
	// Whether this scope or one it stands in has a depth.
	deep: boolean;
}

export const NO_PAINT: PaintIndex = {
	commands: 0, effects: 0, blocks: 0, points: 0, vertices: 0, uiInstances: 0, spriteInstances: 0,
	runOpen: false, runStart: 0, pipeline: Pipeline.Vertex, reason: BreakReason.First,
	view: NO_VIEW,
	blend: BlendMode.Alpha, sampler: 0, effect: NO_EFFECT, shader: NO_SHADER, block: 0,
	mask: NO_MASK,
	scope: NO_SCOPE,
};
