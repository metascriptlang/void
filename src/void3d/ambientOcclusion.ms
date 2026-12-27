// A forward frame's ambient occlusion: the depth of what the opaque list draws, from the camera and
// before the scene, then ScalableAO and its blur over it, which the lit programs take from the light
// around a surface alone (shader3d.ms occlusionAt). The order is Filament's: PostProcessManager
// structure and screenSpaceAmbientOcclusion, run ahead of the colour pass.
// PENDING3D: sao-blur-crosses-edges
import { ProgramError, SAO_UNIFORM_LENGTH } from "./gpu3d";
import { PixelFormat, LoadAction, StoreAction, endPass } from "../gpu/door";
import { RenderState } from "../gpu/state";
import { ColorAttachment, RenderTarget, beginPass } from "../gpu/target";
import { Material, Phase } from "./material";
import { DrawContext, DrawItem } from "./draw";
import { CameraView } from "./camera";
import { Renderer } from "./renderer";
import { DEPTH_LAYOUT, DepthPrograms, drawDepths, none, resolve } from "./depthDraw";
import { ScalableAoPass } from "./sao";
import { BLUR_UNIFORM_LENGTH, BlurPass, BlurSettings } from "./blur";
import { ImageViewId, NO_SAMPLER } from "../gpu/handles";

export const AMBIENT_OCCLUSION_BLOCKS: Vec<int32> = [SAO_UNIFORM_LENGTH, BLUR_UNIFORM_LENGTH];
export const AMBIENT_OCCLUSION_UNIFORM_LENGTH: int32 = SAO_UNIFORM_LENGTH + BLUR_UNIFORM_LENGTH;

const NO_COLORS: Vec<ColorAttachment> = [];
const FAR_DEPTH: float32 = 1.0;

export interface AmbientOcclusion {
	depth: RenderTarget;
	programs: DepthPrograms;
	order: Vec<int32>;
	sao: ScalableAoPass;
	blur: BlurPass;
}

// `context`'s pool fits AMBIENT_OCCLUSION_BLOCKS; no GPU object is made here.
export function reserve(this typeof AmbientOcclusion, context: DrawContext): AmbientOcclusion {
	return {
		depth: RenderTarget.unallocated(PixelFormat.Depth, true),
		programs: DepthPrograms.none(),
		order: [],
		sao: ScalableAoPass.reserve(context),
		blur: BlurPass.reserve(context, BlurSettings.defaults()),
	};
}

function hides(material: Readonly<Material>): boolean {
	return material.phase == Phase.Opaque && material.pass.depthWrite;
}

// Finds the depth program of every material the pass may draw, or the reason one has none.
export function resolvePrograms(
	this pass: AmbientOcclusion, context: DrawContext, items: Readonly<Span<DrawItem>>,
): Result<int32, ProgramError> {
	return pass.programs.resolve(context, items, (_item, material) => hides(material));
}

export function adoptContext(this pass: AmbientOcclusion): void {
	pass.sao.adoptContext();
	pass.blur.adoptContext();
}

// Draws the occlusion of the opaque list beginFrame left in `core`, as `view` sees it, and answers
// its view.
export function draw(
	this pass: AmbientOcclusion,
	core: Renderer,
	items: Readonly<Span<DrawItem>>,
	view: CameraView,
	width: int32,
	height: int32,
): ImageViewId {
	const context: DrawContext = core.context;
	if (pass.sao.pointSampler.handle == NO_SAMPLER) { pass.adoptContext(); }
	pass.order.shrink(0);
	for (let i = 0; i < core.opaque.count; i++) {
		const at: int32 = core.opaque.indices[i];
		if (hides(context.materials[items[at].material.index])) { pass.order.push(at); }
	}
	pass.depth.resize(width, height);
	pass.depth.reversed = core.reversedDepth;
	beginPass(NO_COLORS, pass.depth.asDepth(LoadAction.Clear, FAR_DEPTH, StoreAction.Store),
		"occlusion depth");
	drawDepths(context, items, pass.order[0..pass.order.length], pass.programs.keys,
		[core.cameraBlock],
		(material) => RenderState.defaults().withCulling(material.pass.culling),
		{ ...DEPTH_LAYOUT, reversedDepth: core.reversedDepth });
	endPass();
	pass.sao.resize(width, height);
	pass.sao.draw(core, pass.depth, view);
	pass.blur.draw(core, pass.sao.occlusion);
	return pass.sao.occlusion.asTexture();
}

export function close(this pass: AmbientOcclusion, context: DrawContext, call: string): void {
	pass.depth.close();
	pass.sao.close(context, call);
	pass.blur.close(context, call);
}
