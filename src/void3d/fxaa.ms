// Heaps' h3d.pass.FXAA: post3d.ms fxaaFs drawn from a texture into a target of its size.

import { registerStockRows } from "./stockRows";
import { stop } from "./stop";
import { Program } from "./gpu3d";
import { LoadAction } from "../gpu/door";
import { FilterMode, Wrap } from "../gpu/state";
import {
	RenderTarget,
	ColorAttachment,
	Sampler,
	NO_DEPTH,
	layoutOf,
	beginPass,
} from "../gpu/target";
import { NO_UNIFORMS } from "./material";
import { DrawContext, MaterialId } from "./draw";
import { screenState, addScreenMaterial, releaseScreenMaterial } from "./screenFx";
import { NO_CLEAR, finishScreenPass } from "./screenPass";
import { Renderer } from "./renderer";
import { NO_SAMPLER } from "../gpu/handles";

export interface FxaaPass {
	sampler: Sampler;
	material: MaterialId;
	colors: Vec<ColorAttachment>;
}

// Adds the material to `context`; no GPU object is made here.
export function reserve(this typeof FxaaPass, context: DrawContext): FxaaPass {
	registerStockRows(["fxaa"]);
	return {
		sampler: { filter: FilterMode.Linear, wrap: Wrap.Clamp, handle: NO_SAMPLER, generation: 0 },
		material: addScreenMaterial(
			context, Program.Fxaa, screenState(), NO_UNIFORMS, "FxaaPass.reserve",
		),
		colors: new Array(1),
	};
}

export function adoptContext(this pass: FxaaPass): void {
	pass.sampler = Sampler.create(pass.sampler.filter, pass.sampler.wrap);
}

function stopOnSize(source: RenderTarget, target: RenderTarget): void {
	stop(`FXAA from ${source.width}x${source.height} into ` +
		`${target.width}x${target.height}; the source is the target's size`);
}

// FXAA.apply: `source` filtered into `target`, which must not be it.
export function draw(
	this pass: FxaaPass,
	core: Renderer,
	source: RenderTarget,
	target: RenderTarget,
): void {
	if (source.width != target.width || source.height != target.height) {
		stopOnSize(source, target);
	}
	const context: DrawContext = core.context;
	context.materials[pass.material.index].texture0 = source.asTexture();
	context.materials[pass.material.index].sampler0 = pass.sampler.asHandle();
	pass.colors[0] = target.asColor(LoadAction.DontCare, NO_CLEAR);
	beginPass(pass.colors, NO_DEPTH, "fxaa");
	finishScreenPass(core, pass.material, layoutOf(pass.colors, NO_DEPTH));
}

export function close(this pass: FxaaPass, context: DrawContext, call: string): void {
	pass.sampler = pass.sampler.released();
	releaseScreenMaterial(context, pass.material, call, "the FXAA material");
}
