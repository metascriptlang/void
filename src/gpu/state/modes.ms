// The fixed-function vocabulary of h3d.mat.Data, in its order.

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
