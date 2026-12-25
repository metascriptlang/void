import { shaderProgram } from "../../src/shader/program";
import {
	Texture2dArray, Texture3d, Vec2f, Vec4f, binding, builtin, sampleType, textureLoad, vec2i, vec3i,
	vec4f,
} from "../../src/shader/std";
import { Compare, Face, RenderState } from "../../src/gpu/state";
import { Vec4 } from "../../src/math/math3d";
import {
	DOOR_BUFFER_VERTEX, LoadAction, PixelFormat, doorMakeBufferOf, doorReadTexture, doorSetup,
	doorShutdown,
} from "../../src/gpu/doorGpu";
import { endPass, makeArrayImage, makeTextureView, makeVolumeImage, programLayout } from "../../src/gpu/door";
import {
	BINDING_LENGTH, BINDING_VERTEX_BUFFER, BINDING_VIEW, applyBindings, applyPipeline, draw,
} from "../../src/gpu/draw";
import { NO_DEPTH, RenderTarget, beginPass, layoutOf } from "../../src/gpu/target";
import { PipelineCache, closePipelines, pipelineFor } from "../../src/gpu/pipeline";
import { ImageId, NO_IMAGE } from "../../src/gpu/handles";

struct QuadInput {
	position: Vec2f;
}

struct QuadVarying {
	@builtin(position) position: Vec4f;
}

struct ImageBindings {
	@binding(0) @sampleType(unfilterable_float) layers: Texture2dArray;
	@binding(1) @sampleType(unfilterable_float) volume: Texture3d;
}

function quadVs(input: QuadInput): QuadVarying {
	return { position: vec4f(input.position.x, input.position.y, 0.0, 1.0) };
}

function leftLayerRightSliceFs(input: QuadVarying, b: ImageBindings): Vec4f {
	return input.position.x < 4.0 ?
		textureLoad(b.layers, vec2i(1, 0), 2, 0) : textureLoad(b.volume, vec3i(1, 0, 1), 0);
}

function controlFs(input: QuadVarying, b: ImageBindings): Vec4f {
	return input.position.x < 4.0 ?
		textureLoad(b.layers, vec2i(1, 0), 1, 0) : textureLoad(b.volume, vec3i(1, 0, 0), 0);
}

shaderProgram(imagePair, quadVs, leftLayerRightSliceFs);
shaderProgram(imageControl, quadVs, controlFs);

when (macos && !voidDummy && !voidVulkan && !voidGlCore) {
	import { metalSystemDevice } from "../../src/test/metalDevice.h";
	@compile("../../src/test/metalDevice.m");

	const SIZE: int32 = 8;

	// Red names the layer or slice, green the column, blue the row.
	function texelWord(x: int32, y: int32, depth: int32): uint32 {
		return (0xFF000000 | ((8 * (y + 1)) << 16) | ((8 * (x + 1)) << 8) | (16 * (depth + 1))) as uint32;
	}

	function words(depth: int32): Vec<uint32> {
		let all: Vec<uint32> = [];
		for (let d = 0; d < depth; d++) {
			for (let y = 0; y < 2; y++) {
				for (let x = 0; x < 2; x++) { all.push(texelWord(x, y, d)); }
			}
		}
		return all;
	}

	function quad(): Vec<float32> {
	return [-1, -1, 1, -1, 1, 1, -1, -1, 1, 1, -1, 1];
}

function pixel(bytes: Readonly<Span<uint8>>, x: int32, y: int32): uint32 {
		const at = (y * SIZE + x) * 4;
		return (bytes[at] as uint32) | ((bytes[at + 1] as uint32) << 8) |
			((bytes[at + 2] as uint32) << 16) | ((bytes[at + 3] as uint32) << 24);
	}

	function drawWith(
		program: int32, array: ImageId, volume: ImageId, target: RenderTarget, cache: PipelineCache,
	): Vec<uint8> {
		const black: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
		const layout = layoutOf([target.asColor(LoadAction.Clear, black)], NO_DEPTH);
		let bindings: Vec<uint32> = new Array(BINDING_LENGTH);
		bindings[BINDING_VERTEX_BUFFER] = doorMakeBufferOf(DOOR_BUFFER_VERTEX, quad());
		bindings[BINDING_VIEW] = makeTextureView(array);
		bindings[BINDING_VIEW + 1] = makeTextureView(volume);
		beginPass([target.asColor(LoadAction.Clear, black)], NO_DEPTH);
		applyPipeline(pipelineFor(
			cache, program, programLayout(program),
			false, RenderState.defaults().withCulling(Face.None).withDepth(false, Compare.Always), layout,
		));
		applyBindings(bindings);
		draw(0, 6, 1);
		endPass();
		let bytes: Vec<uint8> = new Array(SIZE * SIZE * 4);
		if (doorReadTexture(target.image, 0, 0, SIZE, SIZE, bytes) != 1) {
			throw new Error("READBACK failed");
		}
		return bytes;
	}

	function run(): void {
		const device = metalSystemDevice();
		if (device == null) { throw new Error("Metal device unavailable"); }
		doorSetup(device, null, 2, 0, 1);
		defer doorShutdown();
		const array = makeArrayImage(2, 2, 3, PixelFormat.Rgba8, words(3));
		const volume = makeVolumeImage(2, 2, 2, PixelFormat.Rgba8, words(2));
		if (array == NO_IMAGE || volume == NO_IMAGE) {
			throw new Error("an uploaded image was refused");
		}
		const target = RenderTarget.allocate(SIZE, SIZE, PixelFormat.Rgba8, false);
		defer target.close();
		const cache = PipelineCache.empty();
		defer closePipelines(cache);
		const bytes = drawWith(imagePair, array, volume, target, cache);
		const layer = pixel(bytes, 2, 4);
		const slice = pixel(bytes, 6, 4);
		console.log(`array layer 2 texel (1,0) = ${layer} expected ${texelWord(1, 0, 2)}`);
		console.log(`volume slice 1 texel (1,0) = ${slice} expected ${texelWord(1, 0, 1)}`);
		if (layer != texelWord(1, 0, 2)) { throw new Error("array layer 2 was not sampled"); }
		if (slice != texelWord(1, 0, 1)) { throw new Error("volume slice 1 was not sampled"); }
		const wrong = drawWith(imageControl, array, volume, target, cache);
		if (pixel(wrong, 2, 4) == texelWord(1, 0, 2) || pixel(wrong, 6, 4) == texelWord(1, 0, 1)) {
			throw new Error("the control draw read the expected texels, so this test cannot fail");
		}
		console.log("PASS door images: array layer 2 and volume slice 1 sampled, control draw differs");
	}

	run();
} else {
	throw new Error("doorImages requires native Metal");
}
