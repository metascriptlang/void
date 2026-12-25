import { shaderProgram } from "../shader/program";
import {
	Vec2f, Vec4f, Vec4u, binding, builtin, bitcastF32toU32, vec4f,
} from "../shader/std";
import { uniformSize } from "../shader/uniform";
import { BufferId } from "../gpu/handles";

struct SnapshotParams {
	tag: float32;
	scale: float32;
	mask: float32;
	bias: float32;
}

struct ExpectedParams {
	bits: Vec4f;
	color: Vec4f;
}

struct SnapshotBits {
	tag: uint32;
	scale: float32;
	mask: uint32;
	bias: float32;
}

struct ExpectedBits {
	bits: Vec4u;
	color: Vec4f;
}

struct VertexInput { position: Vec2f; }
struct VertexOutput { @builtin(position) position: Vec4f; }
struct OneBlock { @binding(0) params: SnapshotParams; }
struct TwoBlocks {
	@binding(0) params: SnapshotParams;
	@binding(1) expected: ExpectedParams;
}

function snapshotVs(input: VertexInput): VertexOutput {
	return { position: vec4f(input.position.x, input.position.y, 0.0, 1.0) };
}

function snapshotColor(
	tagValue: float32, scale: float32, maskValue: float32, biasValue: float32,
): Vec4f {
	const tag = bitcastF32toU32(tagValue);
	const mask = bitcastF32toU32(maskValue);
	const gain = bitcastF32toU32(scale);
	const bias = bitcastF32toU32(biasValue);
	const first = tag == 0xA5C30001 && mask == 0xFFFFFFFF;
	const floatFirst = tag == 0x3F800000 && mask == 0x3F000000;
	if ((first || floatFirst) && gain == 0xC0000000 && bias == 0x3F000000) {
		return vec4f(1.0, 0.0, 0.0, 1.0);
	}
	const second = tag == 0xD5C30002 && mask == 0x7FFFFFFF;
	const floatSecond = tag == 0x40000000 && mask == 0x3F800000;
	if ((second || floatSecond) && gain == 0x40000000 && bias == 0xBF000000) {
		return vec4f(0.0, 1.0, 0.0, 1.0);
	}
	return vec4f(0.0, 0.0, 1.0, 1.0);
}

function oneFs(b: OneBlock): Vec4f {
	return snapshotColor(b.params.tag, b.params.scale, b.params.mask, b.params.bias);
}

function twoFs(b: TwoBlocks): Vec4f {
	if (bitcastF32toU32(b.params.tag) != bitcastF32toU32(b.expected.bits.x) ||
		bitcastF32toU32(b.params.scale) != bitcastF32toU32(b.expected.bits.y) ||
		bitcastF32toU32(b.params.mask) != bitcastF32toU32(b.expected.bits.z) ||
		bitcastF32toU32(b.params.bias) != bitcastF32toU32(b.expected.bits.w)) {
		return vec4f(0.0, 0.0, 1.0, 1.0);
	}
	return b.expected.color;
}

shaderProgram(snapshotOne, snapshotVs, oneFs);
shaderProgram(snapshotTwo, snapshotVs, twoFs);

when (!voidDummy && !voidVulkan && !voidGlCore && (macos || windows)) {
	import { Vec4 } from "../math/math3d";
	import { Face, RenderState, Compare } from "../gpu/state";
	import { PipelineCache, closePipelines, pipelineFor } from "../gpu/pipeline";
	import {
		NO_DEPTH, RenderTarget, beginPass, layoutOf,
	} from "../gpu/target";
	import { endPass, programLayout } from "../gpu/door";
	import {
		DOOR_BINDING_LENGTH, DOOR_BINDING_INDEX_BUFFER,
	} from "../gpu/doorWords";
	import {
		DOOR_BUFFER_VERTEX, DOOR_BUFFER_INDEX, DOOR_BUFFER_INDIRECT,
		PixelFormat, LoadAction, doorSetup, doorShutdown, doorMakeBufferOf,
		doorApplyPipeline, doorApplyBindings, doorApplyUniformsOf,
		doorApplyScissor, doorDraw, doorDrawIndirect, ReadState, doorFinishRead, doorReadTexture, doorStartRead,
		doorSubmitFrame,
	} from "../gpu/doorGpu";

	when (macos) {
		import { metalSystemDevice } from "./metalDevice.h";
		@compile("./metalDevice.m");
	} else {
		import { doorSetupWith } from "../gpu/doorGpu.ms";
		import { D3D12_DEBUG_LAYER } from "./d3d12DebugLayer";
	}

	const SIZE: int32 = 8;
	const RED: uint32 = 0xFF0000FF;
	const GREEN: uint32 = 0xFF00FF00;
	const YELLOW: uint32 = 0xFF00FFFF;
	const CLEAR: Vec4 = { x: 0.0, y: 0.0, z: 0.0, w: 1.0 };
	const POISON: ExpectedBits = {
		bits: { x: 0, y: 0, z: 0, w: 0 },
		color: { x: 0.0, y: 0.0, z: 0.0, w: 0.0 },
	};

	function applyAndPoison<T>(slot: int32, ref values: Vec<T>, poison: T): void {
		when (uniformSnapshotBroken) {
			for (let i: int32 = 0; i < values.length; i++) { values[i] = poison; }
		}
		doorApplyUniformsOf(slot, values);
		for (let i: int32 = 0; i < values.length; i++) { values[i] = poison; }
	}

	function pixel(bytes: Readonly<Span<uint8>>, x: int32, y: int32): uint32 {
		const at = (y * SIZE + x) * 4;
		return (bytes[at] as uint32) | ((bytes[at + 1] as uint32) << 8) |
			((bytes[at + 2] as uint32) << 16) | ((bytes[at + 3] as uint32) << 24);
	}

	function consume(mode: int32, indirect: uint32, x: int32, y: int32): void {
		doorApplyScissor(x, y, SIZE / 2, SIZE / 2);
		if (mode == 2) { doorDrawIndirect(indirect as BufferId, 0, 1); }
		else { doorDraw(0, 6, 1); }
	}

	function snapshots<T>(
		a: Vec<T>, b: Vec<T>, poison: T,
		firstBits: Vec4u, secondBits: Vec4u,
		two: boolean, mode: int32,
	): void {
		when (macos) { doorSetup(metalSystemDevice(), null, 2, 0, 1); }
		else {
			doorSetupWith({
				device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1,
				warp: true, debug: D3D12_DEBUG_LAYER,
			});
		}
		defer doorShutdown();
		const target = RenderTarget.allocate(SIZE, SIZE, PixelFormat.Rgba8, false);
		defer target.close();
		const layout = layoutOf([target.asColor(LoadAction.Clear, CLEAR)], NO_DEPTH);
		const cache = PipelineCache.empty();
		defer closePipelines(cache);
		const state = RenderState.defaults().withCulling(Face.None)
			.withDepth(false, Compare.Always);
		const program = two ? snapshotTwo : snapshotOne;
		const pipeline = pipelineFor(
			cache, program, programLayout(program), mode != 0, state, layout,
		);
		const vertices: Vec<float32> = [-1, -1, 1, -1, 1, 1, -1, -1, 1, 1, -1, 1];
		const indices: Vec<uint16> = [0, 1, 2, 3, 4, 5];
		const args: Vec<uint32> = [6, 1, 0, 0, 0];
		const indirect = doorMakeBufferOf(DOOR_BUFFER_INDIRECT, args);
		let words: Vec<uint32> = new Array(DOOR_BINDING_LENGTH);
		words[0] = doorMakeBufferOf(DOOR_BUFFER_VERTEX, vertices);
		if (mode != 0) {
			words[DOOR_BINDING_INDEX_BUFFER] = doorMakeBufferOf(DOOR_BUFFER_INDEX, indices);
		}
		for (let frame: int32 = 0; frame < 2; frame++) {
			let first = a;
			let second = b;
			let expectedA: Vec<ExpectedBits> = [{
				bits: firstBits, color: { x: 1.0, y: 0.0, z: 0.0, w: 1.0 },
			}];
			let expectedB: Vec<ExpectedBits> = [{
				bits: secondBits, color: { x: 0.0, y: 1.0, z: 0.0, w: 1.0 },
			}];
			let expectedC: Vec<ExpectedBits> = [{
				bits: secondBits, color: { x: 1.0, y: 1.0, z: 0.0, w: 1.0 },
			}];
			beginPass([target.asColor(LoadAction.Clear, CLEAR)], NO_DEPTH);
			doorApplyPipeline(pipeline);
			doorApplyBindings(words, [0]);
			applyAndPoison(0, first, poison);
			if (two) { applyAndPoison(1, expectedA, POISON); }
			consume(mode, indirect, 0, 0);
			applyAndPoison(0, second, poison);
			if (two) { applyAndPoison(1, expectedB, POISON); }
			consume(mode, indirect, SIZE / 2, 0);
			consume(mode, indirect, 0, SIZE / 2);
			if (two) { applyAndPoison(1, expectedC, POISON); }
			consume(mode, indirect, SIZE / 2, SIZE / 2);
			endPass();
			let bytes: Vec<uint8> = new Array(SIZE * SIZE * 4);
			assert doorReadTexture(target.image, 0, 0, SIZE, SIZE, bytes) == 1;
			let later: Vec<uint8> = new Array(bytes.length);
			assert doorFinishRead(doorStartRead(target.image, 0, 0, SIZE, SIZE), later) == ReadState.Done;
			for (let at = 0; at < bytes.length; at++) { assert later[at] == bytes[at]; }
			assert pixel(bytes, 1, 1) == RED;
			assert pixel(bytes, 6, 1) == GREEN;
			assert pixel(bytes, 1, 6) == GREEN;
			assert pixel(bytes, 6, 6) == (two ? YELLOW : GREEN);
			doorSubmitFrame();
		}
	}

	test "mixed struct uniforms snapshot both blocks before draw and survive later writes" {
		assert sizeof(SnapshotBits) == uniformSize<SnapshotParams>();
		assert sizeof(ExpectedBits) == uniformSize<ExpectedParams>();
		const a: Vec<SnapshotBits> = [{
			tag: 0xA5C30001, scale: -2.0, mask: 0xFFFFFFFF, bias: 0.5,
		}];
		const b: Vec<SnapshotBits> = [{
			tag: 0xD5C30002, scale: 2.0, mask: 0x7FFFFFFF, bias: -0.5,
		}];
		const zero: SnapshotBits = { tag: 0, scale: 0.0, mask: 0, bias: 0.0 };
		for (const two of [false, true]) {
			for (let mode: int32 = 0; mode < 3; mode++) {
				snapshots(a, b, zero,
					{ x: 0xA5C30001, y: 0xC0000000, z: 0xFFFFFFFF, w: 0x3F000000 },
					{ x: 0xD5C30002, y: 0x40000000, z: 0x7FFFFFFF, w: 0xBF000000 },
					two, mode);
			}
		}
	}

	test "uint32 and float32 arrays keep their original uniform bits after apply" {
		const a: Vec<uint32> = [0xA5C30001, 0xC0000000, 0xFFFFFFFF, 0x3F000000];
		const b: Vec<uint32> = [0xD5C30002, 0x40000000, 0x7FFFFFFF, 0xBF000000];
		const fa: Vec<float32> = [1.0, -2.0, 0.5, 0.5];
		const fb: Vec<float32> = [2.0, 2.0, 1.0, -0.5];
		for (const two of [false, true]) {
			snapshots(a, b, 0 as uint32,
				{ x: 0xA5C30001, y: 0xC0000000, z: 0xFFFFFFFF, w: 0x3F000000 },
				{ x: 0xD5C30002, y: 0x40000000, z: 0x7FFFFFFF, w: 0xBF000000 },
				two, 0);
			snapshots(fa, fb, 0.0 as float32,
				{ x: 0x3F800000, y: 0xC0000000, z: 0x3F000000, w: 0x3F000000 },
				{ x: 0x40000000, y: 0x40000000, z: 0x3F800000, w: 0xBF000000 },
				two, 0);
		}
	}

	test "a block applied before the uniform ring grows inside a frame still draws beside one applied after" {
		when (macos) { doorSetup(metalSystemDevice(), null, 2, 0, 1); }
		else {
			doorSetupWith({
				device: null, context: null, colorFormat: "rgba8unorm", sampleCount: 1,
				warp: true, debug: D3D12_DEBUG_LAYER,
			});
		}
		defer doorShutdown();
		const target = RenderTarget.allocate(SIZE, SIZE, PixelFormat.Rgba8, false);
		defer target.close();
		const layout = layoutOf([target.asColor(LoadAction.Clear, CLEAR)], NO_DEPTH);
		const cache = PipelineCache.empty();
		defer closePipelines(cache);
		const state = RenderState.defaults().withCulling(Face.None).withDepth(false, Compare.Always);
		const pipeline = pipelineFor(cache, snapshotTwo, programLayout(snapshotTwo), false, state, layout);
		const vertices: Vec<float32> = [-1, -1, 1, -1, 1, 1, -1, -1, 1, 1, -1, 1];
		let words: Vec<uint32> = new Array(DOOR_BINDING_LENGTH);
		words[0] = doorMakeBufferOf(DOOR_BUFFER_VERTEX, vertices);
		const a: Vec<uint32> = [0xA5C30001, 0xC0000000, 0xFFFFFFFF, 0x3F000000];
		const b: Vec<uint32> = [0xD5C30002, 0x40000000, 0x7FFFFFFF, 0xBF000000];
		const appliesPastTheFirstRing: int32 = 300;
		for (let frame: int32 = 0; frame < 2; frame++) {
			let expectedA: Vec<ExpectedBits> = [{
				bits: { x: 0xA5C30001, y: 0xC0000000, z: 0xFFFFFFFF, w: 0x3F000000 },
				color: { x: 1.0, y: 0.0, z: 0.0, w: 1.0 },
			}];
			let expectedB: Vec<ExpectedBits> = [{
				bits: { x: 0xD5C30002, y: 0x40000000, z: 0x7FFFFFFF, w: 0xBF000000 },
				color: { x: 0.0, y: 1.0, z: 0.0, w: 1.0 },
			}];
			beginPass([target.asColor(LoadAction.Clear, CLEAR)], NO_DEPTH);
			doorApplyPipeline(pipeline);
			doorApplyBindings(words, [0]);
			doorApplyUniformsOf(0, a);
			for (let i: int32 = 0; i < appliesPastTheFirstRing; i++) { doorApplyUniformsOf(1, expectedB); }
			doorApplyUniformsOf(1, expectedA);
			consume(0, 0, 0, 0);
			doorApplyUniformsOf(0, b);
			doorApplyUniformsOf(1, expectedB);
			consume(0, 0, SIZE / 2, SIZE / 2);
			endPass();
			let bytes: Vec<uint8> = new Array(SIZE * SIZE * 4);
			assert doorReadTexture(target.image, 0, 0, SIZE, SIZE, bytes) == 1;
			assert pixel(bytes, 1, 1) == RED;
			assert pixel(bytes, 6, 6) == GREEN;
			doorSubmitFrame();
		}
	}
} else {
	test "uniform snapshot readback requires Metal or D3D12 WARP" {
		console.log("doorUniformCheck: needs native Metal or D3D12 WARP, not dummy");
		assert false;
	}
}
