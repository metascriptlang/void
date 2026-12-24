// Render state of a material pass: port of the fixed-function half of h3d.mat.Pass
// (culling, depth, blend, colorMask), the one render-state value both render layers share —
// h3d.mat.BlendMode is h2d's (`h3d/mat/BlendMode.hx:3`), so it goes through the GPU door
// with the state it selects (docs/VOID3D.md, "Shared with void2d"). Shader lists,
// depth clamp and wireframe are not ported: a Material names one sokol-shdc program instead.
// Stencil is ported as an optional value outside `bits()`, which is full; see `Stencil`.
//
// The state is a plain value; `bits()` packs it into the uint32 that the pipeline cache keys
// on, the way Heaps' BitsBuilder packs Pass.bits, and `RenderState.fromBits` reads it back.

export {
	Face,
	Compare,
	Blend,
	Operation,
	BlendMode,
	StencilOp,
	ColorChannel,
	FilterMode,
	Wrap,
} from "./state/modes";
export {
	StencilFace,
	Stencil,
	defaults,
	withOps,
	withFunc,
	withReference,
	toString,
} from "./state/stencil";
export {
	RenderState,
	COLOR_MASK_ALL,
	defaults,
	withDepth,
	withDepthBias,
	withReversedDepth,
	withDepthClamp,
	withWireframe,
	withStencil,
	withCulling,
	withBlend,
	withColorMask,
	withOperation,
	withBlendMode,
	blends,
	toString,
} from "./state/renderState";
export {
	bits,
	fromBits,
	stencilOps,
	stencilMasks,
	fromStencilWords,
} from "./state/keyBits";
