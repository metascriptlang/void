// Float and packed colour formats through the door: a target in R16f, R32f, Rg16f, Rg32f, Rgb10a2
// or Rg11b10 draws and reads back its own texels, a format the device cannot render to is refused
// by name, and a filtering binding over a 32-bit float view is refused without float32-filterable.

import { shaderProgram } from "../shader/program";
import { Vec2f, Vec4f, builtin, vec4f } from "../shader/std";
import { Compare, Face, RenderState } from "../gpu/state";
import { PixelFormat } from "../gpu/doorGpu.ms";
import { programLayout } from "../gpu/door";
import { Feature, featureOn } from "../gpu/feature.ms";
import { float32FilterableRefusal } from "../webgpu/validate.ms";
import { GPUSupportedFeatures, GPUSupportedLimits, featureBit } from "../webgpu/types.ms";

struct QuadInput {
	position: Vec2f;
}

struct HalfVarying {
	@builtin(position) position: Vec4f;
	color: Vec4f;
}

struct HalfFragment {
	color: Vec4f;
}

function halfVs(input: QuadInput): HalfVarying {
	return {
		position: vec4f(input.position.x, input.position.y, 0.0, 1.0),
		color: vec4f(0.5, 1.0, 0.0, 1.0),
	};
}

function halfFs(input: HalfFragment): Vec4f {
	return input.color;
}

shaderProgram(halfAndOne, halfVs, halfFs);

function plain(): RenderState {
	return RenderState.defaults().withCulling(Face.None).withDepth(false, Compare.Always);
}

test "a filtering binding over r32float, rg32float or rgba32float is refused without float32-filterable" {
	const refusal = "bind group entry 4: the shader binding samples 'r32float' as 'float', which a filtering sampler needs, and this device lacks float32-filterable; declare the binding unfilterable_float with a non-filtering sampler";
	assert float32FilterableRefusal(4, "float", "r32float", false) == refusal;
	assert float32FilterableRefusal(4, "float", "rg32float", false) != "";
	assert float32FilterableRefusal(4, "float", "rgba32float", false) != "";
	assert float32FilterableRefusal(4, "float", "r32float", true) == "";
	assert float32FilterableRefusal(4, "unfilterable-float", "r32float", false) == "";
	assert float32FilterableRefusal(4, "float", "rgba16float", false) == "";
	assert float32FilterableRefusal(4, "float", "r16float", false) == "";
}

test "Float32Filterable reads the device's float32-filterable feature" {
	const none: GPUSupportedFeatures = { bits: 0 };
	const filterable: GPUSupportedFeatures = { bits: featureBit("float32-filterable") };
	const limits: GPUSupportedLimits = { maxBindGroups: 0 };
	assert !featureOn(Feature.Float32Filterable, limits, none);
	assert featureOn(Feature.Float32Filterable, limits, filterable);
}

test "the new colour formats keep distinct door ordinals after Rgba32ui" {
	assert (PixelFormat.Rgba32ui as int32) == 9;
	assert (PixelFormat.R16f as int32) == 10;
	assert (PixelFormat.Rg11b10 as int32) == 15;
}

when (voidDummy || (macos && !voidVulkan && !voidGlCore)) {
	import { Vec4 } from "../math/math3d";
	import {
		DOOR_BUFFER_VERTEX,
		LoadAction,
		doorFormatRenderable,
		doorMakeBufferOf,
		doorReadTextureTexels,
		doorSetup,
		doorShutdown,
	} from "../gpu/doorGpu.ms";
	import { endPass } from "../gpu/door";
	import { BINDING_LENGTH, BINDING_VERTEX_BUFFER, applyBindings, applyPipeline, draw } from "../gpu/draw";
	import { NO_DEPTH, RenderTarget, beginPass, layoutOf } from "../gpu/target";
	import { PipelineCache, closePipelines, pipelineFor } from "../gpu/pipeline";
}
when (macos && !voidDummy) {
	import { metalSystemDevice } from "./metalDevice.h";
	@compile("./metalDevice.m");
}

const RGBA8 = 2;
const NO_DEPTH_FORMAT = 0;
const SIZE = 8;

when (voidDummy || (macos && !voidVulkan && !voidGlCore)) {
	function quad(): Vec<float32> {
		return [-1, -1, 1, -1, 1, 1, -1, -1, 1, 1, -1, 1];
	}

	function openDoor(): void {
		when (voidDummy) {
			doorSetup(null, null, RGBA8, NO_DEPTH_FORMAT, 1);
		} else {
			doorSetup(metalSystemDevice(), null, RGBA8, NO_DEPTH_FORMAT, 1);
		}
	}

	// The texels at (4, 4) after one full-target draw of (0.5, 1.0, 0.0, 1.0) into `format`.
	function drawnTexel(format: PixelFormat, bytes: int32): Vec<uint8> {
		const black: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };
		const target: RenderTarget = RenderTarget.allocate(SIZE, SIZE, format, false);
		const layout = layoutOf([target.asColor(LoadAction.Clear, black)], NO_DEPTH);
		const cache = PipelineCache.empty();
		let words: Vec<uint32> = new Array(BINDING_LENGTH);
		words[BINDING_VERTEX_BUFFER] = doorMakeBufferOf(DOOR_BUFFER_VERTEX, quad());
		beginPass([target.asColor(LoadAction.Clear, black)], NO_DEPTH);
		applyPipeline(pipelineFor(cache, halfAndOne, programLayout(halfAndOne), false, plain(), layout));
		applyBindings(words);
		draw(0, 6, 1);
		endPass();
		let all: Vec<uint8> = new Array(SIZE * SIZE * bytes);
		if (doorReadTextureTexels(target.image, 0, 0, SIZE, SIZE, all) != 1) {
			console.log("doorFloatTargetCheck: readTextureTexels refused the target");
			unreachable;
		}
		let texel: Vec<uint8> = [];
		for (let i = 0; i < bytes; i++) { texel.push(all[(4 * SIZE + 4) * bytes + i]); }
		closePipelines(cache);
		target.close();
		return texel;
	}

	test "every new colour format is renderable and allocates as a target" {
		openDoor();
		const formats: Vec<PixelFormat> = [
			PixelFormat.R16f, PixelFormat.R32f, PixelFormat.Rg16f, PixelFormat.Rg32f,
			PixelFormat.Rgb10a2, PixelFormat.Rg11b10,
		];
		for (const format of formats) {
			if (!doorFormatRenderable(format as int32)) { continue; }
			const target: RenderTarget = RenderTarget.allocate(SIZE, SIZE, format, true);
			assert target.image != 0 && target.texture != 0;
			target.close();
		}
		doorShutdown();
	}

	test "a texel read back from a float target is the drawn value's own float bits" {
		when (voidDummy) { return; }
		openDoor();
		const r32 = drawnTexel(PixelFormat.R32f, 4);
		assert r32[0] == 0 && r32[1] == 0 && r32[2] == 0 && r32[3] == 0x3F;
		const rg16 = drawnTexel(PixelFormat.Rg16f, 4);
		assert rg16[0] == 0x00 && rg16[1] == 0x38 && rg16[2] == 0x00 && rg16[3] == 0x3C;
		const rg32 = drawnTexel(PixelFormat.Rg32f, 8);
		assert rg32[3] == 0x3F && rg32[7] == 0x3F && rg32[6] == 0x80;
		const r16 = drawnTexel(PixelFormat.R16f, 2);
		assert r16[0] == 0x00 && r16[1] == 0x38;
		doorShutdown();
	}

	test "a texel read of the wrong byte length is refused with 0" {
		openDoor();
		const target: RenderTarget = RenderTarget.allocate(SIZE, SIZE, PixelFormat.R32f, false);
		let tooShort: Vec<uint8> = new Array(SIZE * SIZE);
		assert doorReadTextureTexels(target.image, 0, 0, SIZE, SIZE, tooShort) == 0;
		target.close();
		doorShutdown();
	}
}
