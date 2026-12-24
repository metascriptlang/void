// h3d.mat.Pass' fixed-function half as a plain value, changed by copies (docs/VOID3D.md, "Shared
// with void2d").

import { stop } from "../stop";
import { Blend, BlendMode, ColorChannel, Compare, Face, Operation } from "./modes";
import { Stencil } from "./stencil";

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

export const COLOR_MASK_ALL: BitSet<ColorChannel> = (15 as uint8) as BitSet<ColorChannel>;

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

const REVERSED: Compare[8] = [
	Compare.Always, Compare.Never, Compare.Equal, Compare.NotEqual,
	Compare.Less, Compare.LessEqual, Compare.Greater, Compare.GreaterEqual,
];

// Pass.reverseDepthTest: the state that keeps the same pixels in a target whose depth runs from 1
// at the near plane to 0 at the far one.
export function withReversedDepth(this state: RenderState): RenderState {
	return {
		...state, depthTest: REVERSED[state.depthTest as int32],
		depthBias: -state.depthBias, depthSlope: -state.depthSlope,
	};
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
