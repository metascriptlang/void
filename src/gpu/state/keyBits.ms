// The words a pipeline is keyed on: a RenderState packed into 32 bits the way Heaps' BitsBuilder
// packs Pass.bits, and its stencil into two words of its own.

import { stop } from "../stop";
import { Blend, BlendMode, ColorChannel, Compare, Face, Operation, StencilOp } from "./modes";
import { COLOR_MASK_ALL, RenderState } from "./renderState";
import { Stencil, StencilFace } from "./stencil";

// Bit layout of `bits()`, low to high: one table read by both `bits` and `fromBits`.
struct BitField {
	shift: int32;
	width: int32;
}

const CULLING: BitField = { shift: 0, width: 2 };
const DEPTH_WRITE: BitField = { shift: 2, width: 1 };
const DEPTH_TEST: BitField = { shift: 3, width: 3 };
const BLEND_SOURCE: BitField = { shift: 6, width: 4 };
const BLEND_DESTINATION: BitField = { shift: 10, width: 4 };
const BLEND_ALPHA_SOURCE: BitField = { shift: 14, width: 4 };
const BLEND_ALPHA_DESTINATION: BitField = { shift: 18, width: 4 };
const BLEND_OPERATION: BitField = { shift: 22, width: 3 };
const BLEND_ALPHA_OPERATION: BitField = { shift: 25, width: 3 };
const COLOR_MASK: BitField = { shift: 28, width: 4 };

function field(value: int32, f: BitField): uint32 {
	return (value as uint32) << (f.shift as uint32);
}

function extract(bits: uint32, f: BitField): int32 {
	return ((bits & fieldMask(f)) >> (f.shift as uint32)) as int32;
}

function fieldMask(f: BitField): uint32 {
	return (((1 as uint32) << (f.width as uint32)) - 1) << (f.shift as uint32);
}

export function bits(this state: RenderState): uint32 {
	return field(state.culling as int32, CULLING) |
		field(state.depthWrite ? 1 : 0, DEPTH_WRITE) |
		field(state.depthTest as int32, DEPTH_TEST) |
		field(state.blendSource as int32, BLEND_SOURCE) |
		field(state.blendDestination as int32, BLEND_DESTINATION) |
		field(state.blendAlphaSource as int32, BLEND_ALPHA_SOURCE) |
		field(state.blendAlphaDestination as int32, BLEND_ALPHA_DESTINATION) |
		field(state.blendOperation as int32, BLEND_OPERATION) |
		field(state.blendAlphaOperation as int32, BLEND_ALPHA_OPERATION) |
		field((state.colorMask as uint32) as int32, COLOR_MASK);
}

// Pass.loadBits
export function fromBits(this typeof RenderState, bits: uint32): RenderState {
	return {
		culling: extract(bits, CULLING) as Face,
		depthWrite: extract(bits, DEPTH_WRITE) != 0,
		depthTest: extract(bits, DEPTH_TEST) as Compare,
		blendSource: extract(bits, BLEND_SOURCE) as Blend,
		blendDestination: extract(bits, BLEND_DESTINATION) as Blend,
		blendAlphaSource: extract(bits, BLEND_ALPHA_SOURCE) as Blend,
		blendAlphaDestination: extract(bits, BLEND_ALPHA_DESTINATION) as Blend,
		blendOperation: extract(bits, BLEND_OPERATION) as Operation,
		blendAlphaOperation: extract(bits, BLEND_ALPHA_OPERATION) as Operation,
		colorMask: (extract(bits, COLOR_MASK) as uint8) as BitSet<ColorChannel>,
		stencil: null,
		depthBias: 0,
		depthSlope: 0.0,
		depthClamp: false,
		wireframe: false,
	};
}

// The stencil does not fit in `bits()`, so it has two key words of its own: ops (front face in the
// low 12 bits, back face above it, a presence bit) and masks. Both are 0 when `stencil` is null,
// which is the key every state had before stencils existed; the presence bit keeps a stencil with
// writeMask 0 and Always/Keep ops from reading as no stencil.
const FACE_COMPARE: BitField = { shift: 0, width: 3 };
const FACE_FAIL_OP: BitField = { shift: 3, width: 3 };
const FACE_DEPTH_FAIL_OP: BitField = { shift: 6, width: 3 };
const FACE_PASS_OP: BitField = { shift: 9, width: 3 };
const FACE_BITS: BitField = { shift: 0, width: 12 };
const BACK_SHIFT: int32 = 12;
const STENCIL_PRESENT: BitField = { shift: 24, width: 1 };
const STENCIL_READ_MASK: BitField = { shift: 0, width: 8 };
const STENCIL_WRITE_MASK: BitField = { shift: 8, width: 8 };

function faceBits(face: StencilFace): uint32 {
	return field(face.compare as int32, FACE_COMPARE) |
		field(face.failOp as int32, FACE_FAIL_OP) |
		field(face.depthFailOp as int32, FACE_DEPTH_FAIL_OP) |
		field(face.passOp as int32, FACE_PASS_OP);
}

function faceFromBits(bits: uint32): StencilFace {
	return {
		compare: extract(bits, FACE_COMPARE) as Compare,
		failOp: extract(bits, FACE_FAIL_OP) as StencilOp,
		depthFailOp: extract(bits, FACE_DEPTH_FAIL_OP) as StencilOp,
		passOp: extract(bits, FACE_PASS_OP) as StencilOp,
	};
}

// The ops key word of the state's stencil, 0 without one.
export function stencilOps(this state: RenderState): uint32 {
	const stencil: Stencil | null = state.stencil;
	if (stencil == null) { return 0; }
	return faceBits(stencil.front) | (faceBits(stencil.back) << (BACK_SHIFT as uint32)) |
		field(1, STENCIL_PRESENT);
}

// The masks key word of the state's stencil, 0 without one.
export function stencilMasks(this state: RenderState): uint32 {
	const stencil: Stencil | null = state.stencil;
	if (stencil == null) { return 0; }
	return field(stencil.readMask as int32, STENCIL_READ_MASK) |
		field(stencil.writeMask as int32, STENCIL_WRITE_MASK);
}

@noinline function stopOnStrayStencilBits(ops: uint32, masks: uint32): never {
	stop(`stencil key words ops=${ops} masks=${masks} set bits no stencil field owns`);
}

// The stencil the two key words of `stencilOps` and `stencilMasks` were made from, with
// reference 0: the key does not hold it.
export function fromStencilWords(
	this typeof RenderState,
	ops: uint32,
	masks: uint32,
): Stencil | null {
	const present: boolean = extract(ops, STENCIL_PRESENT) != 0;
	const owned: uint32 = fieldMask(STENCIL_PRESENT) |
		(fieldMask(FACE_BITS) << (BACK_SHIFT as uint32)) | fieldMask(FACE_BITS);
	const ownedMasks: uint32 = fieldMask(STENCIL_READ_MASK) | fieldMask(STENCIL_WRITE_MASK);
	if ((ops & ~owned) != 0 || (masks & ~ownedMasks) != 0) { stopOnStrayStencilBits(ops, masks); }
	if (!present) {
		if (ops != 0 || masks != 0) { stopOnStrayStencilBits(ops, masks); }
		return null;
	}
	return {
		front: faceFromBits(ops),
		back: faceFromBits(ops >> (BACK_SHIFT as uint32)),
		readMask: extract(masks, STENCIL_READ_MASK) as uint8,
		writeMask: extract(masks, STENCIL_WRITE_MASK) as uint8,
		reference: 0,
	};
}

const LAYOUT: Vec<BitField> = [
	CULLING,
	DEPTH_WRITE,
	DEPTH_TEST,
	BLEND_SOURCE,
	BLEND_DESTINATION,
	BLEND_ALPHA_SOURCE,
	BLEND_ALPHA_DESTINATION,
	BLEND_OPERATION,
	BLEND_ALPHA_OPERATION,
	COLOR_MASK,
];

function fits(lastOrdinal: int32, f: BitField): boolean {
	return lastOrdinal < (1 << f.width);
}

test "bit fields do not overlap and fill the word" {
	let seen: uint32 = 0;
	for (const f of LAYOUT) {
		assert (seen & fieldMask(f)) == 0;
		seen = seen | fieldMask(f);
	}
	assert seen == 0xFFFFFFFF;
}

test "every enum's last ordinal fits its field" {
	assert fits(Face.Front as int32, CULLING);
	assert fits(Compare.LessEqual as int32, DEPTH_TEST);
	assert fits(Blend.OneMinusDestinationColor as int32, BLEND_SOURCE);
	assert fits(Blend.OneMinusDestinationColor as int32, BLEND_DESTINATION);
	assert fits(Blend.OneMinusDestinationColor as int32, BLEND_ALPHA_SOURCE);
	assert fits(Blend.OneMinusDestinationColor as int32, BLEND_ALPHA_DESTINATION);
	assert fits(Operation.Max as int32, BLEND_OPERATION);
	assert fits(Operation.Max as int32, BLEND_ALPHA_OPERATION);
	assert fits(COLOR_MASK_ALL as uint32 as int32, COLOR_MASK);
	assert fits(Compare.LessEqual as int32, FACE_COMPARE);
	assert fits(StencilOp.DecrementWrap as int32, FACE_FAIL_OP);
	assert fits(StencilOp.DecrementWrap as int32, FACE_DEPTH_FAIL_OP);
	assert fits(StencilOp.DecrementWrap as int32, FACE_PASS_OP);
}

test "stencil fields tile the face and the masks word without overlap" {
	const face: Vec<BitField> = [FACE_COMPARE, FACE_FAIL_OP, FACE_DEPTH_FAIL_OP, FACE_PASS_OP];
	let seen: uint32 = 0;
	for (const f of face) {
		assert (seen & fieldMask(f)) == 0;
		seen = seen | fieldMask(f);
	}
	assert seen == fieldMask(FACE_BITS);
	assert (fieldMask(STENCIL_READ_MASK) & fieldMask(STENCIL_WRITE_MASK)) == 0;
	assert (fieldMask(STENCIL_PRESENT) & (fieldMask(FACE_BITS) << (BACK_SHIFT as uint32))) == 0;
}

test "known states pack to the bits the pipeline cache keys were built on" {
	const defaults: uint32 = 0xF0040435;
	const alpha: uint32 = 0xF01818B5;
	const unwritten: uint32 = 0x00040402;
	const subtract: uint32 = 0xF48080B5;
	assert RenderState.defaults().bits() == defaults;
	assert RenderState.defaults().withBlendMode(BlendMode.Alpha).bits() == alpha;
	assert RenderState.defaults()
		.withDepth(false, Compare.Always)
		.withCulling(Face.Front)
		.withColorMask(false, false, false, false)
		.bits() == unwritten;
	assert RenderState.defaults().withBlendMode(BlendMode.Subtract).bits() == subtract;
}
