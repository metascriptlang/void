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
	Sampling,
	ScalarKind,
	ShaderEntry,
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
	UnaryOp,
	hasOffset,
	isArrayTexture,
	isAtomic,
	isDepthShape,
	isUniformLoad,
	offsetOf,
	predeclaredMemberType,
	rootOf,
	sameShaderType,
	scalarType,
	texelScalar,
	vectorType,
} from "./ir";
import { BindingSlot, StructLayout, storageElementLayout, uniformBlockLayout } from "./layout";
import { builtinType, hasCallOrEffect, ioLocation, withoutSamplers } from "./irWalk";
import { componentCompare, isComponentCompare, isMath } from "./spelling";
import { demotedDiscards } from "./demote";
import { Reads, printableEntry } from "./specialize";
import { isNone, isSquareMatrix } from "./print/shaderPrinter";

enum Op {
	Name = 5,
	MemberName = 6,
	ExtInstImport = 11,
	ExtInst = 12,
	MemoryModel = 14,
	EntryPoint = 15,
	ExecutionMode = 16,
	Capability = 17,
	TypeVoid = 19,
	TypeBool = 20,
	TypeInt = 21,
	TypeFloat = 22,
	TypeVector = 23,
	TypeMatrix = 24,
	TypeImage = 25,
	TypeSampler = 26,
	TypeSampledImage = 27,
	TypeArray = 28,
	TypeRuntimeArray = 29,
	TypeStruct = 30,
	TypePointer = 32,
	TypeFunction = 33,
	ConstantTrue = 41,
	ConstantFalse = 42,
	Constant = 43,
	ConstantComposite = 44,
	ConstantNull = 46,
	Function = 54,
	FunctionParameter = 55,
	FunctionEnd = 56,
	FunctionCall = 57,
	Variable = 59,
	Load = 61,
	Store = 62,
	AccessChain = 65,
	ArrayLength = 68,
	Decorate = 71,
	MemberDecorate = 72,
	VectorExtractDynamic = 77,
	VectorShuffle = 79,
	CompositeConstruct = 80,
	CompositeExtract = 81,
	CopyObject = 83,
	Transpose = 84,
	SampledImage = 86,
	ImageSampleImplicitLod = 87,
	ImageSampleExplicitLod = 88,
	ImageSampleDrefImplicitLod = 89,
	ImageSampleDrefExplicitLod = 90,
	ImageFetch = 95,
	ImageRead = 98,
	ImageWrite = 99,
	ImageQuerySizeLod = 103,
	ImageQuerySize = 104,
	ImageQueryLevels = 106,
	ImageQuerySamples = 107,
	ConvertFToU = 109,
	ConvertFToS = 110,
	ConvertSToF = 111,
	ConvertUToF = 112,
	Bitcast = 124,
	SNegate = 126,
	FNegate = 127,
	IAdd = 128,
	FAdd = 129,
	ISub = 130,
	FSub = 131,
	IMul = 132,
	FMul = 133,
	UDiv = 134,
	SDiv = 135,
	FDiv = 136,
	UMod = 137,
	FRem = 140,
	VectorTimesScalar = 142,
	MatrixTimesScalar = 143,
	VectorTimesMatrix = 144,
	MatrixTimesVector = 145,
	MatrixTimesMatrix = 146,
	Dot = 148,
	Any = 154,
	All = 155,
	LogicalEqual = 164,
	LogicalNotEqual = 165,
	LogicalOr = 166,
	LogicalAnd = 167,
	LogicalNot = 168,
	Select = 169,
	IEqual = 170,
	INotEqual = 171,
	UGreaterThan = 172,
	SGreaterThan = 173,
	UGreaterThanEqual = 174,
	SGreaterThanEqual = 175,
	ULessThan = 176,
	SLessThan = 177,
	ULessThanEqual = 178,
	SLessThanEqual = 179,
	FOrdEqual = 180,
	FOrdNotEqual = 182,
	FUnordNotEqual = 183,
	FOrdLessThan = 184,
	FOrdGreaterThan = 186,
	FOrdLessThanEqual = 188,
	FOrdGreaterThanEqual = 190,
	ShiftRightLogical = 194,
	ShiftRightArithmetic = 195,
	ShiftLeftLogical = 196,
	BitwiseOr = 197,
	BitwiseXor = 198,
	BitwiseAnd = 199,
	Not = 200,
	BitFieldInsert = 201,
	BitFieldSExtract = 202,
	BitFieldUExtract = 203,
	BitReverse = 204,
	BitCount = 205,
	DPdx = 207,
	DPdy = 208,
	Fwidth = 209,
	DPdxFine = 210,
	DPdyFine = 211,
	FwidthFine = 212,
	DPdxCoarse = 213,
	DPdyCoarse = 214,
	FwidthCoarse = 215,
	ControlBarrier = 224,
	AtomicLoad = 227,
	AtomicStore = 228,
	AtomicExchange = 229,
	AtomicCompareExchange = 230,
	AtomicIAdd = 234,
	AtomicISub = 235,
	AtomicSMin = 236,
	AtomicUMin = 237,
	AtomicSMax = 238,
	AtomicUMax = 239,
	AtomicAnd = 240,
	AtomicOr = 241,
	AtomicXor = 242,
	Phi = 245,
	LoopMerge = 246,
	SelectionMerge = 247,
	Label = 248,
	Branch = 249,
	BranchConditional = 250,
	Switch = 251,
	Kill = 252,
	Return = 253,
	ReturnValue = 254,
}

enum Capability {
	Shader = 1,
	Geometry = 2,
	SampleRateShading = 35,
	Sampled1D = 43,
	Image1D = 44,
	SampledCubeArray = 45,
	StorageImageExtendedFormats = 49,
	ImageQuery = 50,
	DerivativeControl = 51,
	StorageImageReadWithoutFormat = 55,
	StorageImageWriteWithoutFormat = 56,
}

enum Decoration {
	Block = 2,
	ColMajor = 5,
	ArrayStride = 6,
	MatrixStride = 7,
	BuiltIn = 11,
	NoPerspective = 13,
	Flat = 14,
	Centroid = 16,
	Sample = 17,
	NonWritable = 24,
	NonReadable = 25,
	Location = 30,
	Binding = 33,
	DescriptorSet = 34,
	Offset = 35,
}

enum StorageClass {
	UniformConstant = 0,
	Input = 1,
	Uniform = 2,
	Output = 3,
	Workgroup = 4,
	Private = 6,
	Function = 7,
	PushConstant = 9,
	StorageBuffer = 12,
}

enum GlslStd {
	RoundEven = 2,
	Trunc = 3,
	FAbs = 4,
	SAbs = 5,
	FSign = 6,
	SSign = 7,
	Floor = 8,
	Ceil = 9,
	Fract = 10,
	Radians = 11,
	Degrees = 12,
	Sin = 13,
	Cos = 14,
	Tan = 15,
	Asin = 16,
	Acos = 17,
	Atan = 18,
	Sinh = 19,
	Cosh = 20,
	Tanh = 21,
	Asinh = 22,
	Acosh = 23,
	Atanh = 24,
	Atan2 = 25,
	Pow = 26,
	Exp = 27,
	Log = 28,
	Exp2 = 29,
	Log2 = 30,
	Sqrt = 31,
	InverseSqrt = 32,
	Determinant = 33,
	MatrixInverse = 34,
	ModfStruct = 36,
	FMin = 37,
	UMin = 38,
	SMin = 39,
	FMax = 40,
	UMax = 41,
	SMax = 42,
	FClamp = 43,
	FMix = 46,
	Step = 48,
	SmoothStep = 49,
	Fma = 50,
	FrexpStruct = 52,
	Ldexp = 53,
	PackSnorm4x8 = 54,
	PackUnorm4x8 = 55,
	PackSnorm2x16 = 56,
	PackUnorm2x16 = 57,
	PackHalf2x16 = 58,
	UnpackSnorm2x16 = 60,
	UnpackUnorm2x16 = 61,
	UnpackHalf2x16 = 62,
	UnpackSnorm4x8 = 63,
	UnpackUnorm4x8 = 64,
	Length = 66,
	Distance = 67,
	Cross = 68,
	Normalize = 69,
	FaceForward = 70,
	Reflect = 71,
	Refract = 72,
	FindILsb = 73,
	FindSMsb = 74,
	FindUMsb = 75,
}

function inst(out: int32[], op: Op, operands: int32[]): void {
	out.push((operands.length as int32 + 1) * 65536 + (op as int32));
	for (const o of operands) { out.push(o); }
}

function stringWords(text: string): int32[] {
	let out: int32[] = [];
	let word: int32 = 0;
	let shift: int32 = 1;
	for (let i = 0; i < text.length; i++) {
		let c = text.charCodeAt(i);
		if (c > 127) { c = 95; }
		word += c * shift;
		if (shift == 16777216) {
			out.push(word);
			word = 0;
			shift = 1;
		} else {
			shift *= 256;
		}
	}
	out.push(word);
	return out;
}

function wordOf(bits: float64): int32 {
	return (bits >= 2147483648.0 ? bits - 4294967296.0 : bits) as int32;
}

function uint32Bits(w: int32): uint32 {
	const wide = w as int64;
	return (wide < (0 as int64) ? wide + (0x100000000 as int64) : wide) as uint32;
}

function powerOfTwo(n: int32): float64 {
	let x = 1.0;
	for (let i: int32 = 0; i < n; i++) { x = x * 2.0; }
	for (let i: int32 = 0; i > n; i--) { x = x / 2.0; }
	return x;
}

function roundEven(x: float64): float64 {
	const below = Math.floor(x);
	const rest = x - below;
	if (rest != 0.5) { return rest < 0.5 ? below : below + 1.0; }
	return Math.floor(below / 2.0) * 2.0 == below ? below : below + 1.0;
}

function f32Bits(v: float64): float64 {
	if (v == 0.0) { return 0.0; }
	const sign = v < 0.0 ? 2147483648.0 : 0.0;
	let a = v < 0.0 ? -v : v;
	let e: int32 = 0;
	while (a >= 2.0) {
		a = a / 2.0;
		e++;
	}
	while (a < 1.0) {
		a = a * 2.0;
		e--;
	}
	const field = e >= -126 ?
		((e + 127) as float64) * 8388608.0 + roundEven((a - 1.0) * 8388608.0) :
		roundEven(a * powerOfTwo(e + 149));
	return field >= 2139095040.0 ? -1.0 : sign + field;
}

abstract class Spirv {
	module: ShaderModule = new ShaderModule();
	stage: ShaderStage = ShaderStage.Vertex;
	error: string = "";
	bound: int32 = 1;
	glsl: int32 = 0;
	capabilities: Capability[] = [];
	depthReplacing: boolean = false;
	turnVar: int32 = 0;
	rawPosition: int32 = 0;
	main: int32 = 0;
	names: int32[] = [];
	annotations: int32[] = [];
	globals: int32[] = [];
	functionWords: int32[] = [];
	keyNames: string[] = [];
	keyIds: int32[] = [];
	constantIds: int32[] = [];
	compositeIds: int32[] = [];
	compositeParts: int32[][] = [];
	structRules: int32[] = [];
	structOffsets: int32[][] = [];
	structSizes: int32[] = [];
	structSlots: int32[][] = [];
	resourceVars: int32[] = [];
	ioVars: int32[] = [];
	workgroupVars: int32[] = [];
	privateVars: int32[] = [];
	functionIds: int32[] = [];
	constantValues: int32[] = [];
	constantOwner: string = "";
	fn: ShaderFunction = new ShaderFunction();
	localVars: int32[] = [];
	paramVars: int32[] = [];
	vars: int32[] = [];
	body: int32[] = [];
	block: int32 = 0;
	terminated: boolean = false;
	breaks: int32[] = [];
	continues: int32[] = [];

	abstract value(e: ShaderExpr): int32;
}

function fail(this p: Spirv, what: string): int32 {
	if (p.error == "") { p.error = "printSpirv: " + what; }
	return 0;
}

function fresh(this p: Spirv): int32 {
	const id = p.bound;
	p.bound++;
	return id;
}

function need(this p: Spirv, capability: Capability): void {
	if (!p.capabilities.includes(capability)) { p.capabilities.push(capability); }
}

function cached(this p: Spirv, key: string): int32 {
	const at = p.keyNames.indexOf(key);
	return at < 0 ? 0 : p.keyIds[at];
}

function remember(this p: Spirv, key: string, id: int32): void {
	p.keyNames.push(key);
	p.keyIds.push(id);
}

function declared(this p: Spirv, key: string, opcode: Op, operands: int32[]): int32 {
	const held = p.cached(key);
	if (held != 0) { return held; }
	const id = p.fresh();
	inst(p.globals, opcode, [id].concat(operands));
	p.remember(key, id);
	return id;
}

function name(this p: Spirv, id: int32, text: string): void {
	inst(p.names, Op.Name, [id].concat(stringWords(text)));
}

function decorate(
	this p: Spirv,
	id: int32,
	decoration: Decoration,
	operands: int32[],
): void {
	inst(p.annotations, Op.Decorate, [id, decoration as int32].concat(operands));
}

function memberDecorate(
	this p: Spirv,
	id: int32,
	member: int32,
	decoration: Decoration,
	operands: int32[],
): void {
	inst(p.annotations, Op.MemberDecorate, [id, member, decoration as int32].concat(operands));
}

function scalarTypeId(this p: Spirv, s: ScalarKind): int32 {
	return match (s) {
		ScalarKind.F32 => p.declared("f32", Op.TypeFloat, [32]),
		ScalarKind.I32 => p.declared("i32", Op.TypeInt, [32, 1]),
		ScalarKind.U32 => p.declared("u32", Op.TypeInt, [32, 0]),
		ScalarKind.Bool => p.declared("bool", Op.TypeBool, []),
	};
}

function vectorTypeId(this p: Spirv, s: ScalarKind, rows: int32): int32 {
	const component = p.scalarTypeId(s);
	return p.declared("v" + String(component) + "x" + String(rows), Op.TypeVector,
		[component, rows]);
}

function matrixTypeId(this p: Spirv, columns: int32, rows: int32): int32 {
	const column = p.vectorTypeId(ScalarKind.F32, rows);
	return p.declared("m" + String(column) + "x" + String(columns), Op.TypeMatrix,
		[column, columns]);
}

function pointerTypeId(this p: Spirv, storage: StorageClass, type: int32): int32 {
	return p.declared("p" + String(storage as int32) + ":" + String(type), Op.TypePointer,
		[storage as int32, type]);
}

function constant(
	this p: Spirv,
	key: string,
	opcode: Op,
	type: int32,
	operands: int32[],
): int32 {
	const held = p.cached(key);
	if (held != 0) { return held; }
	const id = p.fresh();
	inst(p.globals, opcode, [type, id].concat(operands));
	p.remember(key, id);
	p.constantIds.push(id);
	return id;
}

function wordConstant(this p: Spirv, type: int32, word: int32): int32 {
	return p.constant("c" + String(type) + ":" + String(word), Op.Constant, type, [word]);
}

function nullConstant(this p: Spirv, type: int32): int32 {
	return p.constant("n" + String(type), Op.ConstantNull, type, []);
}

function intConstant(this p: Spirv, s: ScalarKind, n: int32): int32 {
	return p.wordConstant(p.scalarTypeId(s), n);
}

function variable(
	this p: Spirv,
	out: int32[],
	id: int32,
	storage: StorageClass,
	type: int32,
	zeroed: boolean,
): void {
	const pointer = p.pointerTypeId(storage, type);
	const held = storage as int32;
	inst(out, Op.Variable, zeroed ? [pointer, id, held, p.nullConstant(type)] :
		[pointer, id, held]);
}

function over(this p: Spirv, m: ShaderModule, stage: ShaderStage): void {
	p.module = m;
	p.stage = stage;
	p.glsl = p.fresh();
	p.structRules = m.structs.map((): int32 => 0);
	p.structOffsets = m.structs.map((): int32[] => []);
	p.structSizes = m.structs.map((): int32 => 0);
	p.structSlots = m.structs.map((): int32[] => []);
	p.resourceVars = m.resources.map((): int32 => 0);
	p.ioVars = m.ios.map((): int32 => 0);
	p.workgroupVars = m.workgroups.map((): int32 => 0);
	p.privateVars = m.privates.map((): int32 => 0);
	p.functionIds = m.functions.map((): int32 => 0);
	p.constantValues = m.constants.map((): int32 => 0);
}

const STD140 = 1;
const STD430 = 2;

function strideOf(this p: Spirv, t: ShaderType): int32 {
	return match (t.kind) {
		ShaderTypeKind.Scalar => t.scalar == ScalarKind.Bool ? 0 : 4,
		ShaderTypeKind.Atomic => 4,
		ShaderTypeKind.Vector => t.scalar == ScalarKind.Bool ? 0 : t.rows == 2 ? 8 : 16,
		ShaderTypeKind.Matrix => t.columns * (t.rows == 2 ? 8 : 16),
		ShaderTypeKind.Struct => p.structSizes[t.structIndex],
		ShaderTypeKind.Void | ShaderTypeKind.Array | ShaderTypeKind.RuntimeArray |
			ShaderTypeKind.Texture | ShaderTypeKind.Sampler | ShaderTypeKind.StorageTexture |
			ShaderTypeKind.ExchangeResult | ShaderTypeKind.ModfResult |
			ShaderTypeKind.FrexpResult => 0,
	};
}

function arrayTypeId(this p: Spirv, element: int32, length: int32, stride: int32): int32 {
	const count = p.intConstant(ScalarKind.U32, length);
	const key = "a" + String(element) + ":" + String(count) + ":" + String(stride);
	const held = p.cached(key);
	if (held != 0) { return held; }
	const id = p.declared(key, Op.TypeArray, [element, count]);
	if (stride > 0) { p.decorate(id, Decoration.ArrayStride, [stride]); }
	return id;
}

function runtimeArrayTypeId(this p: Spirv, element: ShaderType): int32 {
	const inner = p.typeId(element);
	const stride = p.strideOf(element);
	const key = "r" + String(inner) + ":" + String(stride);
	const held = p.cached(key);
	if (held != 0) { return held; }
	const id = p.declared(key, Op.TypeRuntimeArray, [inner]);
	if (stride > 0) { p.decorate(id, Decoration.ArrayStride, [stride]); }
	return id;
}

function isHoisted(this p: Spirv, structIndex: int32, t: ShaderType): boolean {
	return p.structRules[structIndex] == STD140 && t.kind == ShaderTypeKind.Matrix && t.rows == 2;
}

function structTypeId(this p: Spirv, index: int32): int32 {
	const key = "s" + String(index);
	const held = p.cached(key);
	if (held != 0) { return held; }
	const s = p.module.structs[index];
	const rule = p.structRules[index];
	let members: int32[] = [];
	let slots: int32[] = [];
	for (const f of s.members) {
		slots.push(members.length as int32);
		if (p.isHoisted(index, f.type)) {
			const column = p.typeId(vectorType(ScalarKind.F32, 2));
			for (let c: int32 = 0; c < f.type.columns; c++) { members.push(column); }
		} else {
			members.push(p.typeId(f.type));
		}
	}
	p.structSlots[index] = slots;
	const id = p.declared(key, Op.TypeStruct, members);
	p.name(id, s.name);
	for (let k: int32 = 0; k < s.members.length; k++) {
		const t = s.members[k].type;
		const at = slots[k];
		if (p.isHoisted(index, t)) {
			for (let c: int32 = 0; c < t.columns; c++) {
				const columnName = s.members[k].name + "_col" + String(c);
				inst(p.names, Op.MemberName, [id, at + c].concat(stringWords(columnName)));
				p.memberDecorate(id, at + c, Decoration.Offset,
					[p.structOffsets[index][k] + 8 * c]);
			}
			continue;
		}
		inst(p.names, Op.MemberName, [id, at].concat(stringWords(s.members[k].name)));
		if (rule == 0) { continue; }
		p.memberDecorate(id, at, Decoration.Offset, [p.structOffsets[index][k]]);
		const own = t.kind == ShaderTypeKind.Array ? t.element[0] : t;
		if (own.kind == ShaderTypeKind.Matrix) {
			p.memberDecorate(id, at, Decoration.ColMajor, []);
			p.memberDecorate(id, at, Decoration.MatrixStride, [own.rows == 2 ? 8 : 16]);
		}
	}
	return id;
}

function imageTypeId(this p: Spirv, operands: int32[]): int32 {
	return p.declared("i" + operands.map((n) => String(n)).join(","), Op.TypeImage, operands);
}

function textureTypeId(this p: Spirv, t: ShaderType): int32 {
	if (t.scalar == ScalarKind.Bool) { return p.fail("a texture of bool texels"); }
	const dim = match (t.shape) {
		TextureShape.D1 => 0,
		TextureShape.D2 | TextureShape.D2Array | TextureShape.Depth2d | TextureShape.Depth2dArray |
			TextureShape.Multisampled2d => 1,
		TextureShape.D3 => 2,
		TextureShape.Cube | TextureShape.CubeArray | TextureShape.DepthCube => 3,
	};
	if (t.shape == TextureShape.CubeArray) { p.need(Capability.SampledCubeArray); }
	if (t.shape == TextureShape.D1) { p.need(Capability.Sampled1D); }
	return p.imageTypeId([
		p.scalarTypeId(t.scalar),
		dim,
		isDepthShape(t.shape) ? 1 : 0,
		isArrayTexture(t) ? 1 : 0,
		t.shape == TextureShape.Multisampled2d ? 1 : 0,
		1,
		0,
	]);
}

function imageFormat(f: TexelFormat): int32 {
	return match (f) {
		TexelFormat.Rgba8unorm => 4,
		TexelFormat.Rgba8snorm => 5,
		TexelFormat.Rgba8uint => 32,
		TexelFormat.Rgba8sint => 23,
		TexelFormat.Rgba16uint => 31,
		TexelFormat.Rgba16sint => 22,
		TexelFormat.Rgba16float => 2,
		TexelFormat.Rgba32uint => 30,
		TexelFormat.Rgba32sint => 21,
		TexelFormat.Rgba32float => 1,
		TexelFormat.R32float => 3,
		TexelFormat.R32uint => 33,
		TexelFormat.R32sint => 24,
		TexelFormat.Rg32float => 6,
		TexelFormat.Rg32uint => 35,
		TexelFormat.Rg32sint => 25,
		TexelFormat.Bgra8unorm => 0,
	};
}

function storageTextureTypeId(this p: Spirv, t: ShaderType): int32 {
	const format = imageFormat(t.format);
	if (t.format == TexelFormat.Rg32float || t.format == TexelFormat.Rg32uint ||
		t.format == TexelFormat.Rg32sint) {
		p.need(Capability.StorageImageExtendedFormats);
	}
	const dim = match (t.shape) {
		TextureShape.D1 => 0,
		TextureShape.D2 | TextureShape.D2Array => 1,
		TextureShape.D3 => 2,
		TextureShape.Cube | TextureShape.CubeArray | TextureShape.Depth2d |
			TextureShape.Depth2dArray | TextureShape.DepthCube | TextureShape.Multisampled2d => -1,
	};
	if (dim < 0) { return p.fail("a storage texture of shape " + t.shape.toString()); }
	if (t.shape == TextureShape.D1) { p.need(Capability.Image1D); }
	return p.imageTypeId([
		p.scalarTypeId(texelScalar(t.format)),
		dim,
		0,
		isArrayTexture(t) ? 1 : 0,
		0,
		2,
		format,
	]);
}

function exchangeTypeId(this p: Spirv, s: ScalarKind): int32 {
	const members = [p.scalarTypeId(s), p.scalarTypeId(ScalarKind.Bool)];
	return p.declared("x" + String(members[0]), Op.TypeStruct, members);
}

function splitTypeId(this p: Spirv, t: ShaderType): int32 {
	const members = [p.typeId(predeclaredMemberType(t, 0)),
		p.typeId(predeclaredMemberType(t, 1))];
	return p.declared("r" + String(members[0]) + ":" + String(members[1]), Op.TypeStruct,
		members);
}

function typeId(this p: Spirv, t: ShaderType): int32 {
	return match (t.kind) {
		ShaderTypeKind.Void => p.declared("void", Op.TypeVoid, []),
		ShaderTypeKind.Scalar | ShaderTypeKind.Atomic => p.scalarTypeId(t.scalar),
		ShaderTypeKind.Vector => p.vectorTypeId(t.scalar, t.rows),
		ShaderTypeKind.Matrix => p.matrixTypeId(t.columns, t.rows),
		ShaderTypeKind.Array => p.arrayTypeId(p.typeId(t.element[0]), t.length,
			p.strideOf(t.element[0])),
		ShaderTypeKind.RuntimeArray => p.runtimeArrayTypeId(t.element[0]),
		ShaderTypeKind.Struct => p.structTypeId(t.structIndex),
		ShaderTypeKind.Texture => p.textureTypeId(t),
		ShaderTypeKind.Sampler => p.declared("sampler", Op.TypeSampler, []),
		ShaderTypeKind.StorageTexture => p.storageTextureTypeId(t),
		ShaderTypeKind.ExchangeResult => p.exchangeTypeId(t.scalar),
		ShaderTypeKind.ModfResult | ShaderTypeKind.FrexpResult => p.splitTypeId(t),
	};
}

// Workgroup memory may not say how it is laid out (VUID-StandaloneSpirv-None-10684), so its
// arrays are types of their own, without a stride.
function workgroupTypeId(this p: Spirv, t: ShaderType): int32 {
	return t.kind == ShaderTypeKind.Array ?
		p.arrayTypeId(p.workgroupTypeId(t.element[0]), t.length, 0) : p.typeId(t);
}

function functionTypeId(this p: Spirv, result: int32, params: int32[]): int32 {
	return p.declared("f" + String(result) + ":" + params.map((n) => String(n)).join(","),
		Op.TypeFunction, [result].concat(params));
}

function emit(this p: Spirv, opcode: Op, operands: int32[]): void {
	if (p.constantOwner != "") {
		p.fail("constant '" + p.constantOwner + "' is no constant expression");
		return;
	}
	inst(p.body, opcode, operands);
}

function typed(this p: Spirv, opcode: Op, type: int32, operands: int32[]): int32 {
	const id = p.fresh();
	p.emit(opcode, [type, id].concat(operands));
	return id;
}

function ext(this p: Spirv, t: ShaderType, instruction: GlslStd, args: int32[]): int32 {
	return p.typed(Op.ExtInst, p.typeId(t), [p.glsl, instruction as int32].concat(args));
}

function label(this p: Spirv, id: int32): void {
	p.emit(Op.Label, [id]);
	p.block = id;
	p.terminated = false;
}

function branch(this p: Spirv, target: int32): void {
	p.emit(Op.Branch, [target]);
	p.terminated = true;
}

function localVariable(this p: Spirv, t: ShaderType): int32 {
	const type = p.typeId(t);
	const id = p.fresh();
	p.variable(p.vars, id, StorageClass.Function, type, true);
	return id;
}

function boolConstant(this p: Spirv, value: boolean): int32 {
	return p.constant(value ? "true" : "false", value ? Op.ConstantTrue : Op.ConstantFalse,
		p.scalarTypeId(ScalarKind.Bool), []);
}

function scalarConstant(this p: Spirv, s: ScalarKind, v: float64): int32 {
	if (s == ScalarKind.Bool) { return p.boolConstant(v != 0.0); }
	const type = p.scalarTypeId(s);
	if (s == ScalarKind.F32) {
		const bits = f32Bits(v);
		if (bits < 0.0) { return p.fail("a literal outside the f32 range"); }
		return p.wordConstant(type, wordOf(bits));
	}
	const low = s == ScalarKind.I32 ? -2147483648.0 : 0.0;
	const high = s == ScalarKind.I32 ? 2147483647.0 : 4294967295.0;
	if (v < low || v > high || v != Math.floor(v)) {
		return p.fail("a " + s.toString() + " literal outside its range");
	}
	return p.wordConstant(type, wordOf(v));
}

function isConstant(this p: Spirv, id: int32): boolean {
	return p.constantIds.includes(id);
}

function flattened(this p: Spirv, parts: int32[]): int32[] {
	let out: int32[] = [];
	for (const x of parts) {
		const at = p.compositeIds.findIndex((c) => c == x);
		if (at < 0) {
			out.push(x);
			continue;
		}
		for (const y of p.compositeParts[at]) { out.push(y); }
	}
	return out;
}

function composite(this p: Spirv, t: ShaderType, parts: int32[]): int32 {
	const type = p.typeId(t);
	if (!parts.some((x) => !p.isConstant(x))) {
		const vector = t.kind == ShaderTypeKind.Vector;
		const flat = vector ? p.flattened(parts) : parts;
		if (!vector || flat.length == t.rows) {
			const id = p.constant("k" + String(type) + ":" + flat.map((n) => String(n)).join(","),
				Op.ConstantComposite, type, flat);
			if (!p.compositeIds.includes(id)) {
				p.compositeIds.push(id);
				p.compositeParts.push(flat);
			}
			return id;
		}
	}
	return p.typed(Op.CompositeConstruct, type, parts);
}

function splat(this p: Spirv, t: ShaderType, part: int32): int32 {
	if (t.kind != ShaderTypeKind.Vector) { return part; }
	let parts: int32[] = [];
	for (let i: int32 = 0; i < t.rows; i++) { parts.push(part); }
	return p.composite(t, parts);
}

function literalId(this p: Spirv, t: ShaderType, v: float64): int32 {
	return match (t.kind) {
		ShaderTypeKind.Scalar => p.scalarConstant(t.scalar, v),
		ShaderTypeKind.Vector => p.splat(t, p.scalarConstant(t.scalar, v)),
		ShaderTypeKind.Void | ShaderTypeKind.Matrix | ShaderTypeKind.Array |
			ShaderTypeKind.RuntimeArray | ShaderTypeKind.Struct | ShaderTypeKind.Texture |
			ShaderTypeKind.Sampler | ShaderTypeKind.StorageTexture | ShaderTypeKind.Atomic |
			ShaderTypeKind.ExchangeResult | ShaderTypeKind.ModfResult |
			ShaderTypeKind.FrexpResult => p.fail("a literal of a " + t.kind.toString()),
	};
}

function shaped(s: ScalarKind, rows: int32): ShaderType {
	return rows == 1 ? scalarType(s) : vectorType(s, rows);
}

function isNumeric(t: ShaderType): boolean {
	return t.kind == ShaderTypeKind.Scalar || t.kind == ShaderTypeKind.Vector;
}

function rowsOf(t: ShaderType): int32 {
	return t.kind == ShaderTypeKind.Vector ? t.rows : 1;
}

class Place {
	id: int32 = 0;
	base: int32 = 0;
	storage: StorageClass = StorageClass.UniformConstant;
	indices: int32[] = [];
}

function hoistedMember(e: ShaderExpr): boolean {
	return e.kind == ExprKind.BlockMember && e.type.kind == ShaderTypeKind.Matrix &&
		e.type.rows == 2;
}

function loadHoisted(this p: Spirv, e: ShaderExpr): int32 {
	const structIndex = p.module.resources[e.index].type.structIndex;
	const at = p.structSlots[structIndex][e.member];
	const column = vectorType(ScalarKind.F32, 2);
	let columns: int32[] = [];
	for (let c: int32 = 0; c < e.type.columns; c++) {
		const place = p.typed(Op.AccessChain,
			p.pointerTypeId(StorageClass.Uniform, p.typeId(column)),
			[p.resourceVars[e.index], p.intConstant(ScalarKind.I32, at + c)]);
		columns.push(p.typed(Op.Load, p.typeId(column), [place]));
	}
	return p.typed(Op.CompositeConstruct, p.typeId(e.type), columns);
}

function isPlace(this p: Spirv, e: ShaderExpr): boolean {
	return match (e.kind) {
		ExprKind.Local | ExprKind.Param | ExprKind.Io | ExprKind.Workgroup | ExprKind.Private |
			ExprKind.BlockMember => true,
		ExprKind.Resource => p.module.resources[e.index].kind == ResourceKind.StorageBuffer,
		ExprKind.Field | ExprKind.Index => p.isPlace(e.operands[0]) &&
			!hoistedMember(e.operands[0]),
		ExprKind.Swizzle => e.components.length == 1 && p.isPlace(e.operands[0]) &&
			!hoistedMember(e.operands[0]),
		ExprKind.Literal | ExprKind.Constant | ExprKind.Unary | ExprKind.Binary |
			ExprKind.Conditional | ExprKind.Call | ExprKind.Intrinsic | ExprKind.Construct |
			ExprKind.Convert => false,
	};
}

function ioPlace(this p: Spirv, index: int32): Place {
	const io = p.module.ios[index];
	if (io.stage != p.stage) {
		p.fail("io '" + io.name + "' belongs to the " + io.stage.toString() + " stage");
	}
	const place = placeAt(p.ioVars[index], turnsRead(io) ? StorageClass.Private :
		io.direction == IoDirection.In ? StorageClass.Input : StorageClass.Output);
	return io.builtin == Builtin.SampleMask ? place.into(p.intConstant(ScalarKind.I32, 0)) : place;
}

function placeAt(base: int32, storage: StorageClass): Place {
	let place = new Place();
	place.base = base;
	place.storage = storage;
	return place;
}

function into(this place: Place, index: int32): Place {
	place.indices.push(index);
	return place;
}

function placeOf(this p: Spirv, e: ShaderExpr): Place {
	const o = e.operands;
	return match (e.kind) {
		ExprKind.Local => placeAt(p.localVars[e.index], StorageClass.Function),
		ExprKind.Param => placeAt(p.paramVars[e.index], StorageClass.Function),
		ExprKind.Io => p.ioPlace(e.index),
		ExprKind.Workgroup => placeAt(p.workgroupVars[e.index], StorageClass.Workgroup),
		ExprKind.Private => placeAt(p.privateVars[e.index], StorageClass.Private),
		ExprKind.BlockMember => placeAt(p.resourceVars[e.index], StorageClass.Uniform)
			.into(p.intConstant(ScalarKind.I32,
				p.structSlots[p.module.resources[e.index].type.structIndex][e.member])),
		ExprKind.Resource => placeAt(p.resourceVars[e.index], StorageClass.StorageBuffer)
			.into(p.intConstant(ScalarKind.I32, 0)),
		ExprKind.Field => p.placeOf(o[0]).into(p.intConstant(ScalarKind.I32, e.index)),
		ExprKind.Index => p.placeOf(o[0]).into(p.value(o[1])),
		ExprKind.Swizzle => p.placeOf(o[0]).into(p.intConstant(ScalarKind.I32, e.components[0])),
		ExprKind.Literal | ExprKind.Constant | ExprKind.Unary | ExprKind.Binary |
			ExprKind.Conditional | ExprKind.Call | ExprKind.Intrinsic | ExprKind.Construct |
			ExprKind.Convert => {
			p.fail("a " + e.kind.toString() + " is no variable");
			return new Place();
		},
	};
}

function pointer(this p: Spirv, e: ShaderExpr): Place {
	let place = p.placeOf(e);
	if (place.storage == StorageClass.Workgroup && e.type.kind == ShaderTypeKind.Array) {
		place.id = p.fail("a workgroup array used whole: read or write one element at a time");
		return place;
	}
	place.id = place.indices.length == 0 ? place.base : p.typed(Op.AccessChain,
		p.pointerTypeId(place.storage, p.typeId(e.type)), [place.base].concat(place.indices));
	return place;
}

function load(this p: Spirv, e: ShaderExpr): int32 {
	if (hoistedMember(e)) { return p.loadHoisted(e); }
	const place = p.pointer(e);
	return p.typed(Op.Load, p.typeId(e.type), [place.id]);
}

function extracted(this p: Spirv, e: ShaderExpr): int32 {
	const base = e.operands[0];
	const whole = p.value(base);
	const type = p.typeId(e.type);
	if (e.kind == ExprKind.Field) { return p.typed(Op.CompositeExtract, type, [whole, e.index]); }
	if (e.kind == ExprKind.Swizzle) {
		if (e.components.length == 1) {
			return p.typed(Op.CompositeExtract, type, [whole, e.components[0]]);
		}
		return p.typed(Op.VectorShuffle, type, [whole, whole].concat(e.components));
	}
	const at = e.operands[1];
	if (at.kind == ExprKind.Literal) {
		return p.typed(Op.CompositeExtract, type, [whole, at.value as int32]);
	}
	const index = p.value(at);
	if (base.type.kind == ShaderTypeKind.Vector) {
		return p.typed(Op.VectorExtractDynamic, type, [whole, index]);
	}
	const spill = p.localVariable(base.type);
	p.emit(Op.Store, [spill, whole]);
	const element = p.typed(Op.AccessChain, p.pointerTypeId(StorageClass.Function, type),
		[spill, index]);
	return p.typed(Op.Load, type, [element]);
}

function turnsRead(io: ShaderIo): boolean {
	return io.builtin == Builtin.Position && io.stage == ShaderStage.Fragment;
}

function unary(this p: Spirv, e: ShaderExpr): int32 {
	const t = e.type;
	const operand = e.operands[0];
	if (p.constantOwner != "" && e.unary == UnaryOp.Negate && operand.kind == ExprKind.Literal &&
		t.kind == ShaderTypeKind.Scalar && t.scalar != ScalarKind.Bool) {
		return p.scalarConstant(t.scalar, -operand.value);
	}
	const x = p.value(e.operands[0]);
	if (!isNumeric(t)) {
		return p.fail(e.unary.toString() + " of a " + t.kind.toString());
	}
	const type = p.typeId(t);
	return match (e.unary) {
		UnaryOp.Negate => t.scalar == ScalarKind.Bool ? p.fail("Negate of a bool") :
			p.typed(t.scalar == ScalarKind.F32 ? Op.FNegate : Op.SNegate, type, [x]),
		UnaryOp.Not => p.typed(t.scalar == ScalarKind.Bool ? Op.LogicalNot : Op.Not, type, [x]),
	};
}

function isComparison(op: BinaryOp): boolean {
	return op == BinaryOp.Equal || op == BinaryOp.NotEqual || op == BinaryOp.Less ||
		op == BinaryOp.LessEqual || op == BinaryOp.Greater || op == BinaryOp.GreaterEqual;
}

function isBitwise(op: BinaryOp): boolean {
	return op == BinaryOp.BitAnd || op == BinaryOp.BitOr || op == BinaryOp.BitXor ||
		op == BinaryOp.LogicalAnd || op == BinaryOp.LogicalOr;
}

function binaryOpcode(op: BinaryOp, s: ScalarKind): Op {
	const f = s == ScalarKind.F32;
	const i = s == ScalarKind.I32;
	const b = s == ScalarKind.Bool;
	return match (op) {
		BinaryOp.Add => f ? Op.FAdd : Op.IAdd,
		BinaryOp.Sub => f ? Op.FSub : Op.ISub,
		BinaryOp.Mul => f ? Op.FMul : Op.IMul,
		BinaryOp.Div => f ? Op.FDiv : i ? Op.SDiv : Op.UDiv,
		BinaryOp.Mod => f ? Op.FRem : Op.UMod,
		BinaryOp.BitAnd => b ? Op.LogicalAnd : Op.BitwiseAnd,
		BinaryOp.BitOr => b ? Op.LogicalOr : Op.BitwiseOr,
		BinaryOp.BitXor => b ? Op.LogicalNotEqual : Op.BitwiseXor,
		BinaryOp.ShiftLeft => Op.ShiftLeftLogical,
		BinaryOp.ShiftRight => i ? Op.ShiftRightArithmetic : Op.ShiftRightLogical,
		BinaryOp.LogicalAnd => Op.LogicalAnd,
		BinaryOp.LogicalOr => Op.LogicalOr,
		BinaryOp.Equal => b ? Op.LogicalEqual : f ? Op.FOrdEqual : Op.IEqual,
		BinaryOp.NotEqual => b ? Op.LogicalNotEqual : f ? Op.FOrdNotEqual : Op.INotEqual,
		BinaryOp.Less => f ? Op.FOrdLessThan : i ? Op.SLessThan : Op.ULessThan,
		BinaryOp.LessEqual => f ? Op.FOrdLessThanEqual : i ? Op.SLessThanEqual :
			Op.ULessThanEqual,
		BinaryOp.Greater => f ? Op.FOrdGreaterThan : i ? Op.SGreaterThan : Op.UGreaterThan,
		BinaryOp.GreaterEqual => f ? Op.FOrdGreaterThanEqual : i ? Op.SGreaterThanEqual :
			Op.UGreaterThanEqual,
	};
}

function columnwise(this p: Spirv, op: BinaryOp, t: ShaderType, l: int32, r: int32): int32 {
	const column = p.typeId(vectorType(ScalarKind.F32, t.rows));
	let columns: int32[] = [];
	for (let c: int32 = 0; c < t.columns; c++) {
		const x = p.typed(Op.CompositeExtract, column, [l, c]);
		const y = p.typed(Op.CompositeExtract, column, [r, c]);
		columns.push(p.typed(op == BinaryOp.Add ? Op.FAdd : Op.FSub, column, [x, y]));
	}
	return p.typed(Op.CompositeConstruct, p.typeId(t), columns);
}

function matrixProduct(left: ShaderTypeKind, right: ShaderTypeKind): Op | null {
	if (left == ShaderTypeKind.Matrix) {
		return match (right) {
			ShaderTypeKind.Matrix => Op.MatrixTimesMatrix,
			ShaderTypeKind.Vector => Op.MatrixTimesVector,
			ShaderTypeKind.Scalar => Op.MatrixTimesScalar,
			_ => null,
		};
	}
	if (right != ShaderTypeKind.Matrix) { return null; }
	return match (left) {
		ShaderTypeKind.Vector => Op.VectorTimesMatrix,
		ShaderTypeKind.Scalar => Op.MatrixTimesScalar,
		_ => null,
	};
}

function comparison(
	this p: Spirv,
	op: BinaryOp,
	t: ShaderType,
	s: ScalarKind,
	rows: int32,
	a: int32,
	b: int32,
): int32 {
	const equality = op == BinaryOp.Equal || op == BinaryOp.NotEqual;
	if (s == ScalarKind.Bool && !equality) { return p.fail(op.toString() + " of bools"); }
	const compared = p.typed(binaryOpcode(op, s), p.typeId(shaped(ScalarKind.Bool, rows)), [a, b]);
	if (t.kind == ShaderTypeKind.Vector || rows == 1) { return compared; }
	if (!equality) { return p.fail(op.toString() + " of vectors into one bool"); }
	return p.typed(op == BinaryOp.Equal ? Op.All : Op.Any, p.typeId(t), [compared]);
}

function spread(this p: Spirv, t: ShaderType, x: int32, rows: int32): int32 {
	return t.kind == ShaderTypeKind.Scalar && rows > 1 ?
		p.splat(vectorType(t.scalar, rows), x) : x;
}

function arithmetic(
	this p: Spirv,
	op: BinaryOp,
	t: ShaderType,
	lt: ShaderType,
	l: int32,
	rt: ShaderType,
	r: int32,
): int32 {
	const type = p.typeId(t);
	const product = op == BinaryOp.Mul ? matrixProduct(lt.kind, rt.kind) : null;
	if (product !== null) {
		return p.typed(product, type, lt.kind == ShaderTypeKind.Scalar ? [r, l] : [l, r]);
	}
	if ((op == BinaryOp.Add || op == BinaryOp.Sub) && lt.kind == ShaderTypeKind.Matrix &&
		rt.kind == ShaderTypeKind.Matrix) {
		return p.columnwise(op, t, l, r);
	}
	if (!isNumeric(lt) || !isNumeric(rt)) {
		return p.fail(op.toString() + " of a " + (isNumeric(lt) ? rt : lt).kind.toString());
	}
	const s = lt.scalar;
	if (op == BinaryOp.Mul && s == ScalarKind.F32 && lt.kind != rt.kind) {
		return p.typed(Op.VectorTimesScalar, type,
			lt.kind == ShaderTypeKind.Vector ? [l, r] : [r, l]);
	}
	const rows = lt.kind == ShaderTypeKind.Vector ? lt.rows : rowsOf(rt);
	const a = p.spread(lt, l, rows);
	const b = p.spread(rt, r, rows);
	if (isComparison(op)) { return p.comparison(op, t, s, rows, a, b); }
	if (s == ScalarKind.Bool && !isBitwise(op)) { return p.fail(op.toString() + " of bools"); }
	if (op == BinaryOp.Mod && s == ScalarKind.I32) {
		const quotient = p.typed(Op.SDiv, type, [a, b]);
		const product = p.typed(Op.IMul, type, [quotient, b]);
		return p.typed(Op.ISub, type, [a, product]);
	}
	return p.typed(binaryOpcode(op, s), type, [a, b]);
}

function binary(this p: Spirv, e: ShaderExpr): int32 {
	if (e.binary == BinaryOp.LogicalAnd || e.binary == BinaryOp.LogicalOr) {
		return p.shortCircuit(e);
	}
	return p.twoSided(e, e.binary);
}

function twoSided(this p: Spirv, e: ShaderExpr, op: BinaryOp): int32 {
	const [a, b] = [e.operands[0], e.operands[1]];
	const l = p.value(a);
	const r = p.value(b);
	return p.arithmetic(op, e.type, a.type, l, b.type, r);
}

function shortCircuit(this p: Spirv, e: ShaderExpr): int32 {
	const and = e.binary == BinaryOp.LogicalAnd;
	const type = p.typeId(e.type);
	const l = p.value(e.operands[0]);
	if (!hasCallOrEffect(e.operands[1])) {
		const r = p.value(e.operands[1]);
		return p.typed(and ? Op.LogicalAnd : Op.LogicalOr, type, [l, r]);
	}
	const from = p.block;
	const right = p.fresh();
	const merge = p.fresh();
	p.emit(Op.SelectionMerge, [merge, 0]);
	p.emit(Op.BranchConditional, and ? [l, right, merge] : [l, merge, right]);
	p.label(right);
	const r = p.value(e.operands[1]);
	const fromRight = p.block;
	p.branch(merge);
	p.label(merge);
	return p.typed(Op.Phi, type, [p.boolConstant(!and), from, r, fromRight]);
}

function conditionFor(this p: Spirv, t: ShaderType, conditionType: ShaderType, c: int32): int32 {
	if (t.kind == ShaderTypeKind.Vector && conditionType.kind == ShaderTypeKind.Scalar) {
		return p.splat(vectorType(ScalarKind.Bool, t.rows), c);
	}
	return c;
}

function conditional(this p: Spirv, e: ShaderExpr): int32 {
	const o = e.operands;
	const t = e.type;
	const type = p.typeId(t);
	const c = p.value(o[0]);
	if (isNumeric(t) && !hasCallOrEffect(o[1]) && !hasCallOrEffect(o[2])) {
		const yes = p.value(o[1]);
		const no = p.value(o[2]);
		return p.typed(Op.Select, type, [p.conditionFor(t, o[0].type, c), yes, no]);
	}
	const yesLabel = p.fresh();
	const noLabel = p.fresh();
	const merge = p.fresh();
	p.emit(Op.SelectionMerge, [merge, 0]);
	p.emit(Op.BranchConditional, [c, yesLabel, noLabel]);
	p.label(yesLabel);
	const yes = p.value(o[1]);
	const fromYes = p.block;
	p.branch(merge);
	p.label(noLabel);
	const no = p.value(o[2]);
	const fromNo = p.block;
	p.branch(merge);
	p.label(merge);
	return p.typed(Op.Phi, type, [yes, fromYes, no, fromNo]);
}

function converted(this p: Spirv, from: ShaderType, t: ShaderType, x: int32): int32 {
	if (!isNumeric(t) || from.kind != t.kind || rowsOf(from) != rowsOf(t)) {
		return p.fail("a conversion from a " + from.kind.toString() + " to a " +
			t.kind.toString());
	}
	const s = from.scalar;
	const d = t.scalar;
	const type = p.typeId(t);
	if (s == d) { return x; }
	if (d == ScalarKind.Bool) {
		const zero = p.splat(from, p.scalarConstant(s, 0.0));
		return p.typed(s == ScalarKind.F32 ? Op.FUnordNotEqual : Op.INotEqual, type,
			[x, zero]);
	}
	if (s == ScalarKind.Bool) {
		const one = p.splat(t, p.scalarConstant(d, 1.0));
		const zero = p.splat(t, p.scalarConstant(d, 0.0));
		return p.typed(Op.Select, type, [x, one, zero]);
	}
	if (s == ScalarKind.F32) {
		return p.typed(d == ScalarKind.I32 ? Op.ConvertFToS : Op.ConvertFToU, type, [x]);
	}
	if (d == ScalarKind.F32) {
		return p.typed(s == ScalarKind.I32 ? Op.ConvertSToF : Op.ConvertUToF, type, [x]);
	}
	return p.typed(Op.Bitcast, type, [x]);
}

function selected(this p: Spirv, e: ShaderExpr): int32 {
	const o = e.operands;
	const t = e.type;
	if (!isNumeric(t)) {
		return p.fail("a Select of a " + t.kind.toString());
	}
	const no = p.value(o[0]);
	const yes = p.value(o[1]);
	const c = p.value(o[2]);
	return p.typed(Op.Select, p.typeId(t), [p.conditionFor(t, o[2].type, c), yes, no]);
}

// ANGLE's pre-rotation (TranslatorSPIRV.cpp:415-557, RewriteDfdy.cpp:46-120 @dd43f14): the backend
// pushes the screen's quarter turn, the rows of a 2x2 and an origin, the identity off the screen.
function turnMember(this p: Spirv, member: int32, type: int32): int32 {
	const rows = p.vectorTypeId(ScalarKind.F32, 4);
	const vec2 = p.vectorTypeId(ScalarKind.F32, 2);
	if (p.turnVar == 0) {
		const block = p.fresh();
		inst(p.globals, Op.TypeStruct, [block, rows, vec2]);
		p.decorate(block, Decoration.Block, []);
		p.memberDecorate(block, 0, Decoration.Offset, [0]);
		p.memberDecorate(block, 1, Decoration.Offset, [16]);
		p.turnVar = p.fresh();
		p.variable(p.globals, p.turnVar, StorageClass.PushConstant, block, false);
		p.name(p.turnVar, "screenTurn");
	}
	const at = p.typed(Op.AccessChain, p.pointerTypeId(StorageClass.PushConstant, type),
		[p.turnVar, p.intConstant(ScalarKind.I32, member)]);
	return p.typed(Op.Load, type, [at]);
}

function turnRow(this p: Spirv, rows: int32, first: int32): int32 {
	return p.typed(Op.VectorShuffle, p.vectorTypeId(ScalarKind.F32, 2),
		[rows, rows, first, first + 1]);
}

function turnedDerivative(
	this p: Spirv,
	t: ShaderType,
	of: int32,
	x: Op,
	y: Op,
	row: int32,
): int32 {
	const type = p.typeId(t);
	const f32 = p.scalarTypeId(ScalarKind.F32);
	const rows = p.turnMember(0, p.vectorTypeId(ScalarKind.F32, 4));
	const along = (opcode: Op, component: int32): int32 => {
		const weight = p.typed(Op.CompositeExtract, f32, [rows, component]);
		return p.typed(Op.FMul, type, [p.typed(opcode, type, [of]), p.splat(t, weight)]);
	};
	const across = along(x, row);
	return p.typed(Op.FAdd, type, [across, along(y, row + 1)]);
}

function turnedPosition(this p: Spirv, position: int32, origin: boolean): int32 {
	const f32 = p.scalarTypeId(ScalarKind.F32);
	const vec2 = p.vectorTypeId(ScalarKind.F32, 2);
	const vec4 = p.vectorTypeId(ScalarKind.F32, 4);
	const rows = p.turnMember(0, vec4);
	const xy = p.turnRow(position, 0);
	const x = p.typed(Op.Dot, f32, [xy, p.turnRow(rows, 0)]);
	const y = p.typed(Op.Dot, f32, [xy, p.turnRow(rows, 2)]);
	let turned = p.typed(Op.CompositeConstruct, vec2, [x, y]);
	if (origin) { turned = p.typed(Op.FAdd, vec2, [turned, p.turnMember(1, vec2)]); }
	return p.typed(Op.VectorShuffle, vec4, [turned, position, 0, 1, 4, 5]);
}

function standard(op: Intrinsic): GlslStd | null {
	return match (op) {
		Intrinsic.Round => GlslStd.RoundEven,
		Intrinsic.Trunc => GlslStd.Trunc,
		Intrinsic.Floor => GlslStd.Floor,
		Intrinsic.Ceil => GlslStd.Ceil,
		Intrinsic.Fract => GlslStd.Fract,
		Intrinsic.Radians => GlslStd.Radians,
		Intrinsic.Degrees => GlslStd.Degrees,
		Intrinsic.Sin => GlslStd.Sin,
		Intrinsic.Cos => GlslStd.Cos,
		Intrinsic.Tan => GlslStd.Tan,
		Intrinsic.Asin => GlslStd.Asin,
		Intrinsic.Acos => GlslStd.Acos,
		Intrinsic.Atan => GlslStd.Atan,
		Intrinsic.Sinh => GlslStd.Sinh,
		Intrinsic.Cosh => GlslStd.Cosh,
		Intrinsic.Tanh => GlslStd.Tanh,
		Intrinsic.Asinh => GlslStd.Asinh,
		Intrinsic.Acosh => GlslStd.Acosh,
		Intrinsic.Atanh => GlslStd.Atanh,
		Intrinsic.Atan2 => GlslStd.Atan2,
		Intrinsic.Pow => GlslStd.Pow,
		Intrinsic.Exp => GlslStd.Exp,
		Intrinsic.Log => GlslStd.Log,
		Intrinsic.Exp2 => GlslStd.Exp2,
		Intrinsic.Log2 => GlslStd.Log2,
		Intrinsic.Sqrt => GlslStd.Sqrt,
		Intrinsic.InverseSqrt => GlslStd.InverseSqrt,
		Intrinsic.Determinant => GlslStd.Determinant,
		Intrinsic.Mix => GlslStd.FMix,
		Intrinsic.Step => GlslStd.Step,
		Intrinsic.Smoothstep => GlslStd.SmoothStep,
		Intrinsic.Fma => GlslStd.Fma,
		Intrinsic.Ldexp => GlslStd.Ldexp,
		Intrinsic.Modf => GlslStd.ModfStruct,
		Intrinsic.Frexp => GlslStd.FrexpStruct,
		Intrinsic.Pack4x8Snorm => GlslStd.PackSnorm4x8,
		Intrinsic.Pack4x8Unorm => GlslStd.PackUnorm4x8,
		Intrinsic.Pack2x16Snorm => GlslStd.PackSnorm2x16,
		Intrinsic.Pack2x16Unorm => GlslStd.PackUnorm2x16,
		Intrinsic.Pack2x16Float => GlslStd.PackHalf2x16,
		Intrinsic.Unpack2x16Snorm => GlslStd.UnpackSnorm2x16,
		Intrinsic.Unpack2x16Unorm => GlslStd.UnpackUnorm2x16,
		Intrinsic.Unpack2x16Float => GlslStd.UnpackHalf2x16,
		Intrinsic.Unpack4x8Snorm => GlslStd.UnpackSnorm4x8,
		Intrinsic.Unpack4x8Unorm => GlslStd.UnpackUnorm4x8,
		Intrinsic.Length => GlslStd.Length,
		Intrinsic.Distance => GlslStd.Distance,
		Intrinsic.Cross => GlslStd.Cross,
		Intrinsic.Normalize => GlslStd.Normalize,
		Intrinsic.FaceForward => GlslStd.FaceForward,
		Intrinsic.Reflect => GlslStd.Reflect,
		Intrinsic.Refract => GlslStd.Refract,
		Intrinsic.FirstTrailingBit => GlslStd.FindILsb,
		_ => null,
	};
}

function bits(this p: Spirv, e: ShaderExpr, args: int32[]): int32 {
	const insert = e.intrinsic == Intrinsic.InsertBits;
	const u32 = scalarType(ScalarKind.U32);
	const width = p.intConstant(ScalarKind.U32, 32);
	const offset = p.ext(u32, GlslStd.UMin, [args[insert ? 2 : 1], width]);
	const room = p.typed(Op.ISub, p.typeId(u32), [width, offset]);
	const count = p.ext(u32, GlslStd.UMin, [args[insert ? 3 : 2], room]);
	const type = p.typeId(e.type);
	if (insert) { return p.typed(Op.BitFieldInsert, type, [args[0], args[1], offset, count]); }
	const signed = e.operands[0].type.scalar == ScalarKind.I32;
	return p.typed(signed ? Op.BitFieldSExtract : Op.BitFieldUExtract, type,
		[args[0], offset, count]);
}

function spreads(op: Intrinsic): boolean {
	return op == Intrinsic.Min || op == Intrinsic.Max || op == Intrinsic.Clamp ||
		op == Intrinsic.Mix || op == Intrinsic.Step || op == Intrinsic.Smoothstep ||
		op == Intrinsic.Fma || op == Intrinsic.Pow || op == Intrinsic.Atan2;
}

function widened(this p: Spirv, e: ShaderExpr): int32[] {
	const rows = e.type.rows;
	const spread = spreads(e.intrinsic) && e.type.kind == ShaderTypeKind.Vector;
	return e.operands.map((a) => {
		const x = p.value(a);
		return spread && a.type.kind == ShaderTypeKind.Scalar ?
			p.splat(vectorType(a.type.scalar, rows), x) : x;
	});
}

function clamped(this p: Spirv, t: ShaderType, s: ScalarKind, args: int32[]): int32 {
	if (s == ScalarKind.F32) { return p.ext(t, GlslStd.FClamp, args); }
	const signed = s == ScalarKind.I32;
	const raised = p.ext(t, signed ? GlslStd.SMax : GlslStd.UMax, [args[0], args[1]]);
	return p.ext(t, signed ? GlslStd.SMin : GlslStd.UMin, [raised, args[2]]);
}

function saturated(this p: Spirv, t: ShaderType, x: int32): int32 {
	const zero = p.splat(t, p.scalarConstant(ScalarKind.F32, 0.0));
	const one = p.splat(t, p.scalarConstant(ScalarKind.F32, 1.0));
	return p.ext(t, GlslStd.FClamp, [x, zero, one]);
}

function controlledDerivative(this p: Spirv, op: Intrinsic, t: ShaderType, x: int32): int32 {
	p.need(Capability.DerivativeControl);
	return match (op) {
		Intrinsic.DpdxFine => p.turnedDerivative(t, x, Op.DPdxFine, Op.DPdyFine, 0),
		Intrinsic.DpdyFine => p.turnedDerivative(t, x, Op.DPdxFine, Op.DPdyFine, 2),
		Intrinsic.DpdxCoarse => p.turnedDerivative(t, x, Op.DPdxCoarse, Op.DPdyCoarse, 0),
		Intrinsic.DpdyCoarse => p.turnedDerivative(t, x, Op.DPdxCoarse, Op.DPdyCoarse, 2),
		Intrinsic.FwidthCoarse => p.typed(Op.FwidthCoarse, p.typeId(t), [x]),
		Intrinsic.FwidthFine => p.typed(Op.FwidthFine, p.typeId(t), [x]),
		_ => p.fail(op.toString() + " is no coarse or fine derivative"),
	};
}

function leadingZeros(this p: Spirv, t: ShaderType, args: int32[]): int32 {
	const highest = p.ext(t, GlslStd.FindUMsb, args);
	return p.typed(Op.ISub, p.typeId(t), [p.splat(t, p.intConstant(t.scalar, 31)), highest]);
}

function trailingZeros(this p: Spirv, t: ShaderType, args: int32[]): int32 {
	const lowest = p.ext(t, GlslStd.FindILsb, args);
	return p.ext(t, GlslStd.UMin, [p.splat(t, p.intConstant(t.scalar, 32)), lowest]);
}

function standardCall(this p: Spirv, op: Intrinsic, t: ShaderType, args: int32[]): int32 {
	const instruction = standard(op);
	return instruction === null ? p.fail(op.toString() + " is not printed yet") :
		p.ext(t, instruction, args);
}

function math(this p: Spirv, e: ShaderExpr): int32 {
	const op = e.intrinsic;
	const t = e.type;
	const s = e.operands[0].type.scalar;
	const args = p.widened(e);
	const f = s == ScalarKind.F32;
	const i = s == ScalarKind.I32;
	const type = p.typeId(t);
	return match (op) {
		Intrinsic.Abs => f ? p.ext(t, GlslStd.FAbs, args) : i ? p.ext(t, GlslStd.SAbs, args) :
			p.typed(Op.CopyObject, type, args),
		Intrinsic.Sign => f ? p.ext(t, GlslStd.FSign, args) : i ? p.ext(t, GlslStd.SSign, args) :
			p.fail("Sign of a u32"),
		Intrinsic.Min => p.ext(t, f ? GlslStd.FMin : i ? GlslStd.SMin : GlslStd.UMin, args),
		Intrinsic.Max => p.ext(t, f ? GlslStd.FMax : i ? GlslStd.SMax : GlslStd.UMax, args),
		Intrinsic.Clamp => p.clamped(t, s, args),
		Intrinsic.Saturate => p.saturated(t, args[0]),
		Intrinsic.Dot => f ? p.typed(Op.Dot, type, args) :
			p.fail("Dot of integer vectors is not printed yet"),
		Intrinsic.Transpose => p.typed(Op.Transpose, type, args),
		Intrinsic.Dpdx => p.turnedDerivative(t, args[0], Op.DPdx, Op.DPdy, 0),
		Intrinsic.Dpdy => p.turnedDerivative(t, args[0], Op.DPdx, Op.DPdy, 2),
		Intrinsic.Fwidth => p.typed(Op.Fwidth, type, args),
		Intrinsic.DpdxFine | Intrinsic.DpdyFine | Intrinsic.DpdxCoarse | Intrinsic.DpdyCoarse |
			Intrinsic.FwidthCoarse | Intrinsic.FwidthFine => p.controlledDerivative(op, t, args[0]),
		Intrinsic.Bitcast => p.typed(Op.Bitcast, type, args),
		Intrinsic.CountLeadingZeros => p.leadingZeros(t, args),
		Intrinsic.CountTrailingZeros => p.trailingZeros(t, args),
		Intrinsic.CountOneBits => p.typed(Op.BitCount, type, args),
		Intrinsic.ReverseBits => p.typed(Op.BitReverse, type, args),
		Intrinsic.FirstLeadingBit => p.ext(t, i ? GlslStd.FindSMsb : GlslStd.FindUMsb, args),
		Intrinsic.ExtractBits | Intrinsic.InsertBits => p.bits(e, args),
		_ => p.standardCall(op, t, args),
	};
}

function upperLeft(this p: Spirv, e: ShaderExpr): int32 {
	const source = e.operands[0];
	const whole = p.value(source);
	const wide = p.typeId(vectorType(ScalarKind.F32, source.type.rows));
	const narrow = p.typeId(vectorType(ScalarKind.F32, 3));
	let columns: int32[] = [];
	for (let c: int32 = 0; c < 3; c++) {
		const column = p.typed(Op.CompositeExtract, wide, [whole, c]);
		columns.push(p.typed(Op.VectorShuffle, narrow, [column, column, 0, 1, 2]));
	}
	return p.typed(Op.CompositeConstruct, p.typeId(e.type), columns);
}

function controlBarrier(this p: Spirv, execution: int32, memory: int32, semantics: int32): int32 {
	p.emit(Op.ControlBarrier, [
		p.intConstant(ScalarKind.U32, execution),
		p.intConstant(ScalarKind.U32, memory),
		p.intConstant(ScalarKind.U32, semantics),
	]);
	return 0;
}

function workgroupBarrier(this p: Spirv): int32 { return p.controlBarrier(2, 2, 264); }

function storageBarrier(this p: Spirv): int32 { return p.controlBarrier(2, 1, 72); }

function textureBarrier(this p: Spirv): int32 { return p.controlBarrier(2, 2, 2056); }

function atomicOpcode(op: Intrinsic, s: ScalarKind): Op | null {
	const signed = s == ScalarKind.I32;
	return match (op) {
		Intrinsic.AtomicAdd => Op.AtomicIAdd,
		Intrinsic.AtomicSub => Op.AtomicISub,
		Intrinsic.AtomicMax => signed ? Op.AtomicSMax : Op.AtomicUMax,
		Intrinsic.AtomicMin => signed ? Op.AtomicSMin : Op.AtomicUMin,
		Intrinsic.AtomicAnd => Op.AtomicAnd,
		Intrinsic.AtomicOr => Op.AtomicOr,
		Intrinsic.AtomicXor => Op.AtomicXor,
		Intrinsic.AtomicExchange => Op.AtomicExchange,
		_ => null,
	};
}

function atomic(this p: Spirv, e: ShaderExpr): int32 {
	const op = e.intrinsic;
	const target = e.operands[0];
	if (!p.isPlace(target)) {
		return p.fail(op.toString() + " of a value that is no variable");
	}
	const place = p.pointer(target);
	const scope = p.intConstant(ScalarKind.U32, place.storage == StorageClass.Workgroup ? 2 : 1);
	const relaxed = p.intConstant(ScalarKind.U32, 0);
	const s = target.type.scalar;
	const type = p.scalarTypeId(s);
	const rest = e.operands.slice(1).map((a) => p.value(a));
	if (op == Intrinsic.AtomicLoad) {
		return p.typed(Op.AtomicLoad, type, [place.id, scope, relaxed]);
	}
	if (op == Intrinsic.AtomicStore) {
		p.emit(Op.AtomicStore, [place.id, scope, relaxed, rest[0]]);
		return 0;
	}
	if (op == Intrinsic.AtomicCompareExchangeWeak) {
		const old = p.typed(Op.AtomicCompareExchange, type,
			[place.id, scope, relaxed, relaxed, rest[1], rest[0]]);
		const exchanged = p.typed(Op.IEqual, p.scalarTypeId(ScalarKind.Bool), [old, rest[0]]);
		return p.typed(Op.CompositeConstruct, p.typeId(e.type), [old, exchanged]);
	}
	const opcode = atomicOpcode(op, s);
	if (opcode === null) { return p.fail(op.toString() + " is not printed yet"); }
	return p.typed(opcode, type, [place.id, scope, relaxed, rest[0]]);
}

const IMAGE_BIAS = 1;
const IMAGE_LOD = 2;
const IMAGE_GRAD = 4;
const IMAGE_CONST_OFFSET = 8;
const IMAGE_SAMPLE = 64;

function handle(this p: Spirv, e: ShaderExpr): int32 {
	if (e.kind != ExprKind.Resource) {
		return p.fail("a texture or sampler that is no resource binding");
	}
	return p.typed(Op.Load, p.typeId(e.type), [p.resourceVars[e.index]]);
}

function sampledImage(this p: Spirv, texture: ShaderExpr, sampler: ShaderExpr): int32 {
	const image = p.handle(texture);
	const s = p.handle(sampler);
	const imageType = p.typeId(texture.type);
	const type = p.declared("si" + String(imageType), Op.TypeSampledImage, [imageType]);
	return p.typed(Op.SampledImage, type, [image, s]);
}

function coordinates(this p: Spirv, at: ShaderExpr, layered: boolean, layer: ShaderExpr): int32 {
	const c = p.value(at);
	if (!layered) { return c; }
	const s = at.type.scalar;
	const l = p.converted(layer.type, scalarType(s), p.value(layer));
	return p.typed(Op.CompositeConstruct, p.typeId(vectorType(s, rowsOf(at.type) + 1)), [c, l]);
}

function texel(this p: Spirv, t: ShaderType, wanted: ShaderType): int32 {
	return p.typeId(isDepthShape(t.shape) ? vectorType(ScalarKind.F32, 4) : wanted);
}

function depthTexel(this p: Spirv, t: ShaderType, e: ShaderExpr, fetched: int32): int32 {
	if (!isDepthShape(t.shape)) { return fetched; }
	return p.typed(Op.CompositeExtract, p.typeId(e.type), [fetched, 0]);
}

// The image operands of a sample: their mask, then one id per bit in the order of the bits, the
// constant offset's last. The offset of a sample is a constant composite, as the image operand
// needs.
function imageOperands(this p: Spirv, e: ShaderExpr, mask: int32, ids: int32[]): int32[] {
	if (!hasOffset(e)) { return mask == 0 ? [] : [mask].concat(ids); }
	return [mask | IMAGE_CONST_OFFSET].concat(ids).concat([p.value(offsetOf(e))]);
}

function sample(this p: Spirv, e: ShaderExpr): int32 {
	const op = e.intrinsic;
	const o = e.operands;
	const t = o[0].type;
	const layered = isArrayTexture(t);
	const next = layered ? 4 : 3;
	const image = p.sampledImage(o[0], o[1]);
	const at = p.coordinates(o[2], layered, o[layered ? 3 : 2]);
	const type = p.texel(t, e.type);
	const explicit = (mask: int32, ids: int32[]) => p.typed(Op.ImageSampleExplicitLod, type,
		[image, at].concat(p.imageOperands(e, mask, ids)));
	const implicit = (mask: int32, ids: int32[]) => p.typed(Op.ImageSampleImplicitLod, type,
		[image, at].concat(p.imageOperands(e, mask, ids)));
	const fetched = match (op) {
		Intrinsic.TextureSample => p.stage == ShaderStage.Fragment ? implicit(0, []) :
			explicit(IMAGE_LOD, [p.scalarConstant(ScalarKind.F32, 0.0)]),
		Intrinsic.TextureSampleLevel => explicit(IMAGE_LOD,
			[p.converted(o[next].type, scalarType(ScalarKind.F32), p.value(o[next]))]),
		Intrinsic.TextureSampleBias => implicit(IMAGE_BIAS, [p.value(o[next])]),
		_ => explicit(IMAGE_GRAD, [p.value(o[next]), p.value(o[next + 1])]),
	};
	return p.depthTexel(t, e, fetched);
}

function compare(this p: Spirv, e: ShaderExpr): int32 {
	const o = e.operands;
	const level = e.intrinsic == Intrinsic.TextureSampleCompareLevel;
	const layered = o[0].type.shape == TextureShape.Depth2dArray;
	const image = p.sampledImage(o[0], o[1]);
	const located = p.coordinates(o[2], layered, o[3]);
	const reference = p.value(o[layered ? 4 : 3]);
	// Adreno's Vulkan compiler can read Dref from the coordinate instead of the operand (wgpu PR
	// 11319); keep it there too, as glslang (GlslangToSpv.cpp:8313-8322) and ANGLE's OutputSPIRV do.
	const rows = rowsOf(o[2].type) + (layered ? 1 : 0);
	const at = p.typed(Op.CompositeConstruct, p.typeId(vectorType(ScalarKind.F32, rows + 1)),
		[located, reference]);
	const type = p.scalarTypeId(ScalarKind.F32);
	if (!level && p.stage == ShaderStage.Fragment) {
		return p.typed(Op.ImageSampleDrefImplicitLod, type,
			[image, at, reference].concat(p.imageOperands(e, 0, [])));
	}
	return p.typed(Op.ImageSampleDrefExplicitLod, type, [image, at, reference].concat(
		p.imageOperands(e, IMAGE_LOD, [p.scalarConstant(ScalarKind.F32, 0.0)])));
}

function texelLoad(this p: Spirv, e: ShaderExpr): int32 {
	const o = withoutSamplers(e.operands);
	const t = o[0].type;
	const layered = isArrayTexture(t);
	if (t.kind == ShaderTypeKind.StorageTexture) {
		if (t.format == TexelFormat.Bgra8unorm) {
			p.need(Capability.StorageImageReadWithoutFormat);
		}
		const image = p.handle(o[0]);
		const at = p.coordinates(o[1], layered, o[layered ? 2 : 1]);
		return p.typed(Op.ImageRead, p.typeId(e.type), [image, at]);
	}
	if (t.kind != ShaderTypeKind.Texture) {
		return p.fail("TextureLoad of a " + t.kind.toString());
	}
	if (o.length < (layered ? 4 : 3)) {
		return p.fail("TextureLoad of a sampled texture takes a level");
	}
	const image = p.handle(o[0]);
	const at = p.coordinates(o[1], layered, o[layered ? 2 : 1]);
	const extra = p.value(o[layered ? 3 : 2]);
	const operand = t.shape == TextureShape.Multisampled2d ? IMAGE_SAMPLE : IMAGE_LOD;
	const fetched = p.typed(Op.ImageFetch, p.texel(t, e.type), [image, at, operand, extra]);
	return p.depthTexel(t, e, fetched);
}

function texelStore(this p: Spirv, e: ShaderExpr): int32 {
	const o = e.operands;
	const t = o[0].type;
	if (t.kind != ShaderTypeKind.StorageTexture) {
		return p.fail("TextureStore to a " + t.kind.toString());
	}
	const layered = isArrayTexture(t);
	if (t.format == TexelFormat.Bgra8unorm) { p.need(Capability.StorageImageWriteWithoutFormat); }
	const image = p.handle(o[0]);
	const at = p.coordinates(o[1], layered, o[layered ? 2 : 1]);
	const written = p.value(o[layered ? 3 : 2]);
	p.emit(Op.ImageWrite, [image, at, written]);
	return 0;
}

function unsignedAs(this p: Spirv, wanted: ShaderType, x: int32): int32 {
	return wanted.scalar == ScalarKind.U32 ? x : p.typed(Op.Bitcast, p.typeId(wanted), [x]);
}

function dimensions(this p: Spirv, e: ShaderExpr): int32 {
	const o = withoutSamplers(e.operands);
	const t = o[0].type;
	const dims: int32 = t.shape == TextureShape.D3 ? 3 : t.shape == TextureShape.D1 ? 1 : 2;
	if (rowsOf(e.type) != dims || (dims > 1) != (e.type.kind == ShaderTypeKind.Vector)) {
		return p.fail("TextureDimensions into a " + e.type.kind.toString() + " of " +
			String(rowsOf(e.type)));
	}
	p.need(Capability.ImageQuery);
	const layered = isArrayTexture(t);
	const queried = dims == 1 ? scalarType(ScalarKind.U32) :
		vectorType(ScalarKind.U32, layered ? dims + 1 : dims);
	const image = p.handle(o[0]);
	const lod = t.kind == ShaderTypeKind.Texture && t.shape != TextureShape.Multisampled2d;
	const size = lod ?
		p.typed(Op.ImageQuerySizeLod, p.typeId(queried),
			[image, o.length > 1 ? p.value(o[1]) : p.intConstant(ScalarKind.I32, 0)]) :
		p.typed(Op.ImageQuerySize, p.typeId(queried), [image]);
	const unsigned = vectorType(ScalarKind.U32, dims);
	const kept = !layered ? size : p.typed(Op.VectorShuffle, p.typeId(unsigned),
		dims == 3 ? [size, size, 0, 1, 2] : [size, size, 0, 1]);
	return p.unsignedAs(e.type, kept);
}

function queriedCount(this p: Spirv, e: ShaderExpr, query: Op): int32 {
	p.need(Capability.ImageQuery);
	const count = p.typed(query, p.typeId(scalarType(ScalarKind.U32)), [p.handle(e.operands[0])]);
	return p.unsignedAs(e.type, count);
}

function layerCount(this p: Spirv, e: ShaderExpr): int32 {
	const t = e.operands[0].type;
	if (!isArrayTexture(t)) { return p.fail("TextureNumLayers of a " + t.shape.toString()); }
	p.need(Capability.ImageQuery);
	const image = p.handle(e.operands[0]);
	const queried = p.typeId(vectorType(ScalarKind.U32, 3));
	const size = t.kind == ShaderTypeKind.Texture ?
		p.typed(Op.ImageQuerySizeLod, queried, [image, p.intConstant(ScalarKind.I32, 0)]) :
		p.typed(Op.ImageQuerySize, queried, [image]);
	const count = p.typed(Op.CompositeExtract, p.typeId(scalarType(ScalarKind.U32)),
		[size, 2]);
	return p.unsignedAs(e.type, count);
}

function arrayLength(this p: Spirv, e: ShaderExpr): int32 {
	const count = p.typed(Op.ArrayLength, p.typeId(scalarType(ScalarKind.U32)),
		[p.resourceVars[e.operands[0].index], 0]);
	return p.unsignedAs(e.type, count);
}

function resourceValue(this p: Spirv, e: ShaderExpr): int32 {
	const r = p.module.resources[e.index];
	if (r.kind == ResourceKind.UniformBlock || r.kind == ResourceKind.StorageBuffer) {
		return p.fail("resource '" + r.name + "' read as a whole");
	}
	return p.typed(Op.Load, p.typeId(e.type), [p.resourceVars[e.index]]);
}

function moduleConstant(this p: Spirv, index: int32): int32 {
	if (p.constantValues[index] != 0) { return p.constantValues[index]; }
	const c = p.module.constants[index];
	const outer = p.constantOwner;
	p.constantOwner = c.name;
	const id = p.value(c.value);
	p.constantOwner = outer;
	p.constantValues[index] = id;
	return id;
}

function call(this p: Spirv, e: ShaderExpr): int32 {
	const args = e.operands.map((a) => p.value(a));
	const f = p.module.functions[e.index];
	return p.typed(Op.FunctionCall, p.typeId(f.result), [p.functionIds[e.index]].concat(args));
}

function vectorOf(this p: Spirv, t: ShaderType, o: ShaderExpr[], parts: int32[]): int32 {
	const from = o[0].type;
	if (o.length == 1 && from.kind == ShaderTypeKind.Scalar) { return p.splat(t, parts[0]); }
	if (o.length == 1 && from.kind == ShaderTypeKind.Vector && from.rows == t.rows) {
		return p.converted(from, t, parts[0]);
	}
	let components: int32 = 0;
	for (const a of o) { components += rowsOf(a.type); }
	if (components != t.rows) {
		return p.fail("a vector of " + String(t.rows) + " built from " + String(components) +
			" components");
	}
	return p.composite(t, parts);
}

function matrixOf(this p: Spirv, t: ShaderType, o: ShaderExpr[], parts: int32[]): int32 {
	if (o.length == t.columns && !o.some((a) => a.type.kind != ShaderTypeKind.Vector)) {
		return p.composite(t, parts);
	}
	if (o.length != t.columns * t.rows || o.some((a) => a.type.kind != ShaderTypeKind.Scalar)) {
		return p.fail("a matrix built from " + String(o.length) + " operands");
	}
	const column = vectorType(ScalarKind.F32, t.rows);
	let columns: int32[] = [];
	for (let c: int32 = 0; c < t.columns; c++) {
		columns.push(p.composite(column, parts.slice(c * t.rows, (c + 1) * t.rows)));
	}
	return p.composite(t, columns);
}

function construct(this p: Spirv, e: ShaderExpr): int32 {
	const t = e.type;
	const o = e.operands;
	if (o.length == 0) { return p.nullConstant(p.typeId(t)); }
	const parts = o.map((a) => p.value(a));
	if (o.length == 1 && sameShaderType(o[0].type, t)) { return parts[0]; }
	return match (t.kind) {
		ShaderTypeKind.Vector => p.vectorOf(t, o, parts),
		ShaderTypeKind.Matrix => p.matrixOf(t, o, parts),
		ShaderTypeKind.Struct | ShaderTypeKind.Array | ShaderTypeKind.ExchangeResult =>
			p.composite(t, parts),
		_ => p.fail("a Construct of a " + t.kind.toString()),
	};
}

function intrinsic(this p: Spirv, e: ShaderExpr): int32 {
	const op = e.intrinsic;
	const o = e.operands;
	return match (op) {
		Intrinsic.Any => p.typed(Op.Any, p.typeId(e.type), [p.value(o[0])]),
		Intrinsic.All => p.typed(Op.All, p.typeId(e.type), [p.value(o[0])]),
		Intrinsic.Select => p.selected(e),
		Intrinsic.UpperLeft3x3 => p.upperLeft(e),
		Intrinsic.Inverse => isSquareMatrix(e.type) ?
			p.ext(e.type, GlslStd.MatrixInverse, [p.value(o[0])]) :
			p.fail("inverse of a " + e.type.kind.toString() + " that is no square matrix"),
		Intrinsic.WorkgroupBarrier => p.workgroupBarrier(),
		Intrinsic.StorageBarrier => p.storageBarrier(),
		Intrinsic.TextureBarrier => p.textureBarrier(),
		Intrinsic.TextureSample | Intrinsic.TextureSampleLevel | Intrinsic.TextureSampleBias |
			Intrinsic.TextureSampleGrad => p.sample(e),
		Intrinsic.TextureSampleCompare | Intrinsic.TextureSampleCompareLevel => p.compare(e),
		Intrinsic.TextureLoad => p.texelLoad(e),
		Intrinsic.TextureStore => p.texelStore(e),
		Intrinsic.TextureDimensions => p.dimensions(e),
		Intrinsic.TextureNumSamples => p.queriedCount(e, Op.ImageQuerySamples),
		Intrinsic.TextureNumLevels => p.queriedCount(e, Op.ImageQueryLevels),
		Intrinsic.TextureNumLayers => p.layerCount(e),
		Intrinsic.ArrayLength => p.arrayLength(e),
		Intrinsic.WorkgroupUniformLoad => p.value(o[0]),
		_ => isMath(op) ? p.math(e) : isAtomic(op) ? p.atomic(e) :
			isComponentCompare(op) ? p.twoSided(e, componentCompare(op)) :
			p.fail(op.toString() + " is not printed yet"),
	};
}

function valueOf(this p: Spirv, e: ShaderExpr): int32 {
	if (p.error != "") { return 0; }
	return match (e.kind) {
		ExprKind.Literal => p.literalId(e.type, e.value),
		ExprKind.Local | ExprKind.Param | ExprKind.Io | ExprKind.Workgroup | ExprKind.Private |
			ExprKind.BlockMember => p.load(e),
		ExprKind.Resource => p.resourceValue(e),
		ExprKind.Constant => p.moduleConstant(e.index),
		ExprKind.Unary => p.unary(e),
		ExprKind.Binary => p.binary(e),
		ExprKind.Conditional => p.conditional(e),
		ExprKind.Call => p.call(e),
		ExprKind.Intrinsic => p.intrinsic(e),
		ExprKind.Construct => p.construct(e),
		ExprKind.Convert => p.converted(e.operands[0].type, e.type, p.value(e.operands[0])),
		ExprKind.Field | ExprKind.Swizzle | ExprKind.Index =>
			p.isPlace(e) ? p.load(e) : p.extracted(e),
	};
}

function assignBinary(op: AssignOp): BinaryOp {
	return match (op) {
		AssignOp.Sub | AssignOp.Decrement => BinaryOp.Sub,
		AssignOp.Mul => BinaryOp.Mul,
		AssignOp.Div => BinaryOp.Div,
		AssignOp.Mod => BinaryOp.Mod,
		_ => BinaryOp.Add,
	};
}

function writable(this p: Spirv, target: ShaderExpr): boolean {
	const root = rootOf(target);
	const m = p.module;
	if (root.kind == ExprKind.Io && m.ios[root.index].direction == IoDirection.In) {
		p.fail("a write to input io '" + m.ios[root.index].name + "'");
		return false;
	}
	if (root.kind == ExprKind.BlockMember) {
		p.fail("a write to uniform block '" + m.resources[root.index].name + "'");
		return false;
	}
	if (root.kind == ExprKind.Resource && m.resources[root.index].access == Access.Read) {
		p.fail("a write to read-only storage buffer '" + m.resources[root.index].name + "'");
		return false;
	}
	return true;
}

function swizzleAssign(this p: Spirv, s: ShaderStmt): void {
	const target = s.target;
	const base = target.operands[0];
	if (s.assign == AssignOp.Increment || s.assign == AssignOp.Decrement) {
		p.fail("an increment of a swizzle");
		return;
	}
	if (!p.isPlace(base)) {
		p.fail("a write to a " + base.kind.toString() + ", which is no variable");
		return;
	}
	if (!p.writable(base)) { return; }
	const rhs = p.value(s.expr);
	const place = p.pointer(base);
	const vector = p.typeId(base.type);
	const old = p.typed(Op.Load, vector, [place.id]);
	let part = rhs;
	if (s.assign != AssignOp.Set) {
		const current = p.typed(Op.VectorShuffle, p.typeId(target.type),
			[old, old].concat(target.components));
		part = p.arithmetic(assignBinary(s.assign), target.type, target.type, current,
			s.expr.type, rhs);
	}
	let picks: int32[] = [];
	for (let c: int32 = 0; c < base.type.rows; c++) {
		const k = target.components.findIndex((x) => x == c) as int32;
		picks.push(k < 0 ? c : base.type.rows + k);
	}
	p.emit(Op.Store, [place.id, p.typed(Op.VectorShuffle, vector, [old, part].concat(picks))]);
}

function assign(this p: Spirv, s: ShaderStmt): void {
	const target = s.target;
	if (target.kind == ExprKind.Swizzle && target.components.length > 1) {
		p.swizzleAssign(s);
		return;
	}
	if (!p.isPlace(target)) {
		p.fail("a write to a " + target.kind.toString() + ", which is no variable");
		return;
	}
	if (!p.writable(target)) { return; }
	const place = p.pointer(target);
	p.emit(Op.Store, [place.id, p.assigned(s, place.id)]);
}

function assigned(this p: Spirv, s: ShaderStmt, place: int32): int32 {
	const t = s.target.type;
	const op = assignBinary(s.assign);
	return match (s.assign) {
		AssignOp.Set => p.value(s.expr),
		AssignOp.Increment | AssignOp.Decrement => {
			const old = p.typed(Op.Load, p.typeId(t), [place]);
			const one = p.splat(t, p.scalarConstant(t.scalar, 1.0));
			return p.arithmetic(op, t, t, old, t, one);
		},
		_ => {
			const rhs = p.value(s.expr);
			const old = p.typed(Op.Load, p.typeId(t), [place]);
			return p.arithmetic(op, t, t, old, s.expr.type, rhs);
		},
	};
}

function stmts(this p: Spirv, list: ShaderStmt[]): void {
	for (const s of list) {
		if (p.terminated || p.error != "") { return; }
		p.stmt(s);
	}
}

function ifStmt(this p: Spirv, s: ShaderStmt): void {
	const c = p.value(s.expr);
	const merge = p.fresh();
	const yes = p.fresh();
	const otherwise = s.otherwise.length > 0;
	const no = otherwise ? p.fresh() : merge;
	p.emit(Op.SelectionMerge, [merge, 0]);
	p.emit(Op.BranchConditional, [c, yes, no]);
	p.label(yes);
	p.stmts(s.body);
	if (!p.terminated) { p.branch(merge); }
	if (otherwise) {
		p.label(no);
		p.stmts(s.otherwise);
		if (!p.terminated) { p.branch(merge); }
	}
	p.label(merge);
}

function loop(
	this p: Spirv,
	condition: ShaderExpr,
	body: ShaderStmt[],
	update: ShaderStmt[],
): void {
	const header = p.fresh();
	const start = p.fresh();
	const next = p.fresh();
	const merge = p.fresh();
	p.branch(header);
	p.label(header);
	p.emit(Op.LoopMerge, [merge, next, 0]);
	p.branch(start);
	p.label(start);
	if (!isNone(condition)) {
		const c = p.value(condition);
		const stay = p.fresh();
		const leave = p.fresh();
		p.emit(Op.SelectionMerge, [stay, 0]);
		p.emit(Op.BranchConditional, [c, stay, leave]);
		p.label(leave);
		p.branch(merge);
		p.label(stay);
	}
	p.breaks.push(merge);
	p.continues.push(next);
	p.stmts(body);
	if (!p.terminated) { p.branch(next); }
	p.breaks.pop();
	p.continues.pop();
	p.label(next);
	p.stmts(update);
	if (!p.terminated) { p.branch(header); }
	p.label(merge);
}

function switchStmt(this p: Spirv, s: ShaderStmt): void {
	const selector = p.value(s.expr);
	const merge = p.fresh();
	const labels = s.cases.map((): int32 => p.fresh());
	const fallback = s.cases.findIndex((k) => k.isDefault);
	let targets: int32[] = [selector, fallback < 0 ? merge : labels[fallback]];
	for (let i: int32 = 0; i < s.cases.length; i++) {
		for (const l of s.cases[i].labels) {
			if (l.kind != ExprKind.Literal) {
				p.fail("a switch case label that is no literal");
				return;
			}
			targets.push(wordOf(l.value));
			targets.push(labels[i]);
		}
	}
	p.emit(Op.SelectionMerge, [merge, 0]);
	p.emit(Op.Switch, targets);
	p.terminated = true;
	p.breaks.push(merge);
	for (let i: int32 = 0; i < s.cases.length; i++) {
		p.label(labels[i]);
		p.stmts(s.cases[i].body);
		if (!p.terminated) { p.branch(merge); }
	}
	p.breaks.pop();
	p.label(merge);
}

function jump(this p: Spirv, targets: int32[], what: string): void {
	if (targets.length == 0) {
		p.fail("a " + what + " outside a loop");
		return;
	}
	p.branch(targets[targets.length - 1]);
}

function stmt(this p: Spirv, s: ShaderStmt): void {
	match (s.kind) {
		StmtKind.Block => { p.stmts(s.body); },
		StmtKind.Let => {
			const local = p.fn.locals[s.local];
			const bracketed = isUniformLoad(s.expr);
			if (bracketed) { p.workgroupBarrier(); }
			const init = isNone(s.expr) ?
				p.nullConstant(p.typeId(local.type)) : p.value(s.expr);
			p.emit(Op.Store, [p.localVars[s.local], init]);
			if (bracketed) { p.workgroupBarrier(); }
		},
		StmtKind.Assign => { p.assign(s); },
		StmtKind.Call => {
			const _discarded = p.value(s.expr);
		},
		StmtKind.If => { p.ifStmt(s); },
		StmtKind.FeatureIf => {
			p.fail("a feature branch is still undecided: specialize the module first");
		},
		StmtKind.While => { p.loop(s.expr, s.body, []); },
		StmtKind.For => {
			p.stmts(s.init);
			p.loop(s.expr, s.body, s.update);
		},
		StmtKind.Switch => { p.switchStmt(s); },
		StmtKind.Break => { p.jump(p.breaks, "break"); },
		StmtKind.Continue => { p.jump(p.continues, "continue"); },
		StmtKind.Return => {
			if (isNone(s.expr)) {
				p.emit(Op.Return, []);
			} else {
				const result = p.value(s.expr);
				p.emit(Op.ReturnValue, [result]);
			}
			p.terminated = true;
		},
		StmtKind.Discard => {
			p.emit(Op.Kill, []);
			p.terminated = true;
		},
	}
}

function laidOut(this p: Spirv, index: int32, rule: int32, layout: StructLayout): void {
	const held = p.structRules[index];
	if (held != 0 && held != rule) {
		p.fail("struct '" + p.module.structs[index].name + "' is laid out as both std140 " +
			"and std430");
		return;
	}
	p.structRules[index] = rule;
	p.structOffsets[index] = layout.offsets;
	p.structSizes[index] = layout.size;
}

function layouts(this p: Spirv, reads: Reads): void {
	const m = p.module;
	for (const index of reads.resources) {
		const r = m.resources[index];
		if (r.kind == ResourceKind.UniformBlock) {
			const layout = uniformBlockLayout(m, index);
			if (!layout.ok) {
				p.fail(layout.error);
				return;
			}
			p.laidOut(r.type.structIndex, STD140, layout.value);
		}
		if (r.kind == ResourceKind.StorageBuffer) {
			const layout = storageElementLayout(m, index);
			if (!layout.ok) {
				p.fail(layout.error);
				return;
			}
			const element = r.type.element[0].structIndex;
			for (const f of m.structs[element].members) {
				if (f.type.kind == ShaderTypeKind.Struct || f.type.kind == ShaderTypeKind.Array) {
					p.fail("storage buffer '" + r.name + "': member '" + f.name + "' is a " +
						f.type.kind.toString() + "; a struct or array in a storage element is " +
						"not printed yet");
					return;
				}
			}
			p.laidOut(element, STD430, layout.value);
		}
	}
}

function builtinWord(b: Builtin, stage: ShaderStage): int32 {
	return match (b) {
		Builtin.None => -1,
		Builtin.VertexIndex => 42,
		Builtin.InstanceIndex => 43,
		Builtin.Position => stage == ShaderStage.Fragment ? 15 : 0,
		Builtin.FrontFacing => 17,
		Builtin.FragDepth => 22,
		Builtin.LocalInvocationId => 27,
		Builtin.LocalInvocationIndex => 29,
		Builtin.GlobalInvocationId => 28,
		Builtin.WorkgroupId => 26,
		Builtin.NumWorkgroups => 24,
		Builtin.SampleIndex => 18,
		Builtin.SampleMask => 20,
		Builtin.PrimitiveIndex => 7,
	};
}

function typeText(t: ShaderType): string {
	const s = match (t.scalar) {
		ScalarKind.F32 => "f32",
		ScalarKind.I32 => "i32",
		ScalarKind.U32 => "u32",
		ScalarKind.Bool => "bool",
	};
	if (t.kind == ShaderTypeKind.Scalar) { return s; }
	if (t.kind == ShaderTypeKind.Vector) { return "vec" + String(t.rows) + "<" + s + ">"; }
	return t.kind.toString();
}

function decorateBuiltin(this p: Spirv, io: ShaderIo, id: int32): void {
	p.decorate(id, Decoration.BuiltIn, [builtinWord(io.builtin, io.stage)]);
	if (io.builtin == Builtin.SampleIndex) { p.need(Capability.SampleRateShading); }
	if (io.builtin == Builtin.PrimitiveIndex) { p.need(Capability.Geometry); }
	if (io.builtin == Builtin.FragDepth) { p.depthReplacing = true; }
	const integral = isNumeric(io.type) && io.type.scalar != ScalarKind.F32;
	if (io.direction == IoDirection.In && io.stage == ShaderStage.Fragment && integral) {
		p.decorate(id, Decoration.Flat, []);
	}
}

function decorateVarying(this p: Spirv, io: ShaderIo, id: int32): void {
	if (io.interpolation == Interpolation.Flat) { p.decorate(id, Decoration.Flat, []); }
	if (io.interpolation == Interpolation.Linear) { p.decorate(id, Decoration.NoPerspective, []); }
	if (io.sampling == Sampling.Centroid) { p.decorate(id, Decoration.Centroid, []); }
	if (io.sampling == Sampling.Sample) {
		p.decorate(id, Decoration.Sample, []);
		p.need(Capability.SampleRateShading);
	}
}

function declareIos(this p: Spirv): int32[] {
	const m = p.module;
	let interfaces: int32[] = [];
	let ordinals = [0, 0];
	for (let i: int32 = 0; i < m.ios.length; i++) {
		const io = m.ios[i];
		if (io.stage != p.stage) { continue; }
		const input = io.direction == IoDirection.In;
		if (io.builtin != Builtin.None && !sameShaderType(io.type, builtinType(io.builtin))) {
			p.fail("io '" + io.name + "' is " + typeText(io.type) + "; BuiltIn " +
				io.builtin.toString() + " is " + typeText(builtinType(io.builtin)));
			return interfaces;
		}
		const type = io.builtin == Builtin.SampleMask ?
			p.arrayTypeId(p.scalarTypeId(ScalarKind.U32), 1, 0) : p.typeId(io.type);
		const id = p.fresh();
		p.variable(p.globals, id, input ? StorageClass.Input : StorageClass.Output, type, false);
		p.name(id, io.name);
		p.ioVars[i] = id;
		interfaces.push(id);
		if (turnsRead(io)) {
			p.rawPosition = id;
			p.ioVars[i] = p.fresh();
			p.variable(p.globals, p.ioVars[i], StorageClass.Private, type, false);
			p.name(p.ioVars[i], io.name + "Upright");
		}
		if (io.builtin != Builtin.None) {
			p.decorateBuiltin(io, id);
			continue;
		}
		const side = input ? 0 : 1;
		p.decorate(id, Decoration.Location, [ioLocation(io, ordinals[side])]);
		ordinals[side] += 1;
		const varying = io.stage == ShaderStage.Vertex && !input ||
			io.stage == ShaderStage.Fragment && input;
		if (varying) { p.decorateVarying(io, id); }
	}
	return interfaces;
}

function declareResource(this p: Spirv, index: int32, slot: BindingSlot): void {
	const r = p.module.resources[index];
	let type = 0;
	let storage = StorageClass.UniformConstant;
	match (r.kind) {
		ResourceKind.UniformBlock => {
			type = p.typeId(r.type);
			storage = StorageClass.Uniform;
			const key = "B" + String(type);
			if (p.cached(key) == 0) {
				p.remember(key, type);
				p.decorate(type, Decoration.Block, []);
			}
		},
		ResourceKind.StorageBuffer => {
			const array = p.typeId(r.type);
			const key = "w" + String(array);
			const made = p.cached(key) == 0;
			type = p.declared(key, Op.TypeStruct, [array]);
			if (made) {
				p.decorate(type, Decoration.Block, []);
				p.memberDecorate(type, 0, Decoration.Offset, [0]);
			}
			storage = StorageClass.StorageBuffer;
		},
		ResourceKind.Texture | ResourceKind.Sampler | ResourceKind.StorageTexture => {
			type = p.typeId(r.type);
		},
	}
	const id = p.fresh();
	p.variable(p.globals, id, storage, type, false);
	p.name(id, r.name);
	p.decorate(id, Decoration.DescriptorSet, [slot.group]);
	p.decorate(id, Decoration.Binding, [slot.binding]);
	if (r.kind == ResourceKind.StorageBuffer && r.access == Access.Read) {
		p.decorate(id, Decoration.NonWritable, []);
	}
	if (r.kind == ResourceKind.StorageTexture && r.type.access == Access.Write) {
		p.decorate(id, Decoration.NonReadable, []);
	}
	if (r.kind == ResourceKind.StorageTexture && r.type.access == Access.Read) {
		p.decorate(id, Decoration.NonWritable, []);
	}
	p.resourceVars[index] = id;
}

function declareWorkgroups(this p: Spirv, reads: Reads): void {
	for (const w of reads.workgroups) {
		const v = p.module.workgroups[w];
		const id = p.fresh();
		p.variable(p.globals, id, StorageClass.Workgroup, p.workgroupTypeId(v.type), false);
		p.name(id, v.name);
		p.workgroupVars[w] = id;
	}
}

function declarePrivates(this p: Spirv, reads: Reads): void {
	for (const index of reads.privates) {
		const v = p.module.privates[index];
		const type = p.typeId(v.type);
		const id = p.fresh();
		p.variable(p.globals, id, StorageClass.Private, type, true);
		p.name(id, v.name);
		p.privateVars[index] = id;
	}
}

class EntryWords extends Spirv {
	value(e: ShaderExpr): int32 { return this.valueOf(e); }
}

function isHandle(t: ShaderType): boolean {
	return t.kind == ShaderTypeKind.Texture || t.kind == ShaderTypeKind.Sampler ||
		t.kind == ShaderTypeKind.StorageTexture;
}

function emitFunction(this p: Spirv, index: int32): void {
	const f = p.module.functions[index];
	p.fn = f;
	p.body = [];
	p.vars = [];
	p.breaks = [];
	p.continues = [];
	p.terminated = false;
	for (const x of f.params.concat(f.locals)) {
		if (isHandle(x.type)) {
			p.fail("function '" + f.name + "': '" + x.name + "' holds a texture or sampler, " +
				"which is not printed yet");
			return;
		}
	}
	const result = p.typeId(f.result);
	const paramTypes = f.params.map((x) => p.typeId(x.type));
	const id = p.functionIds[index];
	let head: int32[] = [];
	inst(head, Op.Function, [result, id, 0, p.functionTypeId(result, paramTypes)]);
	let params: int32[] = [];
	for (const type of paramTypes) {
		const param = p.fresh();
		params.push(param);
		inst(head, Op.FunctionParameter, [type, param]);
	}
	const first = p.fresh();
	inst(head, Op.Label, [first]);
	p.block = first;
	p.localVars = f.locals.map((x) => p.localVariable(x.type));
	p.paramVars = f.params.map((x) => p.localVariable(x.type));
	p.name(id, f.name);
	for (let i: int32 = 0; i < f.params.length; i++) {
		p.name(p.paramVars[i], f.params[i].name);
		p.emit(Op.Store, [p.paramVars[i], params[i]]);
	}
	for (let i: int32 = 0; i < f.locals.length; i++) { p.name(p.localVars[i], f.locals[i].name); }
	p.stmts(f.body);
	if (!p.terminated) {
		if (f.result.kind == ShaderTypeKind.Void) {
			p.emit(Op.Return, []);
		} else {
			p.emit(Op.ReturnValue, [p.nullConstant(result)]);
		}
	}
	inst(p.body, Op.FunctionEnd, []);
	for (const w of head.concat(p.vars).concat(p.body)) { p.functionWords.push(w); }
}

function emitMain(this p: Spirv, e: ShaderEntry): void {
	const position = p.module.ios.findIndex((io) =>
		io.stage == e.stage && io.builtin == Builtin.Position) as int32;
	p.main = p.functionIds[e.functionIndex];
	if (position < 0 || p.ioVars[position] == 0) { return; }
	p.body = [];
	p.vars = [];
	p.terminated = false;
	p.main = p.fresh();
	const none = p.typeId(p.module.functions[e.functionIndex].result);
	const vec4 = p.vectorTypeId(ScalarKind.F32, 4);
	let head: int32[] = [];
	inst(head, Op.Function, [none, p.main, 0, p.functionTypeId(none, [])]);
	const first = p.fresh();
	inst(head, Op.Label, [first]);
	p.block = first;
	const store = p.ioVars[position];
	if (p.rawPosition != 0) {
		const raw = p.typed(Op.Load, vec4, [p.rawPosition]);
		p.emit(Op.Store, [store, p.turnedPosition(raw, true)]);
	}
	p.typed(Op.FunctionCall, none, [p.functionIds[e.functionIndex]]);
	if (p.rawPosition == 0) {
		const upright = p.typed(Op.Load, vec4, [store]);
		p.emit(Op.Store, [store, p.turnedPosition(upright, false)]);
	}
	p.emit(Op.Return, []);
	inst(p.body, Op.FunctionEnd, []);
	for (const w of head.concat(p.body)) { p.functionWords.push(w); }
}

function executionModel(stage: ShaderStage): int32 {
	return match (stage) {
		ShaderStage.Vertex => 0,
		ShaderStage.Fragment => 4,
		ShaderStage.Compute => 5,
	};
}

function assembled(this p: Spirv, e: ShaderEntry, interfaces: int32[]): uint32[] {
	let words: int32[] = [119734787, 66304, 0, p.bound, 0];
	inst(words, Op.Capability, [Capability.Shader as int32]);
	for (const c of p.capabilities) { inst(words, Op.Capability, [c as int32]); }
	inst(words, Op.ExtInstImport, [p.glsl].concat(stringWords("GLSL.std.450")));
	inst(words, Op.MemoryModel, [0, 1]);
	const entry = p.main;
	inst(words, Op.EntryPoint, [executionModel(e.stage), entry].concat(stringWords("main"))
		.concat(interfaces));
	if (e.stage == ShaderStage.Fragment) {
		inst(words, Op.ExecutionMode, [entry, 7]);
		if (p.depthReplacing) { inst(words, Op.ExecutionMode, [entry, 12]); }
	}
	if (e.stage == ShaderStage.Compute) {
		inst(words, Op.ExecutionMode, [entry, 17].concat(e.workgroupSize));
	}
	for (const section of [p.names, p.annotations, p.globals, p.functionWords]) {
		for (const w of section) { words.push(w); }
	}
	return words.map((w) => uint32Bits(w));
}

export function printSpirv(source: ShaderModule, entry: int32, bindings: BindingSlot[]):
	Result<uint32[], string> {
	const demoted = demotedDiscards(source, entry);
	if (!demoted.ok) { return Result.err("printSpirv: " + demoted.error); }
	const m = demoted.value;
	const printable = printableEntry(m, entry);
	if (!printable.ok) { return Result.err("printSpirv: " + printable.error); }
	const reads = printable.value;
	for (const index of reads.resources) {
		if (!bindings.some((s) => s.resource == index)) {
			return Result.err("printSpirv: resource '" + m.resources[index].name +
				"' has no binding slot");
		}
	}
	const e = m.entries[entry];
	let p = new EntryWords();
	p.over(m, e.stage);
	p.layouts(reads);
	const interfaces = p.declareIos();
	for (const index of reads.resources) {
		p.declareResource(index, bindings.filter((s) => s.resource == index)[0]);
	}
	p.declareWorkgroups(reads);
	p.declarePrivates(reads);
	let functions = reads.functions.map((i) => i);
	if (!functions.includes(e.functionIndex)) { functions.push(e.functionIndex); }
	for (const i of functions) { p.functionIds[i] = p.fresh(); }
	for (const i of functions) {
		if (p.error == "") { p.emitFunction(i); }
	}
	if (p.error == "") { p.emitMain(e); }
	if (p.error != "") { return Result.err(p.error); }
	return Result.ok(p.assembled(e, interfaces));
}
