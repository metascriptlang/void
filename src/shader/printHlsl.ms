import {
	Access,
	AssignOp,
	BinaryOp,
	Builtin,
	ExprKind,
	Interpolation,
	Intrinsic,
	IoDirection,
	ResourceKind,
	SamplerType,
	Sampling,
	ScalarKind,
	ShaderExpr,
	ShaderFunction,
	ShaderIo,
	ShaderModule,
	ShaderStage,
	ShaderStmt,
	ShaderType,
	ShaderTypeKind,
	StmtKind,
	TexelFormat,
	TextureShape,
	isArrayTexture,
	isAtomic,
	isUniformLoad,
	sampleBase,
	texelScalar,
	zeroOf,
} from "./ir";
import { BindingSlot, storageElementLayout, uniformBlockLayout } from "./layout";
import { innermost, ioLocation, withoutSamplers } from "./irWalk";
import {
	binaryOperator,
	componentCompare,
	isComponentCompare,
	mathName,
	scalarName,
	splitHelperName,
	splitMember,
	splitStructName,
} from "./spelling";
import { demotedDiscards } from "./demote";
import { Reads, printableEntry } from "./specialize";
import { isSquareMatrix, lanes } from "./print/shaderPrinter";
import {
	AllmanPrinter,
	EntryParts,
	entryParts,
	exchangeRecord,
	recordText,
	repeated,
	scalarLiteral,
} from "./print/allmanPrinter";

function hlslKeywords(): string[] {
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

function hlslIntrinsics(): string[] {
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

function isNumericTypeName(name: string): boolean {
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

function arraySuffix(t: ShaderType): string {
	return t.kind == ShaderTypeKind.Array ?
		"[" + String(t.length) + "]" + arraySuffix(t.element[0]) : "";
}

function textureTypeName(t: ShaderType): string {
	const texel = scalarName(t.scalar) + "4";
	return match (t.shape) {
		TextureShape.D1 => "Texture1D<" + texel + ">",
		TextureShape.D2 => "Texture2D<" + texel + ">",
		TextureShape.D2Array => "Texture2DArray<" + texel + ">",
		TextureShape.D3 => "Texture3D<" + texel + ">",
		TextureShape.Cube => "TextureCube<" + texel + ">",
		TextureShape.CubeArray => "TextureCubeArray<" + texel + ">",
		TextureShape.Depth2d => "Texture2D<float>",
		TextureShape.Depth2dArray => "Texture2DArray<float>",
		TextureShape.DepthCube => "TextureCube<float>",
		TextureShape.Multisampled2d => "Texture2DMS<" + texel + ">",
	};
}

function texelOf(format: TexelFormat): string {
	return match (format) {
		TexelFormat.Rgba8unorm => "unorm float4",
		TexelFormat.Rgba8snorm => "snorm float4",
		TexelFormat.Bgra8unorm => "unorm float4",
		TexelFormat.Rgba8uint | TexelFormat.Rgba16uint | TexelFormat.Rgba32uint => "uint4",
		TexelFormat.Rgba8sint | TexelFormat.Rgba16sint | TexelFormat.Rgba32sint => "int4",
		TexelFormat.Rgba16float | TexelFormat.Rgba32float => "float4",
		TexelFormat.R32float => "float",
		TexelFormat.R32uint => "uint",
		TexelFormat.R32sint => "int",
		TexelFormat.Rg32float => "float2",
		TexelFormat.Rg32uint => "uint2",
		TexelFormat.Rg32sint => "int2",
	};
}

const GROUP_BARRIER = "GroupMemoryBarrierWithGroupSync()";

function isMatrix(t: ShaderType): boolean { return t.kind == ShaderTypeKind.Matrix; }

abstract class HlslPrinter extends AllmanPrinter {
	slots: BindingSlot[] = [];
	localsEver: string[] = [];
	memberNames: string[][] = [];
	memberColumns: string[][][] = [];
	helperKeys: string[] = [];
	helperBases: string[] = [];
	helperNames: string[] = [];
	helpers: string[] = [];

	printer(): string { return "printHlsl"; }

	language(): string { return "HLSL"; }

	over(m: ShaderModule, stage: ShaderStage): void {
		super.over(m, stage);
		this.reserved = hlslKeywords().concat(hlslIntrinsics());
		this.memberNames = m.resources.map((_r) => []);
		this.memberColumns = m.resources.map((_r) => []);
	}

	isReserved(name: string): boolean {
		return super.isReserved(name) || isNumericTypeName(name);
	}

	enter(f: ShaderFunction): void {
		super.enter(f);
		for (const n of this.params.concat(this.locals)) { this.localsEver.push(n); }
	}

	temporary(name: string): string {
		const named = this.claim(this.scope, name);
		this.localsEver.push(named);
		return named;
	}

	helper(key: string, name: string, write: (n: string) => string): string {
		const at = this.helperKeys.indexOf(key);
		if (at >= 0) { return this.helperNames[at]; }
		const base = this.helperBases.indexOf(name);
		const named = base >= 0 ? this.helperNames[base] : this.claimHelper(name);
		this.helperKeys.push(key);
		this.helperBases.push(name);
		this.helperNames.push(named);
		this.helpers.push(write(named));
		return named;
	}

	claimHelper(name: string): string {
		const named = this.claim(this.globals.concat(this.localsEver), name);
		this.globals.push(named);
		this.scope.push(named);
		return named;
	}

	exchangeResult(scalar: ScalarKind): string {
		const suffix = scalar == ScalarKind.I32 ? "I32" : "U32";
		return this.helper("exchange " + suffix, "AtomicExchange" + suffix, (n) =>
			exchangeRecord(n, scalar));
	}

	splitResult(t: ShaderType): string {
		const [first, second] = this.splitTypes(t);
		return this.helper("split " + splitStructName(t), splitStructName(t), (n) =>
			recordText(n, [first + " " + splitMember(t, 0), second + " " + splitMember(t, 1)]));
	}

	typeName(t: ShaderType): string {
		return match (t.kind) {
			ShaderTypeKind.Void => "void",
			ShaderTypeKind.Scalar => scalarName(t.scalar),
			ShaderTypeKind.Vector => scalarName(t.scalar) + String(t.rows),
			ShaderTypeKind.Matrix => "float" + String(t.columns) + "x" + String(t.rows),
			ShaderTypeKind.Array => this.typeName(innermost(t)),
			ShaderTypeKind.RuntimeArray => this.fail("a runtime array is only a storage buffer"),
			ShaderTypeKind.Struct => this.structNames[t.structIndex],
			ShaderTypeKind.Texture => textureTypeName(t),
			ShaderTypeKind.Sampler => "SamplerState",
			ShaderTypeKind.StorageTexture => match (t.shape) {
				TextureShape.D1 => "RWTexture1D<" + texelOf(t.format) + ">",
				TextureShape.D2 => "RWTexture2D<" + texelOf(t.format) + ">",
				TextureShape.D2Array => "RWTexture2DArray<" + texelOf(t.format) + ">",
				TextureShape.D3 => "RWTexture3D<" + texelOf(t.format) + ">",
				_ => this.fail("a storage texture of shape " + t.shape.toString()),
			},
			ShaderTypeKind.Atomic => scalarName(t.scalar),
			ShaderTypeKind.ExchangeResult => this.exchangeResult(t.scalar),
			ShaderTypeKind.ModfResult | ShaderTypeKind.FrexpResult => this.splitResult(t),
		};
	}

	bufferType(resource: int32): string {
		const r = this.module.resources[resource];
		return (r.access == Access.Read ? "StructuredBuffer<" : "RWStructuredBuffer<") +
			this.structNames[r.type.element[0].structIndex] + ">";
	}

	initializer(e: ShaderExpr): string {
		if (e.kind == ExprKind.Construct && e.type.kind == ShaderTypeKind.Array) {
			return "{ " + e.operands.map((o) => this.initializer(o)).join(", ") + " }";
		}
		return this.expr(e);
	}

	floatRemainder(a: ShaderExpr, b: ShaderExpr): string {
		return "fmod(" + this.expr(a) + ", " + this.expr(b) + ")";
	}

	declaration(t: ShaderType, name: string): string {
		const major = isMatrix(innermost(t)) ? "row_major " : "";
		return major + this.typeName(t) + " " + name + arraySuffix(t);
	}
}

function texelWidth(format: TexelFormat): int32 {
	return match (format) {
		TexelFormat.R32float | TexelFormat.R32uint | TexelFormat.R32sint => 1,
		TexelFormat.Rg32float | TexelFormat.Rg32uint | TexelFormat.Rg32sint => 2,
		TexelFormat.Rgba8unorm | TexelFormat.Rgba8snorm | TexelFormat.Rgba8uint |
			TexelFormat.Rgba8sint | TexelFormat.Rgba16uint | TexelFormat.Rgba16sint |
			TexelFormat.Rgba16float | TexelFormat.Rgba32uint | TexelFormat.Rgba32sint |
			TexelFormat.Rgba32float | TexelFormat.Bgra8unorm => 4,
	};
}

function storageSizeNames(this p: HlslPrinter, shape: TextureShape): string[] {
	return match (shape) {
		TextureShape.D1 => ["width"],
		TextureShape.D2 => ["width", "height"],
		TextureShape.D2Array => ["width", "height", "layers"],
		TextureShape.D3 => ["width", "height", "depth"],
		_ => {
			p.fail("a storage texture of shape " + shape.toString());
			return [];
		},
	};
}

function sizeRows(shape: TextureShape): int32 {
	return shape == TextureShape.D3 ? 3 : shape == TextureShape.D1 ? 1 : 2;
}

function sizeType(shape: TextureShape): string {
	return sizeRows(shape) == 1 ? "uint" : "uint" + String(sizeRows(shape));
}

function sizeResult(shape: TextureShape, sizes: string[]): string {
	const rows = sizeRows(shape);
	return rows == 1 ? sizes[0] :
		"uint" + String(rows) + "(" + sizes.slice(0, rows).join(", ") + ")";
}

function sampledSizeNames(shape: TextureShape): string[] {
	return match (shape) {
		TextureShape.D1 => ["width", "levels"],
		TextureShape.D3 => ["width", "height", "depth", "levels"],
		TextureShape.D2Array | TextureShape.Depth2dArray | TextureShape.CubeArray =>
			["width", "height", "layers", "levels"],
		TextureShape.D2 | TextureShape.Cube | TextureShape.Depth2d | TextureShape.DepthCube |
			TextureShape.Multisampled2d => ["width", "height", "levels"],
	};
}

struct SizeQuery {
	type: string;
	parameter: string;
	level: string;
	outs: string[];
	result: string;
	returned: string;
}

function sizeQuery(this p: HlslPrinter, name: string, q: SizeQuery): string {
	const parameters = q.type + " " + q.parameter + (q.level == "level" ? ", uint level" : "");
	const level = q.level == "" ? "" : q.level + ", ";
	return p.helper(name + " " + q.type, name, (n) =>
		q.result + " " + n + "(" + parameters + ")\n{\n" +
		q.outs.map((o) => "    uint " + o + ";\n").join("") +
		"    " + q.parameter + ".GetDimensions(" + level + q.outs.join(", ") + ");\n" +
		"    return " + q.returned + ";\n}\n");
}

function countOf(this p: HlslPrinter, e: ShaderExpr, wanted: string): string {
	const t = e.operands[0].type;
	const type = p.typeName(t);
	const storage = t.kind == ShaderTypeKind.StorageTexture;
	const outs = storage ? p.storageSizeNames(t.shape) : sampledSizeNames(t.shape);
	if (!outs.includes(wanted) || t.shape == TextureShape.Multisampled2d) {
		return p.fail("a count of " + wanted + " of a " + t.kind.toString() + " " +
			t.shape.toString());
	}
	const name = p.sizeQuery(wanted == "levels" ? "textureLevels" : "textureLayers", { type,
		parameter: "t", level: storage ? "" : "0u", outs, result: "uint", returned: wanted });
	return p.converted(name + "(" + p.expr(e.operands[0]) + ")", "uint", e.type);
}

function sizeOf(this p: HlslPrinter, e: ShaderExpr): string {
	const args = withoutSamplers(e.operands);
	const t = args[0].type;
	const texture = p.expr(args[0]);
	if (t.kind == ShaderTypeKind.StorageTexture) {
		const type = p.typeName(t);
		const outs = p.storageSizeNames(t.shape);
		const result = sizeType(t.shape);
		const name = p.sizeQuery("imageSize", { type, parameter: "image", level: "", outs, result,
			returned: sizeResult(t.shape, outs) });
		return p.converted(name + "(" + texture + ")", result, e.type);
	}
	if (t.kind != ShaderTypeKind.Texture) {
		return p.fail("TextureDimensions of a " + t.kind.toString());
	}
	const level = args.length > 1 ? "uint(" + p.expr(args[1]) + ")" : "0u";
	const type = p.typeName(t);
	if (t.shape == TextureShape.Multisampled2d) {
		const name = p.sizeQuery("textureSize", { type, parameter: "t", level: "",
			outs: ["width", "height", "samples"], result: "uint2",
			returned: "uint2(width, height)" });
		return p.converted(name + "(" + texture + ")", "uint2", e.type);
	}
	const outs = sampledSizeNames(t.shape);
	const result = sizeType(t.shape);
	const name = p.sizeQuery("textureSize", { type, parameter: "t", level: "level", outs, result,
		returned: sizeResult(t.shape, outs) });
	return p.converted(name + "(" + texture + ", " + level + ")", result, e.type);
}

function samplesOf(this p: HlslPrinter, e: ShaderExpr): string {
	const name = p.sizeQuery("textureSamples", { type: p.typeName(e.operands[0].type),
		parameter: "t", level: "", outs: ["width", "height", "samples"], result: "uint",
		returned: "samples" });
	return p.converted(name + "(" + p.expr(e.operands[0]) + ")", "uint", e.type);
}

function lengthOf(this p: HlslPrinter, e: ShaderExpr): string {
	const name = p.sizeQuery("arrayLength", { type: p.bufferType(e.operands[0].index),
		parameter: "b", level: "", outs: ["count", "stride"], result: "uint", returned: "count" });
	return p.converted(name + "(" + p.expr(e.operands[0]) + ")", "uint", e.type);
}

function loadOf(this p: HlslPrinter, e: ShaderExpr): string {
	const args = withoutSamplers(e.operands);
	const t = args[0].type;
	const texture = p.operand(args[0]);
	if (args.length < 2) { return p.fail("TextureLoad without coordinates"); }
	const at = p.expr(args[1]);
	const layered = t.shape == TextureShape.D2Array || t.shape == TextureShape.Depth2dArray;
	const levelAt = layered ? 3 : 2;
	const level = args.length > levelAt ? p.expr(args[levelAt]) : "0";
	if (t.kind == ShaderTypeKind.StorageTexture) {
		if (texelWidth(t.format) != 1) {
			return p.fail("TextureLoad of a " + t.format.toString() + " storage texture: SM5 " +
				"loads typed UAVs of one 32-bit channel only");
		}
		const texel = texture + "[" + p.storageAt(args) + "]";
		if (e.type.kind != ShaderTypeKind.Vector) { return texel; }
		const channel = texelScalar(t.format);
		return scalarName(channel) + "4(" + texel + (channel == ScalarKind.U32 ? ", 0u, 0u, 1u)" :
			channel == ScalarKind.I32 ? ", 0, 0, 1)" : ", 0.0, 0.0, 1.0)");
	}
	if (t.kind != ShaderTypeKind.Texture) {
		return p.fail("TextureLoad of a " + t.kind.toString());
	}
	return match (t.shape) {
		TextureShape.D1 => texture + ".Load(int2(" + at + ", " + level + "))",
		TextureShape.D2 | TextureShape.Depth2d =>
			texture + ".Load(int3(" + at + ", " + level + "))",
		TextureShape.D3 => texture + ".Load(int4(" + at + ", " + level + "))",
		TextureShape.D2Array | TextureShape.Depth2dArray =>
			texture + ".Load(int4(" + at + ", " + p.expr(args[2]) + ", " + level + "))",
		TextureShape.Multisampled2d => texture + ".Load(int2(" + at + "), " + level + ")",
		_ => p.fail("TextureLoad of a " + t.shape.toString() + " texture"),
	};
}

function sampled(this p: HlslPrinter, e: ShaderExpr, method: string, tail: string): string {
	const [texture, sampler] = [e.operands[0], e.operands[1]];
	return p.operand(texture) + "." + method + "(" + p.expr(sampler) + ", " + tail + ")";
}

function sampleOf(this p: HlslPrinter, e: ShaderExpr): string {
	const at = p.sampleCoordinates(e);
	const offset = p.offsetTail(e);
	return p.stage == ShaderStage.Fragment ? p.sampled(e, "Sample", at + offset) :
		p.sampled(e, "SampleLevel", at + ", 0.0" + offset);
}

function explicitSampleOf(this p: HlslPrinter, e: ShaderExpr): string {
	const method = match (e.intrinsic) {
		Intrinsic.TextureSampleLevel => "SampleLevel",
		Intrinsic.TextureSampleBias => "SampleBias",
		Intrinsic.TextureSampleGrad => "SampleGrad",
		_ => p.fail(e.intrinsic.toString() + " is no explicit sample"),
	};
	const at = p.sampleCoordinates(e);
	const layer = isArrayTexture(e.operands[0].type) ? 1 : 0;
	return p.sampled(e, method, at + ", " + p.args(e.operands.slice(3 + layer)));
}

function compareOf(this p: HlslPrinter, e: ShaderExpr, method: string): string {
	const at = p.sampleCoordinates(e);
	const reference = p.expr(e.operands[sampleBase(e) - 1]);
	return p.sampled(e, method, at + ", " + reference + p.offsetTail(e));
}

function storageAt(this p: HlslPrinter, args: ShaderExpr[]): string {
	return match (args[0].type.shape) {
		TextureShape.D1 => "uint(" + p.expr(args[1]) + ")",
		TextureShape.D2 => "uint2(" + p.expr(args[1]) + ")",
		TextureShape.D2Array => "uint3(" + p.expr(args[1]) + ", " + p.expr(args[2]) + ")",
		TextureShape.D3 => "uint3(" + p.expr(args[1]) + ")",
		_ => p.fail("a storage texture of shape " + args[0].type.shape.toString()),
	};
}

function storeOf(this p: HlslPrinter, e: ShaderExpr): string {
	const value = p.storedValue(e);
	if (value === null) { return ""; }
	const o = e.operands;
	const width = texelWidth(o[0].type.format);
	const rows = value.type.kind == ShaderTypeKind.Vector ? value.type.rows : 1;
	const written = width < rows ? p.operand(value) + "." + lanes(0, width) : p.expr(value);
	return p.operand(o[0]) + "[" + p.storageAt(o) + "] = " + written;
}

function inverseOf(this p: HlslPrinter, e: ShaderExpr): string {
	const t = e.operands[0].type;
	if (!isSquareMatrix(t)) {
		return p.fail("Inverse of a " + t.kind.toString() + " that is no square matrix");
	}
	const typeText = p.typeName(t);
	const body = match (t.rows) {
		2 => "    return float2x2(m[1][1], -m[0][1], -m[1][0], m[0][0]) / determinant(m);\n",
		3 => "    float3 a = m[0];\n    float3 b = m[1];\n    float3 c = m[2];\n" +
			"    return transpose(float3x3(cross(b, c), cross(c, a), cross(a, b))) / " +
			"dot(a, cross(b, c));\n",
		_ => "    float3 a = m[0].xyz;\n    float3 b = m[1].xyz;\n    float3 c = m[2].xyz;\n" +
			"    float3 d = m[3].xyz;\n" +
			"    float x = m[0].w;\n    float y = m[1].w;\n    float z = m[2].w;\n" +
			"    float w = m[3].w;\n" +
			"    float3 s = cross(a, b);\n    float3 t = cross(c, d);\n" +
			"    float3 u = a * y - b * x;\n    float3 v = c * w - d * z;\n" +
			"    float k = 1.0 / (dot(s, v) + dot(t, u));\n" +
			"    s *= k;\n    t *= k;\n    u *= k;\n    v *= k;\n" +
			"    return transpose(float4x4(float4(cross(b, v) + t * y, -dot(b, t)), " +
			"float4(cross(v, a) - t * x, dot(a, t)), float4(cross(d, u) + s * w, -dot(d, s)), " +
			"float4(cross(u, c) - s * z, dot(c, s))));\n",
	};
	const name = p.helper("inverse " + typeText, "inverse",
		(n) => typeText + " " + n + "(" + typeText + " m)\n{\n" + body + "}\n");
	return name + "(" + p.expr(e.operands[0]) + ")";
}

// frexp and modf hand back one half through an
// out parameter, and frexp's mantissa is signed by hand because HLSL's carries no sign.
function splitCall(this p: HlslPrinter, e: ShaderExpr): string {
	const t = e.type;
	const result = p.splitResult(t);
	const [half, other] = p.splitTypes(t);
	const modf = t.kind == ShaderTypeKind.ModfResult;
	const name = p.helper("splitCall " + splitStructName(t), splitHelperName(t), (n) =>
		result + " " + n + "(" + half + " arg)\n{\n    " + half + " other;\n    " + result +
		" result;\n    result." + splitMember(t, 0) + " = " +
		(modf ? "modf" : "sign(arg) * frexp") + "(arg, other);\n    result." +
		splitMember(t, 1) + " = " + (modf ? "other" : other + "(other)") +
		";\n    return result;\n}\n");
	return name + "(" + p.expr(e.operands[0]) + ")";
}

// HLSL has no intrinsic for these: each is a helper function, so an operand
// is evaluated once. FXC has no int overload of countbits, reversebits, firstbithigh and
// firstbitlow.
function bitsOf(this p: HlslPrinter, e: ShaderExpr): string {
	const isSigned = e.type.scalar == ScalarKind.I32;
	const x = p.expr(e.operands[0]);
	const word = isSigned ? "asuint(" + x + ")" : x;
	const typed = (call: string) => isSigned ? "asint(" + call + ")" : call;
	return match (e.intrinsic) {
		Intrinsic.CountOneBits => typed("countbits(" + word + ")"),
		Intrinsic.ReverseBits => typed("reversebits(" + word + ")"),
		Intrinsic.FirstLeadingBit => typed("firstbithigh(" + x + ")"),
		Intrinsic.FirstTrailingBit => typed("firstbitlow(" + x + ")"),
		Intrinsic.CountLeadingZeros =>
			(isSigned ? "asint" : "") + "(31u - firstbithigh(" + word + "))",
		Intrinsic.CountTrailingZeros => typed("min(32u, firstbitlow(" + word + "))"),
		_ => p.fail(e.intrinsic.toString() + " counts no bits"),
	};
}

function extractBitsOf(this p: HlslPrinter, e: ShaderExpr): string {
	const t = p.typeName(e.type);
	const name = p.helper("extractBits " + t, "extractBits", (n) =>
		t + " " + n + "(" + t + " e, uint offset, uint count)\n{\n" +
		"    uint w = 32u;\n    uint o = min(offset, w);\n    uint c = min(count, w - o);\n" +
		"    if (c == 0u) { return (" + t + ")0; }\n" +
		"    return (e << (w - c - o)) >> (w - c);\n}\n");
	return name + "(" + p.args(e.operands) + ")";
}

function insertBitsOf(this p: HlslPrinter, e: ShaderExpr): string {
	const t = p.typeName(e.type);
	const name = p.helper("insertBits " + t, "insertBits", (n) =>
		t + " " + n + "(" + t + " e, " + t + " newBits, uint offset, uint count)\n{\n" +
		"    uint w = 32u;\n    uint o = min(offset, w);\n    uint c = min(count, w - o);\n" +
		"    if (c == 0u) { return e; }\n" +
		"    uint mask = (0xFFFFFFFFu >> (32u - c)) << o;\n" +
		"    return (e & ~mask) | ((newBits << o) & mask);\n}\n");
	return name + "(" + p.args(e.operands) + ")";
}

function packLanes(count: int32, width: int32, scale: string, signed: boolean): string {
	let parts: string[] = [];
	for (let i = 0; i < count; i++) {
		const component = "e." + lanes(i as int32, 1);
		const lane = signed ? "(int(round(clamp(" + component + ", -1.0, 1.0) * " + scale +
			")) & " + (width == 8 ? "0xFF" : "0xFFFF") + ")" :
			"uint(round(clamp(" + component + ", 0.0, 1.0) * " + scale + "))";
		parts.push(i == 0 ? lane : "(" + lane + " << " + String(i * width) + ")");
	}
	return signed ? "uint(" + parts.join(" | ") + ")" : parts.join(" | ");
}

function unpackLanes(width: int32, scale: string, signed: boolean): string {
	if (signed) {
		const shifts = width == 8 ? ["e << 24", "e << 16", "e << 8", "e"] : ["e << 16", "e"];
		const rows = String(shifts.length);
		return "max(float" + rows + "(int" + rows + "(" + shifts.join(", ") + ") >> " +
			String(32 - width) + ") / " + scale + ", -1.0)";
	}
	const fields = width == 8 ? ["e & 0xFF", "(e >> 8) & 0xFF", "(e >> 16) & 0xFF", "e >> 24"] :
		["e & 0xFFFF", "e >> 16"];
	return "float" + String(fields.length) + "(" + fields.join(", ") + ") / " + scale;
}

function packText(op: Intrinsic): string {
	return match (op) {
		Intrinsic.Pack4x8Unorm => packLanes(4, 8, "255.0", false),
		Intrinsic.Pack4x8Snorm => packLanes(4, 8, "127.0", true),
		Intrinsic.Pack2x16Unorm => packLanes(2, 16, "65535.0", false),
		Intrinsic.Pack2x16Snorm => packLanes(2, 16, "32767.0", true),
		Intrinsic.Pack2x16Float => "f32tof16(e.x) | (f32tof16(e.y) << 16)",
		Intrinsic.Unpack4x8Unorm => unpackLanes(8, "255.0", false),
		Intrinsic.Unpack4x8Snorm => unpackLanes(8, "127.0", true),
		Intrinsic.Unpack2x16Unorm => unpackLanes(16, "65535.0", false),
		Intrinsic.Unpack2x16Snorm => unpackLanes(16, "32767.0", true),
		_ => "float2(f16tof32(e), f16tof32(e >> 16))",
	};
}

function packOf(this p: HlslPrinter, e: ShaderExpr): string {
	const op = e.intrinsic;
	const to = p.typeName(e.type);
	const from = p.typeName(e.operands[0].type);
	const name = p.helper(op.toString(), mathName(op), (n) =>
		to + " " + n + "(" + from + " e)\n{\n    return " + packText(op) + ";\n}\n");
	return name + "(" + p.expr(e.operands[0]) + ")";
}

// HLSL has no asinh, acosh, atanh or coarse and fine fwidth: each is a helper, so an operand
// is evaluated once. asinh is odd by construction, where the plain form loses
// every digit of a large negative operand to the cancellation in e + sqrt(e * e + 1).
function polyfillOf(this p: HlslPrinter, e: ShaderExpr): string {
	const op = e.intrinsic;
	const t = p.typeName(e.type);
	const body = match (op) {
		Intrinsic.Asinh => "sign(e) * log(abs(e) + sqrt(e * e + 1.0))",
		Intrinsic.Acosh => "log(e + sqrt(e * e - 1.0))",
		Intrinsic.Atanh => "0.5 * log((1.0 + e) / (1.0 - e))",
		Intrinsic.FwidthCoarse => "abs(ddx_coarse(e)) + abs(ddy_coarse(e))",
		Intrinsic.FwidthFine => "abs(ddx_fine(e)) + abs(ddy_fine(e))",
		_ => p.fail(op.toString() + " has no HLSL helper"),
	};
	const name = p.helper(op.toString() + " " + t, mathName(op), (n) =>
		t + " " + n + "(" + t + " e)\n{\n    return " + body + ";\n}\n");
	return name + "(" + p.expr(e.operands[0]) + ")";
}

function bitcastOf(this p: HlslPrinter, e: ShaderExpr): string {
	const to = e.type.scalar;
	const name = to == ScalarKind.F32 ? "asfloat" : to == ScalarKind.I32 ? "asint" : "asuint";
	return name + "(" + p.expr(e.operands[0]) + ")";
}

function interlockedName(this p: HlslPrinter, op: Intrinsic): string {
	return match (op) {
		Intrinsic.AtomicLoad | Intrinsic.AtomicAdd | Intrinsic.AtomicSub => "InterlockedAdd",
		Intrinsic.AtomicMax => "InterlockedMax",
		Intrinsic.AtomicMin => "InterlockedMin",
		Intrinsic.AtomicAnd => "InterlockedAnd",
		Intrinsic.AtomicOr => "InterlockedOr",
		Intrinsic.AtomicXor => "InterlockedXor",
		Intrinsic.AtomicStore | Intrinsic.AtomicExchange => "InterlockedExchange",
		_ => p.fail(op.toString() + " has no Interlocked spelling"),
	};
}

function compareExchange(this p: HlslPrinter, e: ShaderExpr, result: string): void {
	const o = e.operands;
	const place = p.expr(o[0]);
	if (result == "") {
		p.emit("InterlockedCompareStore(" + place + ", " + p.expr(o[1]) + ", " + p.expr(o[2]) +
			");");
		return;
	}
	const compare = p.temporary("compare");
	p.emit(scalarName(o[0].type.scalar) + " " + compare + " = " + p.expr(o[1]) + ";");
	p.emit(p.typeName(e.type) + " " + result + ";");
	p.emit("InterlockedCompareExchange(" + place + ", " + compare + ", " + p.expr(o[2]) + ", " +
		result + ".old_value);");
	p.emit(result + ".exchanged = " + result + ".old_value == " + compare + ";");
}

// Interlocked* hands the old value back through an out parameter,
// so an atomic is a statement of its own, a load is an add of 0 and a store an exchange.
function atomicStatement(this p: HlslPrinter, e: ShaderExpr, result: string): void {
	const op = e.intrinsic;
	if (op == Intrinsic.AtomicCompareExchangeWeak) {
		p.compareExchange(e, result);
		return;
	}
	const o = e.operands;
	const place = p.expr(o[0]);
	const value = match (op) {
		Intrinsic.AtomicLoad => "0",
		Intrinsic.AtomicSub => "-" + p.operand(o[1]),
		_ => p.expr(o[1]),
	};
	let old = result;
	if (old == "" && (op == Intrinsic.AtomicStore || op == Intrinsic.AtomicExchange)) {
		old = p.temporary("exchanged");
		p.emit(scalarName(o[0].type.scalar) + " " + old + ";");
	}
	p.emit(p.interlockedName(op) + "(" + place + ", " + value + (old == "" ? "" : ", " + old) +
		");");
}

function literalText(this p: HlslPrinter, e: ShaderExpr): string {
	const t = e.type;
	const one = scalarLiteral(t.scalar, e.value);
	return match (t.kind) {
		ShaderTypeKind.Scalar => one,
		ShaderTypeKind.Vector => p.typeName(t) + "(" + repeated(one, t.rows) + ")",
		ShaderTypeKind.Matrix => "((" + p.typeName(t) + ")" + one + ")",
		_ => p.fail("a literal of " + t.kind.toString()),
	};
}

function bothSides(this p: HlslPrinter, what: string, sides: ShaderExpr[]): void {
	if (p.anyEffect(sides)) {
		p.fail("'" + what + "' evaluates every operand in HLSL, and one of them has an effect");
	}
}

function blockMemberText(this p: HlslPrinter, e: ShaderExpr): string {
	const columns = p.memberColumns[e.index][e.member];
	return columns.length == 0 ? p.memberNames[e.index][e.member] :
		p.typeName(e.type) + "(" + columns.join(", ") + ")";
}

function product(this p: HlslPrinter, a: ShaderExpr, b: ShaderExpr): string {
	const scalar = a.type.kind == ShaderTypeKind.Scalar || b.type.kind == ShaderTypeKind.Scalar;
	if ((isMatrix(a.type) || isMatrix(b.type)) && !scalar) {
		return "mul(" + p.expr(b) + ", " + p.expr(a) + ")";
	}
	return p.operand(a) + " * " + p.operand(b);
}

function binaryText(this p: HlslPrinter, e: ShaderExpr): string {
	const a = e.operands[0];
	const b = e.operands[1];
	const op = binaryOperator(e.binary);
	if (e.binary == BinaryOp.Mul) { return p.product(a, b); }
	if (e.binary == BinaryOp.Mod) { return p.remainder(a, b); }
	if (e.binary == BinaryOp.LogicalAnd || e.binary == BinaryOp.LogicalOr) {
		p.bothSides(op, [b]);
	}
	const plain = p.operand(a) + " " + op + " " + p.operand(b);
	const folds = e.type.kind == ShaderTypeKind.Scalar && a.type.kind == ShaderTypeKind.Vector;
	if (!folds) { return plain; }
	return match (e.binary) {
		BinaryOp.Equal => "all(" + plain + ")",
		BinaryOp.NotEqual => "any(" + plain + ")",
		_ => p.fail("'" + op + "' of two vectors into one bool"),
	};
}

function intrinsicName(op: Intrinsic): string {
	return match (op) {
		Intrinsic.Fract => "frac",
		Intrinsic.InverseSqrt => "rsqrt",
		Intrinsic.Mix => "lerp",
		Intrinsic.Fma => "mad",
		Intrinsic.Dpdx => "ddx",
		Intrinsic.Dpdy => "ddy",
		Intrinsic.DpdxCoarse => "ddx_coarse",
		Intrinsic.DpdxFine => "ddx_fine",
		Intrinsic.DpdyCoarse => "ddy_coarse",
		Intrinsic.DpdyFine => "ddy_fine",
		_ => mathName(op),
	};
}

function intrinsicText(this p: HlslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	if (isComponentCompare(e.intrinsic)) {
		return "(" + p.operand(o[0]) + " " + binaryOperator(componentCompare(e.intrinsic)) + " " +
			p.operand(o[1]) + ")";
	}
	return match (e.intrinsic) {
		Intrinsic.CountOneBits | Intrinsic.ReverseBits | Intrinsic.FirstLeadingBit |
			Intrinsic.FirstTrailingBit | Intrinsic.CountLeadingZeros |
			Intrinsic.CountTrailingZeros => p.bitsOf(e),
		Intrinsic.ExtractBits => p.extractBitsOf(e),
		Intrinsic.InsertBits => p.insertBitsOf(e),
		Intrinsic.Pack4x8Unorm | Intrinsic.Pack4x8Snorm | Intrinsic.Pack2x16Unorm |
			Intrinsic.Pack2x16Snorm | Intrinsic.Pack2x16Float | Intrinsic.Unpack4x8Unorm |
			Intrinsic.Unpack4x8Snorm | Intrinsic.Unpack2x16Unorm | Intrinsic.Unpack2x16Snorm |
			Intrinsic.Unpack2x16Float => p.packOf(e),
		Intrinsic.Asinh | Intrinsic.Acosh | Intrinsic.Atanh | Intrinsic.FwidthCoarse |
			Intrinsic.FwidthFine => p.polyfillOf(e),
		Intrinsic.Bitcast => p.bitcastOf(e),
		Intrinsic.Modf | Intrinsic.Frexp => p.splitCall(e),
		Intrinsic.Sign => p.converted("sign(" + p.args(o) + ")", "int", e.type),
		Intrinsic.Inverse => p.inverseOf(e),
		Intrinsic.UpperLeft3x3 => "((float3x3)" + p.operand(o[0]) + ")",
		Intrinsic.Select => {
			p.bothSides("select", [o[0], o[1]]);
			return "(" + p.ternary(o[2], o[1], o[0]) + ")";
		},
		Intrinsic.TextureSample => p.sampleOf(e),
		Intrinsic.TextureLoad => p.loadOf(e),
		Intrinsic.TextureStore => p.storeOf(e),
		Intrinsic.TextureDimensions => p.sizeOf(e),
		Intrinsic.TextureNumSamples => p.samplesOf(e),
		Intrinsic.TextureNumLevels => p.countOf(e, "levels"),
		Intrinsic.TextureNumLayers => p.countOf(e, "layers"),
		Intrinsic.TextureSampleCompare => p.compareOf(e, "SampleCmp"),
		Intrinsic.TextureSampleCompareLevel => p.compareOf(e, "SampleCmpLevelZero"),
		Intrinsic.TextureSampleLevel | Intrinsic.TextureSampleBias | Intrinsic.TextureSampleGrad =>
			p.explicitSampleOf(e),
		Intrinsic.WorkgroupBarrier => GROUP_BARRIER,
		Intrinsic.StorageBarrier | Intrinsic.TextureBarrier => "DeviceMemoryBarrierWithGroupSync()",
		Intrinsic.WorkgroupUniformLoad => p.expr(o[0]),
		Intrinsic.ArrayLength => p.lengthOf(e),
		_ => isAtomic(e.intrinsic) ? p.fail(e.intrinsic.toString() + " inside an expression or " +
			"a for header: Interlocked* hands its result back through an out parameter, so an " +
			"atomic is a statement or a local's initializer") :
			intrinsicName(e.intrinsic) + "(" + p.args(o) + ")",
	};
}

function structMaker(this p: HlslPrinter, structIndex: int32): string {
	const s = p.module.structs[structIndex];
	const typeText = p.structNames[structIndex];
	return p.helper("make " + typeText, "make" + typeText, (n) => {
		const params = s.members.map((f, i) => p.declaration(f.type, "v" + String(i)));
		const sets = s.members.map((f, i) => "    r." + p.fieldNames[structIndex][i] + " = v" +
			String(i) + ";\n");
		return typeText + " " + n + "(" + params.join(", ") + ")\n{\n    " + typeText +
			" r = (" + typeText + ")0;\n" + sets.join("") + "    return r;\n}\n";
	});
}

function constructText(this p: HlslPrinter, e: ShaderExpr): string {
	const t = e.type;
	const args = p.args(e.operands);
	return match (t.kind) {
		ShaderTypeKind.Struct => p.structMaker(t.structIndex) + "(" + args + ")",
		ShaderTypeKind.Array =>
			p.fail("an array value outside a local's or constant's initializer"),
		ShaderTypeKind.Vector | ShaderTypeKind.Matrix => {
			const from = e.operands[0].type;
			const splat = e.operands.length == 1 && from.kind == ShaderTypeKind.Scalar;
			if (splat && isMatrix(t)) { return p.fail("a matrix built from one scalar"); }
			return splat || e.operands.length == 1 && isMatrix(from) ?
				"((" + p.typeName(t) + ")" + p.operand(e.operands[0]) + ")" :
				p.typeName(t) + "(" + args + ")";
		},
		_ => p.fail("Construct of a " + t.kind.toString()),
	};
}

function conditionalText(this p: HlslPrinter, e: ShaderExpr): string {
	const [condition, yes, no] = [e.operands[0], e.operands[1], e.operands[2]];
	p.bothSides("?:", [yes, no]);
	if (e.type.kind == ShaderTypeKind.Struct || e.type.kind == ShaderTypeKind.Array) {
		return p.fail("a conditional of a " + e.type.kind.toString());
	}
	return p.ternary(condition, yes, no);
}

function ioText(this p: HlslPrinter, index: int32): string {
	const io = p.module.ios[index];
	return p.ioNames[index] != "" ? p.ioNames[index] :
		p.fail("io '" + io.name + "' belongs to the " + io.stage.toString() + " stage");
}

function resourceName(this p: HlslPrinter, index: int32): string {
	const r = p.module.resources[index];
	return r.kind == ResourceKind.UniformBlock ?
		p.fail("uniform block '" + r.name + "' read whole") : p.resourceNames[index];
}

function expressionText(this p: HlslPrinter, e: ShaderExpr): string {
	return match (e.kind) {
		ExprKind.Literal => p.literalText(e),
		ExprKind.Local | ExprKind.Param | ExprKind.Constant | ExprKind.Workgroup |
			ExprKind.Private => p.declaredName(e),
		ExprKind.Io => p.ioText(e.index),
		ExprKind.Resource => p.resourceName(e.index),
		ExprKind.BlockMember => p.blockMemberText(e),
		ExprKind.Unary => p.unaryText(e),
		ExprKind.Binary => p.binaryText(e),
		ExprKind.Conditional => p.conditionalText(e),
		ExprKind.Call => p.functionNames[e.index] + "(" + p.args(e.operands) + ")",
		ExprKind.Intrinsic => p.intrinsicText(e),
		ExprKind.Construct => p.constructText(e),
		ExprKind.Convert => p.conversion(e),
		ExprKind.Field => p.fieldText(e),
		ExprKind.Swizzle => p.swizzled(e),
		ExprKind.Index => p.postfixBase(e.operands[0]) + "[" + p.expr(e.operands[1]) + "]",
	};
}

function assignmentText(this p: HlslPrinter, s: ShaderStmt): string {
	const target = p.expr(s.target);
	const scales = s.assign == AssignOp.Mul && (isMatrix(s.target.type) || isMatrix(s.expr.type));
	if (scales) { return target + " = " + p.product(s.target, s.expr); }
	if (s.assign == AssignOp.Mod) { return target + " = " + p.remainder(s.target, s.expr); }
	return p.compound(target, s);
}

function packedSize(t: ShaderType): int32 {
	return match (t.kind) {
		ShaderTypeKind.Scalar | ShaderTypeKind.Atomic => 4,
		ShaderTypeKind.Vector => 4 * t.rows,
		ShaderTypeKind.Matrix => 4 * t.rows * t.columns,
		ShaderTypeKind.Array => t.length * packedSize(t.element[0]),
		ShaderTypeKind.Void | ShaderTypeKind.RuntimeArray | ShaderTypeKind.Struct |
			ShaderTypeKind.Texture | ShaderTypeKind.Sampler | ShaderTypeKind.StorageTexture |
			ShaderTypeKind.ExchangeResult | ShaderTypeKind.ModfResult |
			ShaderTypeKind.FrexpResult => -1,
	};
}

function std430Stride(t: ShaderType): int32 {
	const rows = t.kind == ShaderTypeKind.Matrix || t.kind == ShaderTypeKind.Vector ? t.rows : 1;
	const columns = t.kind == ShaderTypeKind.Matrix ? t.columns : 1;
	const column = rows == 3 ? 16 : 4 * rows;
	return t.kind == ShaderTypeKind.Matrix ? column * columns : column;
}

function storageStructText(this p: HlslPrinter, structIndex: int32, resource: int32): string {
	const s = p.module.structs[structIndex];
	const layout = storageElementLayout(p.module, resource);
	if (!layout.ok) { return p.fail(layout.error); }
	let names = p.fieldNames[structIndex].map((n) => n);
	let members: string[] = [];
	let end = 0;
	const pad = (to: int32) => {
		while (end < to) {
			members.push("uint " + p.claim(names, "_pad"));
			end += 4;
		}
	};
	for (let i = 0; i < s.members.length; i++) {
		const t = s.members[i].type;
		const own = innermost(t);
		const owner = "storage element '" + s.name + "' member '" + s.members[i].name + "'";
		if (own.kind == ShaderTypeKind.Struct) { return p.fail(owner + " nests a struct"); }
		const loose = own.kind == ShaderTypeKind.Matrix && own.rows == 3 ||
			t.kind == ShaderTypeKind.Array && std430Stride(own) != packedSize(own);
		if (loose) {
			return p.fail(owner + " has a std430 stride a structured buffer does not pack");
		}
		const size = packedSize(t);
		if (size < 0) { return p.fail(owner + " is a " + own.kind.toString() + " with no size"); }
		pad(layout.value.offsets[i]);
		members.push(p.declaration(t, p.fieldNames[structIndex][i]));
		end += size;
	}
	pad(layout.value.size);
	return recordText(p.structNames[structIndex], members) + "\n";
}

function structDeclaration(this p: HlslPrinter, structIndex: int32): string {
	const resources = p.module.resources;
	for (let i = 0; i < resources.length; i++) {
		if (resources[i].kind == ResourceKind.StorageBuffer && p.resourceNames[i] != "" &&
			resources[i].type.element[0].structIndex == structIndex) {
			return p.storageStructText(structIndex, i as int32);
		}
	}
	return p.structText(structIndex);
}

function registerOf(this p: HlslPrinter, index: int32): string {
	const r = p.module.resources[index];
	const found = p.slots.filter((s) => s.resource == index && s.texture < 0);
	if (found.length == 0 || found[0].nativeSlot < 0) {
		return p.fail("resource '" + r.name + "' has no HLSL slot");
	}
	const space = match (r.kind) {
		ResourceKind.UniformBlock => "b",
		ResourceKind.Sampler => "s",
		ResourceKind.Texture => "t",
		ResourceKind.StorageBuffer => r.access == Access.Read ? "t" : "u",
		ResourceKind.StorageTexture => "u",
	};
	return "register(" + space + String(found[0].nativeSlot) + ")";
}

function packOffset(offset: int32): string {
	const lane = (offset % 16) / 4;
	return " : packoffset(c" + String(offset / 16) + (lane == 0 ? "" : "." + lanes(lane, 1)) + ")";
}

function blockText(this p: HlslPrinter, index: int32, at: string): string {
	const layout = uniformBlockLayout(p.module, index);
	if (!layout.ok) { return p.fail(layout.error); }
	const members = p.module.structs[p.module.resources[index].type.structIndex].members;
	let text = "cbuffer " + p.resourceNames[index] + " : " + at + "\n{\n";
	for (let i = 0; i < members.length; i++) {
		const offset = layout.value.offsets[i];
		const columns = p.memberColumns[index][i];
		for (let c = 0; c < columns.length; c++) {
			text += "    float2 " + columns[c] + packOffset(offset + 8 * c) + ";\n";
		}
		if (columns.length == 0) {
			text += "    " + p.declaration(members[i].type, p.memberNames[index][i]) +
				packOffset(offset) + ";\n";
		}
	}
	return text + "};\n\n";
}

function resourceDeclaration(this p: HlslPrinter, index: int32): string {
	const r = p.module.resources[index];
	const at = p.registerOf(index);
	if (r.kind == ResourceKind.UniformBlock) { return p.blockText(index, at); }
	const type = match (r.kind) {
		ResourceKind.Texture | ResourceKind.StorageTexture => p.typeName(r.type),
		ResourceKind.Sampler => r.samplerType == SamplerType.Comparison ?
			"SamplerComparisonState" : "SamplerState",
		ResourceKind.StorageBuffer => p.bufferType(index),
		_ => p.fail("internal: a " + r.kind.toString() + " declared as one name"),
	};
	return type + " " + p.resourceNames[index] + " : " + at + ";\n";
}

struct Port {
	io: int32;
	type: string;
	semantic: string;
	order: int32;
}

function semanticOf(this p: HlslPrinter, io: ShaderIo): [string, string] {
	const wrong = (what: string): [string, string] =>
		[p.fail(io.builtin.toString() + " " + what), ""];
	return match (io.builtin) {
		Builtin.VertexIndex => ["uint", "SV_VertexID"],
		Builtin.InstanceIndex => ["uint", "SV_InstanceID"],
		Builtin.Position => ["float4", "SV_Position"],
		Builtin.FrontFacing => ["bool", "SV_IsFrontFace"],
		Builtin.FragDepth => ["float", "SV_Depth"],
		Builtin.LocalInvocationId => ["uint3", "SV_GroupThreadID"],
		Builtin.LocalInvocationIndex => ["uint", "SV_GroupIndex"],
		Builtin.GlobalInvocationId => ["uint3", "SV_DispatchThreadID"],
		Builtin.WorkgroupId => ["uint3", "SV_GroupID"],
		Builtin.NumWorkgroups => wrong("has no HLSL system value"),
		Builtin.SampleIndex => ["uint", "SV_SampleIndex"],
		Builtin.SampleMask => ["uint", "SV_Coverage"],
		Builtin.PrimitiveIndex => ["uint", "SV_PrimitiveID"],
		Builtin.None => wrong("is no builtin"),
	};
}

function builtinRank(builtin: Builtin): int32 {
	return match (builtin) {
		Builtin.PrimitiveIndex => 0,
		Builtin.Position => 1,
		Builtin.InstanceIndex => 2,
		Builtin.VertexIndex => 3,
		Builtin.FragDepth => 4,
		Builtin.FrontFacing => 5,
		Builtin.SampleIndex => 6,
		Builtin.SampleMask => 7,
		Builtin.GlobalInvocationId => 8,
		Builtin.LocalInvocationId => 9,
		Builtin.LocalInvocationIndex => 10,
		Builtin.WorkgroupId => 11,
		Builtin.NumWorkgroups => 12,
		Builtin.None => 13,
	};
}

function qualifiers(io: ShaderIo): string {
	const interpolation = match (io.interpolation) {
		Interpolation.Perspective => "",
		Interpolation.Linear => "noperspective ",
		Interpolation.Flat => "nointerpolation ",
	};
	const sampling = match (io.sampling) {
		Sampling.Center => "",
		Sampling.Centroid => "centroid ",
		Sampling.Sample => "sample ",
	};
	return interpolation + sampling;
}

function ports(this p: HlslPrinter, direction: IoDirection): Port[] {
	const m = p.module;
	let out: Port[] = [];
	let ordinal = 0;
	for (let i = 0; i < m.ios.length; i++) {
		const io = m.ios[i];
		if (io.stage != p.stage || io.direction != direction) { continue; }
		let port: Port = { io: i as int32, type: "", semantic: "", order: 0 };
		if (io.builtin == Builtin.None) {
			const location = ioLocation(io, ordinal);
			ordinal++;
			if (p.stage == ShaderStage.Compute) {
				p.fail("compute io '" + io.name + "' is no builtin");
			}
			const target = p.stage == ShaderStage.Fragment && direction == IoDirection.Out;
			port.semantic = (target ? "SV_Target" : "TEXCOORD") + String(location);
			port.order = location;
			const varying = !target && !(p.stage == ShaderStage.Vertex &&
				direction == IoDirection.In);
			port.type = (varying ? qualifiers(io) : "") + p.typeName(io.type);
		} else {
			const [type, semantic] = p.semanticOf(io);
			port.type = type;
			port.semantic = semantic;
			port.order = 1000 + builtinRank(io.builtin);
		}
		out.push(port);
	}
	out.sort((a, b) => a.order - b.order);
	return out;
}

function portStruct(this p: HlslPrinter, name: string, list: Port[]): string {
	return recordText(name, list.map((port) => port.type + " " + p.ioNames[port.io] +
		arraySuffix(p.module.ios[port.io].type) + " : " + port.semantic)) + "\n";
}

function inputReads(this p: HlslPrinter, inputs: Port[]): string {
	let text = "";
	for (const port of inputs) {
		const io = p.module.ios[port.io];
		const name = p.ioNames[port.io];
		const declared = p.typeName(io.type);
		const read = port.type.endsWith(declared) ? "stage_input." + name :
			declared + "(stage_input." + name + ")";
		text += "    " + name + " = " + read + ";\n";
		if (io.builtin == Builtin.Position) {
			text += "    " + name + ".w = 1.0 / " + name + ".w;\n";
		}
	}
	return text;
}

function outputWrites(this p: HlslPrinter, outputs: Port[]): string {
	if (outputs.length == 0) { return ""; }
	let text = "    StageOutput stage_output;\n";
	for (const port of outputs) {
		const name = p.ioNames[port.io];
		const declared = p.typeName(p.module.ios[port.io].type);
		const value = port.type.endsWith(declared) ? name : port.type + "(" + name + ")";
		text += "    stage_output." + name + " = " + value + ";\n";
	}
	return text + "    return stage_output;\n";
}

function mainText(this p: HlslPrinter, entryIndex: int32): string {
	const entry = p.module.entries[entryIndex];
	const inputs = p.ports(IoDirection.In);
	const outputs = p.ports(IoDirection.Out);
	const [reads, writes] = [inputs.length > 0, outputs.length > 0];
	return (reads ? p.portStruct("StageInput", inputs) : "") +
		(writes ? p.portStruct("StageOutput", outputs) : "") +
		(entry.stage == ShaderStage.Compute ? "[numthreads(" +
			entry.workgroupSize.map((n) => String(n)).join(", ") + ")]\n" : "") +
		(writes ? "StageOutput" : "void") + " main(" + (reads ? "StageInput stage_input" : "") +
		")\n{\n" + p.inputReads(inputs) + "    " + p.functionNames[entry.functionIndex] +
		"();\n" + p.outputWrites(outputs) + "}\n";
}

class EntryPrinter extends HlslPrinter {
	expr(e: ShaderExpr): string { return this.expressionText(e); }

	assignment(s: ShaderStmt): string { return this.assignmentText(s); }

	statement(s: ShaderStmt): void {
		const atomic = s.expr.kind == ExprKind.Intrinsic && isAtomic(s.expr.intrinsic);
		if (s.kind == StmtKind.Call && atomic) {
			this.atomicStatement(s.expr, "");
			return;
		}
		if (s.kind == StmtKind.Let && atomic) {
			const name = this.locals[s.local];
			if (s.expr.intrinsic != Intrinsic.AtomicCompareExchangeWeak) {
				this.emit(this.declaration(this.fn.locals[s.local].type, name) + ";");
			}
			this.atomicStatement(s.expr, name);
			return;
		}
		if (s.kind == StmtKind.Let && isUniformLoad(s.expr)) {
			this.fencedLoad(s, GROUP_BARRIER);
			return;
		}
		super.statement(s);
	}
}

function claimBlockMembers(this p: EntryPrinter, resource: int32): void {
	const members = p.module.structs[p.module.resources[resource].type.structIndex].members;
	p.memberNames[resource] = members.map((f) =>
		p.claim(p.globals, "_" + String(resource) + "_" + f.name));
	p.memberColumns[resource] = members.map((f, i) => {
		let columns: string[] = [];
		const split = isMatrix(f.type) && f.type.rows == 2;
		for (let c = 0; split && c < f.type.columns; c++) {
			columns.push(p.claim(p.globals, p.memberNames[resource][i] + "_" + String(c)));
		}
		return columns;
	});
}

function claimNames(this p: EntryPrinter, parts: EntryParts, reads: Reads): void {
	const m = p.module;
	for (const fixed of ["main", "stage_input", "stage_output", "StageInput", "StageOutput"]) {
		p.claim(p.globals, fixed);
	}
	for (const r of parts.resources) {
		if (m.resources[r].kind == ResourceKind.UniformBlock) { p.claimBlockMembers(r); }
	}
	for (const s of parts.structs) { p.claimStruct(s); }
	for (const r of parts.resources) {
		p.resourceNames[r] = p.claim(p.globals, m.resources[r].name);
	}
	for (const c of parts.constants) {
		p.constantNames[c] = p.claim(p.globals, m.constants[c].name);
	}
	for (let i = 0; i < m.ios.length; i++) {
		if (m.ios[i].stage == p.stage) { p.ioNames[i] = p.claim(p.globals, m.ios[i].name); }
	}
	for (const f of parts.functions) {
		p.functionNames[f] = p.claim(p.globals, m.functions[f].name);
	}
	for (const w of reads.workgroups) {
		p.workgroupNames[w] = p.claim(p.globals, m.workgroups[w].name);
	}
	for (const v of reads.privates) {
		p.privateNames[v] = p.claim(p.globals, m.privates[v].name);
	}
}

function declarationsText(this p: EntryPrinter, parts: EntryParts, reads: Reads): string {
	const m = p.module;
	let text = parts.structs.map((s) => p.structDeclaration(s)).join("");
	for (const c of parts.constants) {
		const constant = m.constants[c];
		text += "static const " + p.declaration(constant.type, p.constantNames[c]) + " = " +
			p.initializer(constant.value) + ";\n";
	}
	if (parts.constants.length > 0) { text += "\n"; }
	const resources = parts.resources.map((r) => p.resourceDeclaration(r)).join("");
	text += resources + (resources == "" || resources.endsWith("\n\n") ? "" : "\n");
	for (let i = 0; i < m.ios.length; i++) {
		if (p.ioNames[i] != "") {
			text += "static " + p.declaration(m.ios[i].type, p.ioNames[i]) + ";\n";
		}
	}
	for (const w of reads.workgroups) {
		text += "groupshared " + p.declaration(m.workgroups[w].type, p.workgroupNames[w]) + ";\n";
	}
	for (const v of reads.privates) {
		const t = m.privates[v].type;
		text += "static " + p.declaration(t, p.privateNames[v]) + " = " + p.expr(zeroOf(t)) + ";\n";
	}
	return text + "\n";
}

// Matrices print transposed: an HLSL row holds an IR column, so `row_major` storage reads the
// host's column-major data and M * v is mul(v, M).
export function printHlsl(
	source: ShaderModule,
	entryIndex: int32,
	slots: BindingSlot[],
): Result<string, string> {
	const demoted = demotedDiscards(source, entryIndex);
	if (!demoted.ok) { return Result.err("printHlsl: " + demoted.error); }
	const m = demoted.value;
	const printable = printableEntry(m, entryIndex);
	if (!printable.ok) { return Result.err("printHlsl: " + printable.error); }
	const reads = printable.value;
	const parts = entryParts(m, entryIndex, reads, [ResourceKind.UniformBlock,
		ResourceKind.Texture, ResourceKind.Sampler, ResourceKind.StorageBuffer,
		ResourceKind.StorageTexture], false);

	let p = new EntryPrinter();
	p.over(m, m.entries[entryIndex].stage);
	p.slots = slots;
	p.claimNames(parts, reads);
	const head = p.declarationsText(parts, reads);
	const bodies = parts.functions.map((f) => p.functionText(f)).join("\n");
	const tail = p.mainText(entryIndex);
	if (p.error != "") { return Result.err(p.error); }
	const helpers = p.helpers.length > 0 ? p.helpers.join("\n") + "\n" : "";
	return Result.ok(head + helpers + bodies + "\n" + tail);
}
