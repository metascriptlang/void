// The opaque list's depth ahead of the scene that draws it, from the camera, as Bevy's depth
// prepass (bevy_core_pipeline/src/prepass/node.rs:44 @451aa55b1).
import { ProgramError, ProgramKey } from "./gpu3d";
import { LoadAction, StoreAction, endPass } from "../gpu/door";
import { Blend, COLOR_MASK_ALL, Compare, RenderState } from "../gpu/state";
import { ColorAttachment, RenderTarget, TargetLayout, beginPass } from "../gpu/target";
import { Material, Phase } from "./material";
import { DrawContext, DrawItem, NO_SCENE_TEXTURE, drawRecordedBatch } from "./draw";
import { ItemCulls } from "./itemCull";
import {
	OcclusionRuns, chooseEarly, chooseLate, create, cut, drawsRuns, recorded,
} from "./occlusion";
import { Mat4x4f, mat4x4f, vec4f } from "../shader/std";
import { Renderer } from "./renderer";
import { DEPTH_LAYOUT, DepthPrograms, depthProgram, drawDepths, keyFor, none } from "./depthDraw";

const NO_COLORS: Vec<ColorAttachment> = [];
const FAR_DEPTH: float32 = 1.0;

// Away from the camera: another program may round the same vertex to a depth a few steps nearer,
// which would turn down the surface itself. A slope is safe in this direction.
const DEPTH_PUSH: int32 = 4;
const DEPTH_PUSH_SLOPE: float32 = 1.0;

// `admitted` is indexed like the context's materials.
export interface DepthFirst {
	programs: DepthPrograms;
	admitted: Vec<boolean>;
	order: Vec<int32>;
	runs: OcclusionRuns;
}

export function create(this typeof DepthFirst): DepthFirst {
	return {
		programs: DepthPrograms.none(), admitted: [], order: [], runs: OcclusionRuns.create(),
	};
}

// Whether an item of `material` leaves nothing behind it to be seen, wherever the list draws it.
export function covers(material: Readonly<Material>): boolean {
	const pass: RenderState = material.pass;
	return material.phase == Phase.Opaque && pass.depthWrite && !pass.wireframe &&
		(pass.depthTest == Compare.Less || pass.depthTest == Compare.LessEqual) &&
		pass.blendSource == Blend.One && pass.blendDestination == Blend.Zero &&
		pass.colorMask == COLOR_MASK_ALL && pass.stencil === null;
}

function admit(pass: DepthFirst, context: DrawContext): void {
	for (let m: int32 = 0; m < (context.materials.length as int32); m++) {
		if (m == (pass.admitted.length as int32)) {
			pass.admitted.push(false);
			pass.programs.keys.push(context.materials[m].program);
			pass.programs.checked.push(false);
		}
		pass.programs.checked[m] = false;
	}
}

function admits(pass: DepthFirst, context: DrawContext, material: int32): boolean {
	if (pass.programs.checked[material]) { return pass.admitted[material]; }
	pass.programs.checked[material] = true;
	pass.admitted[material] = false;
	if (!covers(context.materials[material])) { return false; }
	const key: Result<ProgramKey, ProgramError> =
		depthProgram(context, context.materials[material]);
	if (!key.ok) { return false; }
	pass.programs.keys[material] = key.value;
	pass.admitted[material] = true;
	return true;
}

function cutRuns(
	pass: DepthFirst, core: Renderer, items: Readonly<Span<DrawItem>>,
): OcclusionRuns | null {
	const runs: OcclusionRuns = pass.runs;
	const culls: ItemCulls | null = core.frameCulls;
	if (culls === null || !drawsRuns() || core.opaque.count == 0) { return null; }
	const context: DrawContext = core.context;
	const count: int32 = core.opaque.count;
	runs.cut(context, core.opaque.indices[0..count], core.opaque.bins[0..count], culls, items,
		(material) => admits(pass, context, material));
	return runs.runs.length == 0 ? null : runs;
}

// The view's matrix as the frame's camera block holds it, its depth already turned when reversed.
function clipOf(core: Renderer): Mat4x4f {
	const v: Borrow<Vec<float32>> = core.cameraValues;
	return mat4x4f(
		vec4f(v[0], v[1], v[2], v[3]), vec4f(v[4], v[5], v[6], v[7]),
		vec4f(v[8], v[9], v[10], v[11]), vec4f(v[12], v[13], v[14], v[15]),
	);
}

function depthState(material: Readonly<Material>): RenderState {
	return RenderState.defaults()
		.withCulling(material.pass.culling)
		.withDepthClamp(material.pass.depthClamp)
		.withDepthBias(
			material.pass.depthBias + DEPTH_PUSH, material.pass.depthSlope + DEPTH_PUSH_SLOPE,
		);
}

function drawRuns(
	pass: DepthFirst, core: Renderer, runs: OcclusionRuns, items: Readonly<Span<DrawItem>>,
	targets: TargetLayout, late: boolean,
): void {
	const context: DrawContext = core.context;
	for (let r: int32 = 0; r < (runs.leads.length as int32); r++) {
		const lead: int32 = core.opaque.indices[runs.leads[r]];
		drawRecordedBatch(context, items[lead], runs.recorded(r, late),
			pass.programs.keyFor(items[lead]),
			depthState(context.materials[items[lead].material.index]), targets, [core.cameraBlock],
			NO_SCENE_TEXTURE);
	}
}

// Clears `target` and draws into it the depth of each item of the opaque list beginFrame left in
// `core` that covers what is behind it and has a depth program; the scene pass then loads it. The
// batches with a run draw only the instances nothing hides, and leave the scene pass their records.
// False, with nothing drawn, for a frame whose device or items leave the GPU nothing to choose.
export function draw(
	this pass: DepthFirst, core: Renderer, items: Readonly<Span<DrawItem>>, target: RenderTarget,
): boolean {
	const context: DrawContext = core.context;
	admit(pass, context);
	const runs: OcclusionRuns | null = cutRuns(pass, core, items);
	core.opaqueRuns = runs;
	if (runs === null) { return false; }
	const sign: float32 = core.reversedDepth ? -1.0 : 1.0;
	runs.chooseEarly(core.resident.buffer, target.width, target.height, sign);
	pass.order.shrink(0);
	for (let i: int32 = 0; i < core.opaque.count; i++) {
		const at: int32 = core.opaque.indices[i];
		if (runs.taken[i]) { continue; }
		if (admits(pass, context, items[at].material.index)) { pass.order.push(at); }
	}
	const targets: TargetLayout =
		{ ...DEPTH_LAYOUT, depth: target.format, reversedDepth: core.reversedDepth };
	beginPass(NO_COLORS, target.asDepth(
		LoadAction.Clear, FAR_DEPTH, StoreAction.Store, core.depthStencil ? 0 : null,
	), "depth first");
	drawRuns(pass, core, runs, items, targets, false);
	drawDepths(context, items, pass.order[0..pass.order.length], pass.programs, [core.cameraBlock],
		depthState, targets);
	endPass();
	runs.chooseLate(core.resident.buffer, target.asTexture(), clipOf(core), sign);
	beginPass(NO_COLORS, target.asDepth(LoadAction.Load, FAR_DEPTH, StoreAction.Store),
		"depth of what came into view");
	drawRuns(pass, core, runs, items, targets, true);
	endPass();
	return true;
}
