import { D3D12_DEBUG_LAYER } from "./d3d12DebugLayer";
// Depth clamp through the door: a pipeline made with RenderState.depthClamp carries
// primitive.unclippedDepth, the device refuses it without depth-clip-control, and where a backend
// carries it a primitive in front of the near plane or past the far plane still draws.

import { shaderProgram } from "../shader/program";
import { Vec3f, Vec4f, builtin, vec4f } from "../shader/std";
import { Compare, Face, RenderState } from "../gpu/state";
import { PixelFormat } from "../gpu/doorGpu.ms";
import { programLayout } from "../gpu/door";
import { Feature, featureOn, featureRefusal } from "../gpu/feature.ms";
import { PipelineKey, keyFromText, keyText, pipelineKey } from "../gpu/pipeline";
import { SWAPCHAIN_LAYOUT } from "../gpu/target";
import { unclippedDepthRefusal } from "../webgpu/validate.ms";
import { GPUPrimitiveState, GPUSupportedFeatures, GPUSupportedLimits, featureBit } from "../webgpu/types.ms";

struct DepthInput {
	position: Vec3f;
}

struct DepthVarying {
	@builtin(position) position: Vec4f;
}

function depthVs(input: DepthInput): DepthVarying {
	return { position: vec4f(input.position.x, input.position.y, input.position.z, 1.0) };
}

function greenFs(): Vec4f {
	return vec4f(0.0, 1.0, 0.0, 1.0);
}

shaderProgram(farGreen, depthVs, greenFs);

function plain(): RenderState {
	return RenderState.defaults().withCulling(Face.None).withDepth(false, Compare.Always);
}

test "unclippedDepth is refused without depth-clip-control and passes with it" {
	const clamped: GPUPrimitiveState = { unclippedDepth: true };
	const plainPrimitive: GPUPrimitiveState = { unclippedDepth: false };
	assert unclippedDepthRefusal(clamped, false) ==
		"primitive.unclippedDepth needs the 'depth-clip-control' feature, which this device does not have";
	assert unclippedDepthRefusal(clamped, true) == "";
	assert unclippedDepthRefusal(plainPrimitive, false) == "";
}

test "DepthClipControl reads the device's depth-clip-control feature, and its refusal names the call" {
	const none: GPUSupportedFeatures = { bits: 0 };
	const clip: GPUSupportedFeatures = { bits: featureBit("depth-clip-control") };
	const limits: GPUSupportedLimits = { maxBindGroups: 0 };
	assert !featureOn(Feature.DepthClipControl, limits, none);
	assert featureOn(Feature.DepthClipControl, limits, clip);
	assert featureRefusal(Feature.DepthClipControl, "makePipeline with depthClamp") ==
		"makePipeline with depthClamp needs the DepthClipControl feature, which this device does not have";
}

test "a depth clamp keys its own pipeline and survives the text" {
	const state: RenderState = plain();
	const key: PipelineKey = pipelineKey(4, 2, true, state.withDepthClamp(true), SWAPCHAIN_LAYOUT);
	assert key != pipelineKey(4, 2, true, state, SWAPCHAIN_LAYOUT);
	assert key.state == pipelineKey(4, 2, true, state, SWAPCHAIN_LAYOUT).state;
	assert keyFromText(keyText(key)) == key;
	assert keyFromText(keyText(key)).renderState().depthClamp;
}

when (voidDummy || (macos && !voidVulkan && !voidGlCore) || (windows && !voidVulkan && !voidGlCore)) {
	import { Vec4 } from "../math/math3d";
	import {
		DOOR_BUFFER_VERTEX,
		LoadAction,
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
when (voidDummy) {
	import { pipelineUnclippedDepth } from "../webgpu/dummy/backend";
}
when (macos && !voidDummy) {
	import { metalSystemDevice } from "./metalDevice.h";
	@compile("./metalDevice.m");
}
when (windows && !voidDummy && !voidVulkan && !voidGlCore) {
	import { doorSetupWith } from "../gpu/doorGpu.ms";
}

const RGBA8 = 2;
const NO_DEPTH_FORMAT = 0;
const SIZE = 8;
const BLACK: uint32 = 0x00000000;
const GREEN: uint32 = 0xFF00FF00;

when (voidDummy || (macos && !voidVulkan && !voidGlCore) || (windows && !voidVulkan && !voidGlCore)) {
	// The left half of the target at z = -0.5, in front of the near plane, the right half at
	// z = 1.5, past the far plane.
	function quads(): Vec<float32> {
		return [
			-1, -1, -0.5, 0, -1, -0.5, 0, 1, -0.5, -1, -1, -0.5, 0, 1, -0.5, -1, 1, -0.5,
			0, -1, 1.5, 1, -1, 1.5, 1, 1, 1.5, 0, -1, 1.5, 1, 1, 1.5, 0, 1, 1.5,
		];
	}

	function openDoor(): void {
		when (voidDummy) {
			doorSetup(null, null, RGBA8, NO_DEPTH_FORMAT, 1);
		} else when (macos) {
			doorSetup(metalSystemDevice(), null, RGBA8, NO_DEPTH_FORMAT, 1);
		} else {
			doorSetupWith({ device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1, warp: true, debug: D3D12_DEBUG_LAYER });
		}
	}

	// The texels of one full-target draw of both quads: index 0 is the left column, 1 the right,
	// 2 whether the dummy device recorded unclippedDepth on the pipeline.
	function drawn(clamp: boolean): Vec<uint32> {
		const black: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };
		const target: RenderTarget = RenderTarget.allocate(SIZE, SIZE, PixelFormat.Rgba8, true);
		const layout = layoutOf([target.asColor(LoadAction.Clear, black)], NO_DEPTH);
		const cache = PipelineCache.empty();
		let words: Vec<uint32> = new Array(BINDING_LENGTH);
		words[BINDING_VERTEX_BUFFER] = doorMakeBufferOf(DOOR_BUFFER_VERTEX, quads());
		beginPass([target.asColor(LoadAction.Clear, black)], NO_DEPTH);
		const pipeline = pipelineFor(cache, farGreen, programLayout(farGreen), false, plain().withDepthClamp(clamp), layout);
		let carried: uint32 = 0;
		when (voidDummy) { carried = pipelineUnclippedDepth(pipeline) ? 1 : 0; }
		applyPipeline(pipeline);
		applyBindings(words);
		draw(0, 12, 1);
		endPass();
		let all: Vec<uint8> = new Array(SIZE * SIZE * 4);
		if (doorReadTextureTexels(target.image, 0, 0, SIZE, SIZE, all) != 1) {
			console.log("depthClampCheck: readTextureTexels refused the target");
			unreachable;
		}
		const at = (4 * SIZE + 1) * 4;
		const left = (all[at] as uint32) | ((all[at + 1] as uint32) << 8) | ((all[at + 2] as uint32) << 16) | ((all[at + 3] as uint32) << 24);
		const rightAt = (4 * SIZE + 6) * 4;
		const right = (all[rightAt] as uint32) | ((all[rightAt + 1] as uint32) << 8) | ((all[rightAt + 2] as uint32) << 16) | ((all[rightAt + 3] as uint32) << 24);
		closePipelines(cache);
		target.close();
		return [left, right, carried];
	}

	test "a pipeline made with depthClamp carries primitive.unclippedDepth, and one without does not" {
		openDoor();
		when (voidDummy) {
			assert drawn(true)[2] == 1;
			assert drawn(false)[2] == 0;
		}
		doorShutdown();
	}

	test "a primitive in front of the near plane or past the far plane draws with the clamp and is clipped without it" {
		when (voidDummy) { return; }
		openDoor();
		const clamped = drawn(true);
		assert clamped[0] == GREEN && clamped[1] == GREEN;
		const clipped = drawn(false);
		assert clipped[0] == BLACK && clipped[1] == BLACK;
		doorShutdown();
	}
}
