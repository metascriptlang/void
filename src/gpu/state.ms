import { stop } from "./stop";

// Render state of a material pass: port of the fixed-function half of h3d.mat.Pass
// (culling, depth, blend, colorMask), the one render-state value both render layers share —
// h3d.mat.BlendMode is h2d's (`h3d/mat/BlendMode.hx:3`), so it goes through the GPU door
// with the state it selects (docs/VOID3D.md, "Shared with void2d"). Shader lists,
// depth clamp and wireframe are not ported: a Material names one sokol-shdc program instead.
// Stencil is ported as an optional value outside `bits()`, which is full; see `Stencil`.
//
// The state is a plain value; `bits()` packs it into the uint32 that the pipeline cache keys
// on, the way Heaps' BitsBuilder packs Pass.bits, and `RenderState.fromBits` reads it back.

// h3d.mat.Data.Face; Both is not ported (sokol has no cull-all mode).
export enum Face {
	None,
	Back,
	Front,
}

// h3d.mat.Data.Compare
export enum Compare {
	Always,
	Never,
	Equal,
	NotEqual,
	Greater,
	GreaterEqual,
	Less,
	LessEqual,
}

// h3d.mat.Data.Blend, without the constant-color factors (WebGL only in Heaps).
export enum Blend {
	One,
	Zero,
	SourceAlpha,
	SourceColor,
	DestinationAlpha,
	DestinationColor,
	OneMinusSourceAlpha,
	OneMinusSourceColor,
	OneMinusDestinationAlpha,
	OneMinusDestinationColor,
}

// h3d.mat.Data.Operation
export enum Operation {
	Add,
	Subtract,
	ReverseSubtract,
	Min,
	Max,
}

// h3d.mat.BlendMode
export enum BlendMode {
	None,
	Alpha,
	Add,
	AlphaAdd,
	SoftAdd,
	Multiply,
	AlphaMultiply,
	Erase,
	Screen,
	Subtract,
	Max,
	Min,
}

// h3d.mat.Data.StencilOp, in WebGPU's order; Heaps' Increment is the clamping one
// (`h3d/impl/DX12Driver.hx:3324`, INCR_SAT), IncrementWrap the wrapping one.
export enum StencilOp {
	Keep,
	Zero,
	Replace,
	Invert,
	IncrementClamp,
	DecrementClamp,
	IncrementWrap,
	DecrementWrap,
}

export enum ColorChannel {
	Red,
	Green,
	Blue,
	Alpha,
}

// h3d.mat.Data.Filter / Wrap, the members sokol has.
export enum FilterMode {
	Nearest,
	Linear,
}

export enum Wrap {
	Clamp,
	Repeat,
	Mirror,
}

export struct RenderState {
	culling: Face;
	depthWrite: boolean;
	depthTest: Compare;
	blendSource: Blend;
	blendDestination: Blend;
	blendAlphaSource: Blend;
	blendAlphaDestination: Blend;
	blendOperation: Operation;
	blendAlphaOperation: Operation;
	colorMask: BitSet<ColorChannel>;
	stencil: Stencil | null;
	// Pass.setDepthBias / h3d.impl.PipelineCache.setDepthBias: outside `bits()`, keyed on its own.
	// The constant is in the API's depth units (D3D: the format's minimum resolvable step, GL:
	// implementation defined), so only the slope scale means the same on every backend.
	depthBias: int32;
	depthSlope: float32;
	// Pass.depthClamp: outside `bits()`, keyed on its own. A clamped primitive past the near or far
	// plane still writes its depth, at the plane (WebGPU primitive.unclippedDepth).
	depthClamp: boolean;
	// Pass.wireframe: outside `bits()`, keyed on its own. Triangles draw as their edges (WebGPU has
	// no polygon mode; wgpu's PolygonMode::Line behind polygon-mode-line, native only).
	wireframe: boolean;
}

// One face of h3d.mat.Stencil: frontTest/frontSTfail/frontDPfail/frontPass.
export struct StencilFace {
	compare: Compare;
	failOp: StencilOp;
	depthFailOp: StencilOp;
	passOp: StencilOp;
}

// h3d.mat.Stencil. Heaps keeps `reference` in maskBits but keys its pipelines on the masks and ops
// alone (`h3d/impl/PipelineCache.hx:304`) and sets it per draw when it changed
// (`h3d/impl/DX12Driver.hx:2516`), so `reference` is outside the key words and a change of it makes
// no pipeline. `RenderState.stencil == null` is stencil testing off, a state apart from any mask.
export struct Stencil {
	front: StencilFace;
	back: StencilFace;
	readMask: uint8;
	writeMask: uint8;
	reference: uint8;
}

export const COLOR_MASK_ALL: BitSet<ColorChannel> = (15 as uint8) as BitSet<ColorChannel>;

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

// new h3d.mat.Stencil(): keep everything, Always, both masks 0xFF, reference 0.
export function defaults(this typeof Stencil): Stencil {
	const keep: StencilFace = {
		compare: Compare.Always,
		failOp: StencilOp.Keep,
		depthFailOp: StencilOp.Keep,
		passOp: StencilOp.Keep,
	};
	return { front: keep, back: keep, readMask: 0xFF, writeMask: 0xFF, reference: 0 };
}

// Stencil.setOp(stfail, dpfail, pass): both faces.
export function withOps(
	this stencil: Stencil,
	failOp: StencilOp,
	depthFailOp: StencilOp,
	passOp: StencilOp,
): Stencil {
	return {
		...stencil,
		front: { ...stencil.front, failOp: failOp, depthFailOp: depthFailOp, passOp: passOp },
		back: { ...stencil.back, failOp: failOp, depthFailOp: depthFailOp, passOp: passOp },
	};
}

// Stencil.setFunc(f, reference, readMask, writeMask) without the reference, which withReference
// sets: both faces.
export function withFunc(
	this stencil: Stencil,
	compare: Compare,
	readMask: uint8,
	writeMask: uint8,
): Stencil {
	return {
		...stencil,
		front: { ...stencil.front, compare: compare },
		back: { ...stencil.back, compare: compare },
		readMask: readMask,
		writeMask: writeMask,
	};
}

export function withReference(this stencil: Stencil, reference: uint8): Stencil {
	return { ...stencil, reference: reference };
}

// new h3d.mat.Pass(): back faces culled, depth written and tested with Less, no blending.
export function defaults(this typeof RenderState): RenderState {
	return {
		culling: Face.Back,
		depthWrite: true,
		depthTest: Compare.Less,
		blendSource: Blend.One,
		blendDestination: Blend.Zero,
		blendAlphaSource: Blend.One,
		blendAlphaDestination: Blend.Zero,
		blendOperation: Operation.Add,
		blendAlphaOperation: Operation.Add,
		colorMask: COLOR_MASK_ALL,
		stencil: null,
		depthBias: 0,
		depthSlope: 0.0,
		depthClamp: false,
		wireframe: false,
	};
}

// Pass.depth(write, test)
export function withDepth(this state: RenderState, write: boolean, test: Compare): RenderState {
	return { ...state, depthWrite: write, depthTest: test };
}

export function withDepthBias(this state: RenderState, bias: int32, slope: float32): RenderState {
	if (!Number.isFinite(slope)) { stop(`depth bias slope ${slope} is not a finite number`); }
	return { ...state, depthBias: bias, depthSlope: slope };
}

export function withDepthClamp(this state: RenderState, clamp: boolean): RenderState {
	return { ...state, depthClamp: clamp };
}

export function withWireframe(this state: RenderState, wireframe: boolean): RenderState {
	return { ...state, wireframe: wireframe };
}

export function withStencil(this state: RenderState, stencil: Stencil | null): RenderState {
	return { ...state, stencil: stencil };
}

export function withCulling(this state: RenderState, culling: Face): RenderState {
	return { ...state, culling: culling };
}

// Pass.blend(src, dst): the same factors for color and alpha.
export function withBlend(this state: RenderState, source: Blend, destination: Blend): RenderState {
	return {
		...state,
		blendSource: source,
		blendDestination: destination,
		blendAlphaSource: source,
		blendAlphaDestination: destination,
	};
}

// Pass.setColorMask(r, g, b, a)
export function withColorMask(
	this state: RenderState,
	red: boolean,
	green: boolean,
	blue: boolean,
	alpha: boolean,
): RenderState {
	let mask: BitSet<ColorChannel> = 0 as BitSet<ColorChannel>;
	if (red) { mask = mask.incl(ColorChannel.Red); }
	if (green) { mask = mask.incl(ColorChannel.Green); }
	if (blue) { mask = mask.incl(ColorChannel.Blue); }
	if (alpha) { mask = mask.incl(ColorChannel.Alpha); }
	return { ...state, colorMask: mask };
}

// The same operation for color and alpha.
export function withOperation(this state: RenderState, operation: Operation): RenderState {
	return { ...state, blendOperation: operation, blendAlphaOperation: operation };
}

// setBlendMode's `blendAlphaSrc = One`: the source alpha is written unscaled.
function withAlphaSourceOne(this state: RenderState): RenderState {
	return { ...state, blendAlphaSource: Blend.One };
}

// Pass.setBlendMode
export function withBlendMode(this state: RenderState, mode: BlendMode): RenderState {
	const added: RenderState = state.withOperation(Operation.Add);
	return match (mode) {
		BlendMode.None => added.withBlend(Blend.One, Blend.Zero),
		BlendMode.Alpha => added
			.withBlend(Blend.SourceAlpha, Blend.OneMinusSourceAlpha)
			.withAlphaSourceOne(),
		BlendMode.Add => added.withBlend(Blend.SourceAlpha, Blend.One).withAlphaSourceOne(),
		BlendMode.AlphaAdd => added.withBlend(Blend.One, Blend.OneMinusSourceAlpha),
		BlendMode.SoftAdd => added
			.withBlend(Blend.OneMinusDestinationColor, Blend.One)
			.withAlphaSourceOne(),
		BlendMode.Multiply => added
			.withBlend(Blend.DestinationColor, Blend.Zero)
			.withAlphaSourceOne(),
		BlendMode.AlphaMultiply => added
			.withBlend(Blend.DestinationColor, Blend.OneMinusSourceAlpha),
		BlendMode.Erase => added.withBlend(Blend.Zero, Blend.OneMinusSourceColor),
		BlendMode.Screen => added.withBlend(Blend.One, Blend.OneMinusSourceColor),
		BlendMode.Subtract => added
			.withBlend(Blend.SourceAlpha, Blend.One)
			.withOperation(Operation.ReverseSubtract),
		BlendMode.Max => added.withBlend(Blend.One, Blend.One).withOperation(Operation.Max),
		BlendMode.Min => added.withBlend(Blend.One, Blend.One).withOperation(Operation.Min),
	};
}

export function blends(this state: RenderState): boolean {
	return !(state.blendSource == Blend.One && state.blendDestination == Blend.Zero
		&& state.blendAlphaSource == Blend.One && state.blendAlphaDestination == Blend.Zero
		&& state.blendOperation == Operation.Add && state.blendAlphaOperation == Operation.Add);
}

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

// One line for logs and cache diagnostics, in the spirit of Heaps' CachedPipeline.getFields.
// Allocates: keep it out of the frame loop.
export function toString(this state: RenderState): string {
	return `culling=${state.culling.toString()} depthWrite=${state.depthWrite}` +
		` depthTest=${state.depthTest.toString()}` +
		` blend=${state.blendSource.toString()},${state.blendDestination.toString()}` +
		` alphaBlend=${state.blendAlphaSource.toString()}` +
		`,${state.blendAlphaDestination.toString()}` +
		` operation=${state.blendOperation.toString()},${state.blendAlphaOperation.toString()}` +
		` colorMask=${state.colorMask as uint32}` +
		(state.stencil == null ? "" : ` stencil=${state.stencil.toString()}`) +
		(state.depthBias == 0 && state.depthSlope == 0.0 ? "" :
			` depthBias=${state.depthBias},${state.depthSlope}`) +
		(state.depthClamp ? " depthClamp" : "") +
		(state.wireframe ? " wireframe" : "");
}

function faceToString(face: StencilFace): string {
	return `${face.compare.toString()}/${face.failOp.toString()},` +
		`${face.depthFailOp.toString()},${face.passOp.toString()}`;
}

export function toString(this stencil: Stencil): string {
	return `front=${faceToString(stencil.front)} back=${faceToString(stencil.back)}` +
		` readMask=${stencil.readMask} writeMask=${stencil.writeMask}`;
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
