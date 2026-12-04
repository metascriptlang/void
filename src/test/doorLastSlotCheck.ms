// The door's last view and sampler slots: a program reading view 15 and sampler 15 builds its
// bind group, and the dummy device reports the 16 sampled textures and 16 samplers a stage takes.

import { shaderProgram } from "../shader/program";
import { Sampler, Texture2d, Vec2f, Vec4f, binding, builtin, textureSample, vec2f, vec4f } from "../shader/std";

struct LastInput {
	position: Vec2f;
}

struct LastVarying {
	@builtin(position) position: Vec4f;
}

struct LastBindings {
	@binding(15) picture: Texture2d;
	@binding(15) smoothing: Sampler;
}

function lastVs(input: LastInput): LastVarying {
	return { position: vec4f(input.position.x, input.position.y, 0.0, 1.0) };
}

function lastFs(b: LastBindings): Vec4f {
	return textureSample(b.picture, b.smoothing, vec2f(0.5, 0.5));
}

shaderProgram(lastSlots, lastVs, lastFs);

when (voidDummy) {
	import { Vec4 } from "../math/math3d";
	import { Compare, Face, RenderState } from "../gpu/state";
	import { TargetLayout } from "../gpu/target";
	import { DOOR_BINDING_LENGTH, DOOR_BINDING_SAMPLER, DOOR_BINDING_VIEW } from "../gpu/doorWords";
	import { endPass, programLayout } from "../gpu/door";
	import {
		DOOR_BUFFER_VERTEX,
		DOOR_SAMPLER_SLOTS,
		DOOR_VIEW_SLOTS,
		LoadAction,
		PixelFormat,
		doorApplyBindings,
		doorApplyPipeline,
		doorBindStats,
		doorDraw,
		doorMakeBufferOf,
		doorMakeImage,
		doorMakeSampler,
		doorMakeTextureView,
		doorSetup,
		doorShutdown,
		doorTextureSlotMask,
		doorSamplerSlotMask,
	} from "../gpu/doorGpu.ms";
	import { NO_DEPTH, RenderTarget, beginPass, layoutOf } from "../gpu/target";
	import { PipelineCache, closePipelines, pipelineFor } from "../gpu/pipeline";

	test "a program reading view 15 and sampler 15 draws through a bind group of those slots" {
		assert DOOR_VIEW_SLOTS == 16 && DOOR_SAMPLER_SLOTS == 16;
		doorSetup(null, null, 2, 0, 1);
		const color: RenderTarget = RenderTarget.allocate(8, 8, PixelFormat.Rgba8, false);
		const black: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
		const layout: TargetLayout = layoutOf([color.asColor(LoadAction.Clear, black)], NO_DEPTH);
		const cache: PipelineCache = PipelineCache.empty();
		const state: RenderState = RenderState.defaults().withCulling(Face.None)
			.withDepth(false, Compare.Always);
		const pipeline = pipelineFor(cache, lastSlots, programLayout(lastSlots), false, state, layout);
		assert doorTextureSlotMask(lastSlots) == (1 as uint32) << 15;
		assert doorSamplerSlotMask(lastSlots) == (1 as uint32) << 15;
		const white: Vec<uint32> = [0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF, 0xFFFFFFFF];
		const quad: Vec<float32> = [-1, -1, 1, -1, 1, 1, -1, -1, 1, 1, -1, 1];
		let words: Vec<uint32> = [];
		for (let i = 0; i < DOOR_BINDING_LENGTH; i++) { words.push(0); }
		words[0] = doorMakeBufferOf(DOOR_BUFFER_VERTEX, quad);
		words[DOOR_BINDING_VIEW + 15] = doorMakeTextureView(doorMakeImage(white, 2, 2));
		words[DOOR_BINDING_SAMPLER + 15] = doorMakeSampler(0, 0);
		beginPass([color.asColor(LoadAction.Clear, black)], NO_DEPTH);
		doorApplyPipeline(pipeline);
		doorApplyBindings(words, [0]);
		doorDraw(0, 6, 1);
		endPass();
		assert doorBindStats().groupsMade == 1;
		closePipelines(cache);
		color.close();
		doorShutdown();
	}
}
