// The opaque list's depth ahead of the scene that draws it, from the camera, as Bevy's depth
// prepass (bevy_core_pipeline/src/prepass/node.rs:44 @451aa55b1).
import { ProgramError, ProgramKey } from "./gpu3d";
import { LoadAction, StoreAction, endPass } from "../gpu/door";
import { Blend, COLOR_MASK_ALL, Compare, RenderState } from "../gpu/state";
import { ColorAttachment, RenderTarget, beginPass } from "../gpu/target";
import { Material, Phase } from "./material";
import { DrawContext, DrawItem } from "./draw";
import { Renderer } from "./renderer";
import { DEPTH_LAYOUT, DepthPrograms, depthProgram, drawDepths, none } from "./depthDraw";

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
}

export function create(this typeof DepthFirst): DepthFirst {
	return { programs: DepthPrograms.none(), admitted: [], order: [] };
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

// Clears `target` and draws into it the depth of each item of the opaque list beginFrame left in
// `core` that covers what is behind it and has a depth program; the scene pass then loads it.
export function draw(
	this pass: DepthFirst, core: Renderer, items: Readonly<Span<DrawItem>>, target: RenderTarget,
): void {
	const context: DrawContext = core.context;
	admit(pass, context);
	pass.order.shrink(0);
	for (let i = 0; i < core.opaque.count; i++) {
		const at: int32 = core.opaque.indices[i];
		if (admits(pass, context, items[at].material.index)) { pass.order.push(at); }
	}
	beginPass(NO_COLORS, target.asDepth(
		LoadAction.Clear, FAR_DEPTH, StoreAction.Store, core.depthStencil ? 0 : null,
	), "depth first");
	drawDepths(context, items, pass.order[0..pass.order.length], pass.programs, [core.cameraBlock],
		(material) => RenderState.defaults()
			.withCulling(material.pass.culling)
			.withDepthClamp(material.pass.depthClamp)
			.withDepthBias(
				material.pass.depthBias + DEPTH_PUSH, material.pass.depthSlope + DEPTH_PUSH_SLOPE,
			),
		{ ...DEPTH_LAYOUT, depth: target.format, reversedDepth: core.reversedDepth });
	endPass();
}
