// An uploaded 3d image through the door: slices written once, one slice sampled by its z.
// Dummy runs the creation contract; Metal reads the sampled layer back from a draw.

import { shaderProgram } from "../shader/program";
import { Texture3d, Vec2f, Vec4f, binding, builtin, sampleType, textureLoad, vec3i, vec4f } from "../shader/std";
import { PixelFormat } from "../gpu/doorGpu.ms";
import { programLayout } from "../gpu/door";
import { NO_IMAGE, NO_VIEW } from "../gpu/handles";

const WIDTH = 2;
const HEIGHT = 2;
const DEPTH = 2;
const SIZE = 8;

struct QuadInput {
	position: Vec2f;
}

struct QuadVarying {
	@builtin(position) position: Vec4f;
}

struct VolumeBindings {
	@binding(0) @sampleType(unfilterable_float) volume: Texture3d;
}

function quadVs(input: QuadInput): QuadVarying {
	return { position: vec4f(input.position.x, input.position.y, 0.0, 1.0) };
}

function volumeFs(input: QuadVarying, b: VolumeBindings): Vec4f {
	return textureLoad(b.volume, vec3i(1, 0, 1), 0);
}

shaderProgram(volumeSample, quadVs, volumeFs);

// Red names the slice, green the column and blue the row, so a wrong layer, column or row differs.
function texelWord(x: int32, y: int32, slice: int32): uint32 {
	return (0xFF000000 | ((8 * (y + 1)) << 16) | ((8 * (x + 1)) << 8) | (16 * (slice + 1))) as uint32;
}

function sliceWords(): Vec<uint32> {
	let words: Vec<uint32> = [];
	for (let slice = 0; slice < DEPTH; slice++) {
		for (let y = 0; y < HEIGHT; y++) {
			for (let x = 0; x < WIDTH; x++) { words.push(texelWord(x, y, slice)); }
		}
	}
	return words;
}

when (voidDummy || (macos && !voidVulkan && !voidGlCore)) {
	import { Vec4 } from "../math/math3d";
	import {
		DOOR_BUFFER_VERTEX,
		LoadAction,
		doorMakeBufferOf,
		doorReadTexture,
		doorShutdown,
	} from "../gpu/doorGpu.ms";
	import { fullQuad as quad, openTestDevice as openDoor, plain } from "./testDoor";
	import { endPass, imageAlive, makeVolumeImage, makeTextureView } from "../gpu/door";
	import {
		BINDING_LENGTH, BINDING_VERTEX_BUFFER, BINDING_VIEW, applyBindings, applyPipeline, draw,
	} from "../gpu/draw";
	import { NO_DEPTH, RenderTarget, beginPass, layoutOf } from "../gpu/target";
	import { PipelineCache, closePipelines, pipelineFor } from "../gpu/pipeline";
}

when (voidDummy || (macos && !voidVulkan && !voidGlCore)) {
	test "makeVolumeImage keeps the slices it is given and refuses a size that is not exactly theirs" {
		openDoor();
		const words = sliceWords();
		const image = makeVolumeImage(WIDTH, HEIGHT, DEPTH, PixelFormat.Rgba8, words);
		assert image != NO_IMAGE && imageAlive(image);
		assert makeTextureView(image) != NO_VIEW;
		const oneSlice: Vec<uint32> = [texelWord(0, 0, 0), texelWord(1, 0, 0), texelWord(0, 1, 0), texelWord(1, 1, 0)];
		assert makeVolumeImage(WIDTH, HEIGHT, DEPTH, PixelFormat.Rgba8, oneSlice) == NO_IMAGE;
		assert makeVolumeImage(WIDTH, HEIGHT, 0, PixelFormat.Rgba8, words) == NO_IMAGE;
		assert makeVolumeImage(0, HEIGHT, DEPTH, PixelFormat.Rgba8, words) == NO_IMAGE;
		assert makeVolumeImage(WIDTH, HEIGHT, DEPTH, PixelFormat.Depth, words) == NO_IMAGE;
		const single = makeVolumeImage(WIDTH, HEIGHT, 1, PixelFormat.Rgba8, oneSlice);
		assert single != NO_IMAGE && makeTextureView(single) != NO_VIEW;
		doorShutdown();
	}

	test "a draw reads slice 1 of an uploaded volume and no other slice or texel" {
		when (voidDummy) { return; }
		openDoor();
		const image = makeVolumeImage(WIDTH, HEIGHT, DEPTH, PixelFormat.Rgba8, sliceWords());
		const black: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
		const target: RenderTarget = RenderTarget.allocate(SIZE, SIZE, PixelFormat.Rgba8, false);
		const layout = layoutOf([target.asColor(LoadAction.Clear, black)], NO_DEPTH);
		const cache = PipelineCache.empty();
		let words: Vec<uint32> = new Array(BINDING_LENGTH);
		words[BINDING_VERTEX_BUFFER] = doorMakeBufferOf(DOOR_BUFFER_VERTEX, quad());
		words[BINDING_VIEW] = makeTextureView(image);
		beginPass([target.asColor(LoadAction.Clear, black)], NO_DEPTH);
		applyPipeline(pipelineFor(cache, volumeSample, programLayout(volumeSample), false, plain(), layout));
		applyBindings(words);
		draw(0, 6, 1);
		endPass();
		let bytes: Vec<uint8> = new Array(SIZE * SIZE * 4);
		if (doorReadTexture(target.image, 0, 0, SIZE, SIZE, bytes) != 1) {
			console.log("doorArrayImageCheck: readTexture refused the target");
			unreachable;
		}
		const at = (4 * SIZE + 4) * 4;
		const got = (bytes[at] as uint32) | ((bytes[at + 1] as uint32) << 8) |
			((bytes[at + 2] as uint32) << 16) | ((bytes[at + 3] as uint32) << 24);
		assert got == texelWord(1, 0, 1);
		assert got != texelWord(1, 0, 0);
		assert got != texelWord(0, 0, 1);
		closePipelines(cache);
		target.close();
		doorShutdown();
	}
}
