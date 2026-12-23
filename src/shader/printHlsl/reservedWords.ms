export function hlslKeywords(): string[] {
	return [
		"AppendStructuredBuffer", "asm", "asm_fragment", "BlendState", "bool", "break", "Buffer",
		"ByteAddressBuffer", "case", "cbuffer", "centroid", "class", "column_major", "compile",
		"compile_fragment", "CompileShader", "const", "continue", "ComputeShader",
		"ConsumeStructuredBuffer", "default", "DepthStencilState", "DepthStencilView", "discard",
		"do", "double", "DomainShader", "dword", "else", "export", "extern", "false", "float",
		"for", "fxgroup", "GeometryShader", "groupshared", "half", "Hullshader", "HullShader", "if",
		"in", "inline", "inout", "InputPatch", "int", "interface", "line", "lineadj", "linear",
		"LineStream", "matrix", "min16float", "min10float", "min16int", "min12int", "min16uint",
		"namespace", "nointerpolation", "noperspective", "NULL", "out", "OutputPatch", "packoffset",
		"pass", "pixelfragment", "PixelShader", "point", "PointStream", "precise",
		"RasterizerState", "RenderTargetView", "return", "register", "row_major", "RWBuffer",
		"RWByteAddressBuffer", "RWStructuredBuffer", "RWTexture1D", "RWTexture1DArray",
		"RWTexture2D", "RWTexture2DArray", "RWTexture3D", "sample", "sampler", "SamplerState",
		"SamplerComparisonState", "shared", "snorm", "stateblock", "stateblock_state", "static",
		"string", "struct", "switch", "StructuredBuffer", "tbuffer", "technique", "technique10",
		"technique11", "texture", "Texture1D", "Texture1DArray", "Texture2D", "Texture2DArray",
		"Texture2DMS", "Texture2DMSArray", "Texture3D", "TextureCube", "TextureCubeArray", "true",
		"typedef", "triangle", "triangleadj", "TriangleStream", "uint", "uniform", "unorm",
		"unsigned", "vector", "vertexfragment", "VertexShader", "void", "volatile", "while",
		"sampler1D", "sampler2D", "sampler3D", "samplerCUBE", "sampler_state", "auto", "catch",
		"char", "const_cast", "delete", "dynamic_cast", "enum", "explicit", "friend", "goto",
		"long", "mutable", "new", "operator", "private", "protected", "public", "reinterpret_cast",
		"short", "signed", "sizeof", "static_cast", "template", "this", "throw", "try", "typename",
		"union", "using", "virtual",
	];
}

export function hlslIntrinsics(): string[] {
	return [
		"abort", "abs", "acos", "all", "AllMemoryBarrier", "AllMemoryBarrierWithGroupSync", "any",
		"asdouble", "asfloat", "asin", "asint", "asuint", "atan", "atan2", "ceil",
		"CheckAccessFullyMapped", "clamp", "clip", "cos", "cosh", "countbits", "cross",
		"D3DCOLORtoUBYTE4", "ddx", "ddx_coarse", "ddx_fine", "ddy", "ddy_coarse", "ddy_fine",
		"degrees", "determinant", "DeviceMemoryBarrier", "DeviceMemoryBarrierWithGroupSync",
		"distance", "dot", "dst", "errorf", "EvaluateAttributeAtCentroid",
		"EvaluateAttributeAtSample", "EvaluateAttributeSnapped", "exp", "exp2", "f16tof32",
		"f32tof16", "faceforward", "firstbithigh", "firstbitlow", "floor", "fma", "fmod", "frac",
		"frexp", "fwidth", "GetRenderTargetSampleCount", "GetRenderTargetSamplePosition",
		"GroupMemoryBarrier", "GroupMemoryBarrierWithGroupSync", "InterlockedAdd", "InterlockedAnd",
		"InterlockedCompareExchange", "InterlockedCompareStore", "InterlockedExchange",
		"InterlockedMax", "InterlockedMin", "InterlockedOr", "InterlockedXor", "isfinite", "isinf",
		"isnan", "ldexp", "length", "lerp", "lit", "log", "log10", "log2", "mad", "max", "min",
		"modf", "msad4", "mul", "noise", "normalize", "pow", "printf",
		"Process2DQuadTessFactorsAvg", "Process2DQuadTessFactorsMax", "Process2DQuadTessFactorsMin",
		"ProcessIsolineTessFactors", "ProcessQuadTessFactorsAvg", "ProcessQuadTessFactorsMax",
		"ProcessQuadTessFactorsMin", "ProcessTriTessFactorsAvg", "ProcessTriTessFactorsMax",
		"ProcessTriTessFactorsMin", "radians", "rcp", "reflect", "refract", "reversebits", "round",
		"rsqrt", "saturate", "sign", "sin", "sincos", "smoothstep", "sqrt", "step", "tan", "tanh",
		"tex1D", "tex1Dbias", "tex1Dgrad", "tex1Dlod", "tex1Dproj", "tex2D", "tex2Dbias",
		"tex2Dgrad", "tex2Dlod", "tex2Dproj", "tex3D", "tex3Dbias", "tex3Dgrad", "tex3Dlod",
		"tex3Dproj", "texCUBE", "texCUBEbias", "texCUBEgrad", "texCUBElod", "texCUBEproj",
		"transpose", "trunc",
	];
}

export function isNumericTypeName(name: string): boolean {
	const bases = [
		"bool", "int", "uint", "dword", "half", "float", "double", "min16float", "min10float",
		"min16int", "min12int", "min16uint",
	];
	for (const base of bases) {
		if (!name.startsWith(base)) { continue; }
		const rest = name.substring(base.length);
		const digit = (at: int32) =>
			rest.length > at && "1234".includes(rest.substring(at, at + 1));
		if (rest.length == 1 && digit(0)) { return true; }
		if (rest.length == 3 && digit(0) && rest.substring(1, 2) == "x" && digit(2)) {
			return true;
		}
	}
	return false;
}
