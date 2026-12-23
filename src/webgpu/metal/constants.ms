// Values of Metal's own enums; metal.m compares them with the SDK's (mtlConstantsDisagreement).
export enum MTLPixelFormat {
	Invalid = 0,
	R8Unorm = 10,
	R16Float = 25,
	RG8Unorm = 30,
	R32Uint = 53,
	R32Float = 55,
	RG16Float = 65,
	RGBA8Unorm = 70,
	RGBA8UnormSrgb = 71,
	RGBA8Uint = 73,
	RGBA8Sint = 74,
	BGRA8Unorm = 80,
	BGRA8UnormSrgb = 81,
	RGB10A2Unorm = 90,
	RG11B10Float = 92,
	RG32Float = 105,
	RGBA16Uint = 113,
	RGBA16Float = 115,
	RGBA32Uint = 123,
	RGBA32Float = 125,
	BC1RGBA = 130,
	BC3RGBA = 134,
	BC4RUnorm = 140,
	BC5RGUnorm = 142,
	BC7RGBAUnorm = 152,
	EACR11Unorm = 170,
	EACRG11Unorm = 174,
	EACRGBA8 = 178,
	ETC2RGB8 = 180,
	ASTC4x4LDR = 204,
	Depth16Unorm = 250,
	Depth32Float = 252,
	Depth32FloatStencil8 = 260,
}

export enum MTLVertexFormat {
	UChar2 = 1,
	UChar4 = 3,
	Char2 = 4,
	Char4 = 6,
	UChar2Normalized = 7,
	UChar4Normalized = 9,
	Char2Normalized = 10,
	Char4Normalized = 12,
	UShort2 = 13,
	UShort4 = 15,
	Short2 = 16,
	Short4 = 18,
	UShort2Normalized = 19,
	UShort4Normalized = 21,
	Short2Normalized = 22,
	Short4Normalized = 24,
	Half2 = 25,
	Half4 = 27,
	Float = 28,
	Float2 = 29,
	Float3 = 30,
	Float4 = 31,
	Int = 32,
	Int2 = 33,
	Int3 = 34,
	Int4 = 35,
	UInt = 36,
	UInt2 = 37,
	UInt3 = 38,
	UInt4 = 39,
}

export enum MTLBlendFactor {
	Zero,
	One,
	SourceColor,
	OneMinusSourceColor,
	SourceAlpha,
	OneMinusSourceAlpha,
	DestinationColor,
	OneMinusDestinationColor,
	DestinationAlpha,
	OneMinusDestinationAlpha,
	SourceAlphaSaturated,
	BlendColor,
	OneMinusBlendColor,
}

export enum MTLBlendOperation {
	Add,
	Subtract,
	ReverseSubtract,
	Min,
	Max,
}

export enum MTLColorWriteMask {
	Alpha = 0x1,
	Blue = 0x2,
	Green = 0x4,
	Red = 0x8,
}

export enum MTLStencilOperation {
	Keep,
	Zero,
	Replace,
	IncrementClamp,
	DecrementClamp,
	Invert,
	IncrementWrap,
	DecrementWrap,
}

export enum MTLCompareFunction {
	Never,
	Less,
	Equal,
	LessEqual,
	Greater,
	NotEqual,
	GreaterEqual,
	Always,
}

export enum MTLCullMode {
	None,
	Front,
	Back,
}

export enum MTLWinding {
	Clockwise,
	CounterClockwise,
}

export enum MTLSamplerMinMagFilter {
	Nearest,
	Linear,
}

export enum MTLSamplerMipFilter {
	NotMipmapped,
	Nearest,
	Linear,
}

export enum MTLSamplerAddressMode {
	ClampToEdge = 0,
	Repeat = 2,
	MirrorRepeat = 3,
}

export enum MTLPrimitiveType {
	Point,
	Line,
	LineStrip,
	Triangle,
	TriangleStrip,
}

export enum MTLIndexType {
	UInt16,
	UInt32,
}

export enum MTLTextureType {
	TwoD = 2,
	TwoDArray = 3,
	TwoDMultisample = 4,
	Cube = 5,
	CubeArray = 6,
	ThreeD = 7,
}

export enum MTLLoadAction {
	DontCare,
	Load,
	Clear,
}

export enum MTLStoreAction {
	DontCare,
	Store,
	MultisampleResolve,
	StoreAndMultisampleResolve,
}
