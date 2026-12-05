import { D3D12_DEBUG_LAYER } from "./d3d12DebugLayer";
// Wireframe through the door: a pipeline made with RenderState.wireframe carries
// primitive.polygonMode "line", the device refuses it without polygon-mode-line, and where a
// backend carries it a triangle leaves its interior at the clear colour and its edges coloured.

import { shaderProgram } from "../shader/program";
import { Vec3f, Vec4f, builtin, vec4f } from "../shader/std";
import { Compare, Face, RenderState } from "../gpu/state";
import { PixelFormat } from "../gpu/doorGpu.ms";
import { programLayout } from "../gpu/door";
import { Feature, featureOn, featureRefusal } from "../gpu/feature.ms";
import { PipelineKey, keyFromText, keyText, pipelineKey } from "../gpu/pipeline";
import { SWAPCHAIN_LAYOUT } from "../gpu/target";
import { Material, MaterialKind, withWireframe } from "../void3d/material";
import { Program } from "../void3d/gpu3d";
import { casterState } from "../void3d/dirShadowMap";
import { polygonModeRefusal } from "../webgpu/validate.ms";
import { GPUPrimitiveState, GPUSupportedFeatures, GPUSupportedLimits, featureBit } from "../webgpu/types.ms";

struct WireInput {
	position: Vec3f;
}

struct WireVarying {
	@builtin(position) position: Vec4f;
}

function wireVs(input: WireInput): WireVarying {
	return { position: vec4f(input.position.x, input.position.y, input.position.z, 1.0) };
}

function greenFs(): Vec4f {
	return vec4f(0.0, 1.0, 0.0, 1.0);
}

shaderProgram(wireGreen, wireVs, greenFs);

function plain(): RenderState {
	return RenderState.defaults().withCulling(Face.None).withDepth(false, Compare.Always);
}

test "polygonMode line is refused without polygon-mode-line and passes with it" {
	const line: GPUPrimitiveState = { polygonMode: "line" };
	const fill: GPUPrimitiveState = { polygonMode: "fill" };
	const unset: GPUPrimitiveState = { unclippedDepth: false };
	assert polygonModeRefusal(line, false) ==
		"primitive.polygonMode 'line' needs the 'polygon-mode-line' feature, which this device does not have";
	assert polygonModeRefusal(line, true) == "";
	assert polygonModeRefusal(fill, false) == "";
	assert polygonModeRefusal(unset, false) == "";
}

test "PolygonModeLine reads the device's polygon-mode-line feature, and its refusal names the call" {
	const none: GPUSupportedFeatures = { bits: 0 };
	const line: GPUSupportedFeatures = { bits: featureBit("polygon-mode-line") };
	const limits: GPUSupportedLimits = { maxBindGroups: 0 };
	assert !featureOn(Feature.PolygonModeLine, limits, none);
	assert featureOn(Feature.PolygonModeLine, limits, line);
	assert featureRefusal(Feature.PolygonModeLine, "makePipeline with wireframe") ==
		"makePipeline with wireframe needs the PolygonModeLine feature, which this device does not have";
}

test "a wireframe keys its own pipeline and survives the text" {
	const state: RenderState = plain();
	const key: PipelineKey = pipelineKey(4, 2, true, state.withWireframe(true), SWAPCHAIN_LAYOUT);
	assert key != pipelineKey(4, 2, true, state, SWAPCHAIN_LAYOUT);
	assert key.state == pipelineKey(4, 2, true, state, SWAPCHAIN_LAYOUT).state;
	assert keyFromText(keyText(key)) == key;
	assert keyFromText(keyText(key)).renderState().wireframe;
	assert !keyFromText(keyText(key)).renderState().depthClamp;
}

test "Material.withWireframe sets the main pass and leaves the shadow caster state filled" {
	const solid: Material = Material.ofKind(Program.Lit, MaterialKind.Opaque);
	const lines: Material = solid.withWireframe(true);
	assert !solid.pass.wireframe && lines.pass.wireframe;
	assert !lines.casterState().wireframe;
	assert !lines.withWireframe(false).pass.wireframe;
	assert pipelineKey(1, 1, false, lines.pass, SWAPCHAIN_LAYOUT) != pipelineKey(1, 1, false, solid.pass, SWAPCHAIN_LAYOUT);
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
	import { pipelineWireframe } from "../webgpu/dummy/backend";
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
const SIZE = 16;
const MIDDLE = 8;
const BLACK: uint32 = 0x00000000;
const GREEN: uint32 = 0xFF00FF00;

when (voidDummy || (macos && !voidVulkan && !voidGlCore) || (windows && !voidVulkan && !voidGlCore)) {
	// One triangle whose apex and base edge cross the middle column and whose interior holds the
	// target's centre.
	function triangle(): Vec<float32> {
		return [-0.8, -0.8, 0, 0.8, -0.8, 0, 0, 0.8, 0];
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

	function texelAt(all: Vec<uint8>, x: int32, y: int32): uint32 {
		const at = (y * SIZE + x) * 4;
		return (all[at] as uint32) | ((all[at + 1] as uint32) << 8) | ((all[at + 2] as uint32) << 16) | ((all[at + 3] as uint32) << 24);
	}

	// One full-target draw of the triangle: index 0 is the centre texel, 1 how many texels of the
	// middle column outside the centre rows are green, 2 whether the dummy device recorded the
	// line polygon mode on the pipeline.
	function drawn(wireframe: boolean): Vec<uint32> {
		const black: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 0.0 };
		const target: RenderTarget = RenderTarget.allocate(SIZE, SIZE, PixelFormat.Rgba8, true);
		const layout = layoutOf([target.asColor(LoadAction.Clear, black)], NO_DEPTH);
		const cache = PipelineCache.empty();
		let words: Vec<uint32> = new Array(BINDING_LENGTH);
		words[BINDING_VERTEX_BUFFER] = doorMakeBufferOf(DOOR_BUFFER_VERTEX, triangle());
		beginPass([target.asColor(LoadAction.Clear, black)], NO_DEPTH);
		const pipeline = pipelineFor(cache, wireGreen, programLayout(wireGreen), false, plain().withWireframe(wireframe), layout);
		let carried: uint32 = 0;
		when (voidDummy) { carried = pipelineWireframe(pipeline) ? 1 : 0; }
		applyPipeline(pipeline);
		applyBindings(words);
		draw(0, 3, 1);
		endPass();
		let all: Vec<uint8> = new Array(SIZE * SIZE * 4);
		if (doorReadTextureTexels(target.image, 0, 0, SIZE, SIZE, all) != 1) {
			console.log("wireframeCheck: readTextureTexels refused the target");
			unreachable;
		}
		let column: uint32 = 0;
		for (let y = 0; y < SIZE; y++) {
			if ((y < MIDDLE - 2 || y > MIDDLE + 1) && texelAt(all, MIDDLE, y) == GREEN) { column++; }
		}
		const centre = texelAt(all, MIDDLE, MIDDLE);
		closePipelines(cache);
		target.close();
		return [centre, column, carried];
	}

	test "a pipeline made with wireframe carries polygonMode line, and one without does not" {
		openDoor();
		when (voidDummy) {
			assert drawn(true)[2] == 1;
			assert drawn(false)[2] == 0;
		}
		doorShutdown();
	}

	test "a wireframe triangle leaves its centre clear and colours its edges, a filled one colours both" {
		when (voidDummy) { return; }
		openDoor();
		const lines = drawn(true);
		assert lines[0] == BLACK;
		assert lines[1] >= 1 && lines[1] <= 4;
		const filled = drawn(false);
		assert filled[0] == GREEN;
		assert filled[1] >= 5;
		doorShutdown();
	}
}
