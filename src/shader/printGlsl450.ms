import {
	Access,
	AssignOp,
	BinaryOp,
	Builtin,
	ConditionKind,
	DeclarationKind,
	ExprKind,
	FeatureCondition,
	Intrinsic,
	IoDirection,
	ResourceKind,
	SamplerType,
	SampleType,
	ScalarKind,
	ShaderDeclaration,
	ShaderEntry,
	ShaderExpr,
	ShaderField,
	ShaderIo,
	ShaderModule,
	ShaderResource,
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
	sameShaderType,
	sampleBase,
	texelScalar,
} from "./ir";
import { splitResults } from "./irWalk";
import {
	binaryOperator,
	exchangeSlot,
	glslAccessWord,
	glslAtomicName,
	glslBitcast,
	glslBits,
	glslFunctions,
	glslImageFormat,
	glslInterpolation,
	glslKeywords,
	glslMathName,
	glslSampling,
	glslSplitTypes,
	repeatedBitsOperand,
	scalarName,
	splitHelperName,
	splitMember,
	splitStructName,
	vectorPrefix,
} from "./spelling";
import {
	Names,
	fieldNames,
	nameConstant,
	nameFunction,
	nameLocal,
	nameParam,
	nameStruct,
	suffixed,
} from "./names";
import { assignOperator } from "./print/shaderPrinter";

function glslReservedWords(): string[] {
	let words = glslKeywords().concat(glslFunctions());
	for (const word of ["sampler", "sampler3DRect", "subpassLoad"]) { words.push(word); }
	for (const prefix of ["h", "f"]) {
		for (let n = 2; n <= 4; n++) { words.push(prefix + "vec" + String(n)); }
	}
	for (const prefix of ["", "b", "i", "u", "d"]) {
		for (let n = 2; n <= 4; n++) { words.push(prefix + "vec" + String(n)); }
	}
	for (const prefix of ["", "d"]) {
		for (let n = 2; n <= 4; n++) {
			words.push(prefix + "mat" + String(n));
			for (let m = 2; m <= 4; m++) {
				words.push(prefix + "mat" + String(n) + "x" + String(m));
			}
		}
	}
	const shapes = [
		"1D", "2D", "3D", "Cube", "2DRect", "1DArray", "2DArray", "CubeArray", "Buffer", "2DMS",
		"2DMSArray",
	];
	for (const prefix of ["", "i", "u"]) {
		for (const opaque of ["sampler", "texture", "image"]) {
			for (const shape of shapes) { words.push(prefix + opaque + shape); }
		}
		words.push(prefix + "subpassInput");
		words.push(prefix + "subpassInputMS");
	}
	for (const shape of ["", "1D", "2D", "Cube", "2DRect", "1DArray", "2DArray", "CubeArray"]) {
		words.push("sampler" + shape + "Shadow");
	}
	return words;
}

function isNever(c: FeatureCondition): boolean {
	return c.kind == ConditionKind.Any && c.operands.length == 0;
}

function conditionText(c: FeatureCondition): string {
	return match (c.kind) {
		ConditionKind.Always => "",
		ConditionKind.Feature => "defined(" + c.feature + ")",
		ConditionKind.Not => "!" + groupedCondition(c.operands[0]),
		ConditionKind.All => c.operands.map((o) => groupedCondition(o)).join(" && "),
		ConditionKind.Any => c.operands.map((o) => groupedCondition(o)).join(" || "),
	};
}

function groupedCondition(c: FeatureCondition): string {
	const joined = c.kind == ConditionKind.All || c.kind == ConditionKind.Any;
	return joined ? "(" + conditionText(c) + ")" : conditionText(c);
}

function opening(c: FeatureCondition): string {
	if (c.kind == ConditionKind.Feature) { return "#ifdef " + c.feature; }
	if (c.kind == ConditionKind.Not && c.operands[0].kind == ConditionKind.Feature) {
		return "#ifndef " + c.operands[0].feature;
	}
	return "#if " + conditionText(c);
}

function gated(c: FeatureCondition, text: string): string {
	if (isNever(c)) { return ""; }
	if (c.kind == ConditionKind.Always) { return text; }
	return opening(c) + "\n" + text + "#endif\n";
}

class Glsl450 {
	module: ShaderModule = new ShaderModule();
	entry: ShaderEntry = new ShaderEntry();
	ioNames: string[] = [];
	structNames: string[] = [];
	structFields: string[][] = [];
	constantNames: string[] = [];
	functionNames: string[] = [];
	paramNames: string[][] = [];
	localNames: string[][] = [];
	workgroupNames: string[] = [];
	exchangeNames: string[] = ["", ""];
	exchangeMakers: string[] = ["", ""];
	splits: ShaderType[] = [];
	splitStructs: string[] = [];
	splitHelpers: string[] = [];
	fn: int32 = -1;
	samplerless: boolean = false;
}

function broken(message: string): never {
	throw new Error("printGlsl450: " + message);
}

function splitAt(this p: Glsl450, t: ShaderType): int32 {
	const at = p.splits.findIndex((s) => sameShaderType(s, t)) as int32;
	if (at < 0) { broken("no struct is declared for a " + t.kind.toString()); }
	return at;
}

function typeName(this p: Glsl450, t: ShaderType): string {
	return match (t.kind) {
		ShaderTypeKind.Scalar => scalarName(t.scalar),
		ShaderTypeKind.Vector => vectorPrefix(t.scalar) + "vec" + String(t.rows),
		ShaderTypeKind.Matrix => t.columns == t.rows ? "mat" + String(t.columns) :
			"mat" + String(t.columns) + "x" + String(t.rows),
		ShaderTypeKind.Array => p.typeName(t.element[0]) + "[" + String(t.length) + "]",
		ShaderTypeKind.Struct => p.structNames[t.structIndex],
		ShaderTypeKind.Atomic => scalarName(t.scalar),
		ShaderTypeKind.ExchangeResult => p.exchangeNames[exchangeSlot(t.scalar)],
		ShaderTypeKind.ModfResult | ShaderTypeKind.FrexpResult => p.splitStructs[p.splitAt(t)],
		_ => { broken("a " + t.kind.toString() + " is no GLSL value type"); },
	};
}

function isTwoRowMatrix(t: ShaderType): boolean {
	return t.kind == ShaderTypeKind.Matrix && t.rows == 2;
}

function columnName(member: string, column: int32): string {
	return member + "_col" + String(column);
}

function declared(this p: Glsl450, t: ShaderType, name: string): string {
	if (t.kind == ShaderTypeKind.Array) {
		return p.typeName(t.element[0]) + " " + name + "[" + String(t.length) + "]";
	}
	return p.typeName(t) + " " + name;
}

function builtinName(io: ShaderIo): string {
	if (io.direction == IoDirection.Out) {
		if (io.builtin == Builtin.FragDepth) { return "gl_FragDepth"; }
		if (io.builtin != Builtin.Position) {
			broken("@builtin " + io.builtin.toString() + " has no GLSL output");
		}
		return "gl_Position";
	}
	return match (io.builtin) {
		Builtin.VertexIndex => "uint(gl_VertexIndex)",
		Builtin.InstanceIndex => "uint(gl_InstanceIndex)",
		Builtin.Position => "gl_FragCoord",
		Builtin.FrontFacing => "gl_FrontFacing",
		Builtin.PrimitiveIndex => "uint(gl_PrimitiveID)",
		Builtin.GlobalInvocationId => "gl_GlobalInvocationID",
		Builtin.LocalInvocationId => "gl_LocalInvocationID",
		Builtin.LocalInvocationIndex => "gl_LocalInvocationIndex",
		Builtin.WorkgroupId => "gl_WorkGroupID",
		Builtin.NumWorkgroups => "gl_NumWorkGroups",
		_ => { broken("@builtin " + io.builtin.toString() + " has no GLSL input"); },
	};
}

function ioName(this p: Glsl450, index: int32): string {
	const io = p.module.ios[index];
	return io.builtin == Builtin.None ? p.ioNames[index] : builtinName(io);
}

function offsetSuffix(e: ShaderExpr): string {
	return hasOffset(e) ? "Offset" : "";
}

function offsetTail(e: ShaderExpr, args: string[]): string {
	return hasOffset(e) ? ", " + args[sampleBase(e)] : "";
}

// A depth texture's level is an integer, and textureLod takes a float. GLSL puts the offset
// before the bias and after the level and the derivatives.
function explicitTail(e: ShaderExpr, args: string[], from: int32): string {
	const rest = args.slice(from, sampleBase(e)).map((a, i) => {
		const t = e.operands[from + i].type;
		return t.kind == ShaderTypeKind.Scalar && t.scalar != ScalarKind.F32 ?
			"float(" + a + ")" : a;
	}).join(", ");
	if (!hasOffset(e)) { return rest; }
	const offset = args[sampleBase(e)];
	return e.intrinsic == Intrinsic.TextureSampleBias ? offset + ", " + rest : rest + ", " + offset;
}

function combinedSampler(t: ShaderType, args: string[]): string {
	const shape = t.scalar == ScalarKind.U32 ? "usampler2D(" :
		t.scalar == ScalarKind.I32 ? "isampler2D(" :
		t.shape == TextureShape.D3 ? "sampler3D(" :
		t.shape == TextureShape.D1 ? "sampler1D(" :
		isArrayTexture(t) ? "sampler2DArray(" :
		t.shape == TextureShape.Cube || t.shape == TextureShape.DepthCube ? "samplerCube(" :
		"sampler2D(";
	return shape + args[0] + ", " + args[1] + ")";
}

function sampled(e: ShaderExpr, args: string[], name: string): string {
	const texture = e.operands[0].type;
	const layered = isArrayTexture(texture);
	const at = layered ? "vec3(" + args[2] + ", float(" + args[3] + "))" : args[2];
	const call = name + offsetSuffix(e) + "(" + combinedSampler(texture, args) + ", " + at;
	if (e.intrinsic == Intrinsic.TextureSample) { return call + offsetTail(e, args) + ")"; }
	return call + ", " + explicitTail(e, args, layered ? 4 : 3) + ")" +
		(isDepthShape(texture.shape) ? ".x" : "");
}

function imageAt(e: ShaderExpr, args: string[]): string {
	return e.operands[0].type.shape == TextureShape.D2Array ?
		"ivec3(" + args[1] + ", " + args[2] + ")" : args[1];
}

function fetched(this p: Glsl450, e: ShaderExpr, all: string[]): string {
	const args = all.filter((_, i) => e.operands[i].type.kind != ShaderTypeKind.Sampler);
	const texture = e.operands[0].type;
	if (texture.kind == ShaderTypeKind.StorageTexture) {
		if (e.intrinsic == Intrinsic.TextureLoad) {
			return "imageLoad(" + args[0] + ", " + imageAt(e, args) + ")";
		}
		const size = "imageSize(" + args[0] + ")";
		if (e.intrinsic == Intrinsic.TextureNumLayers) { return "uint(" + size + ".z)"; }
		return texture.shape == TextureShape.D2Array ? size + ".xy" : size;
	}
	p.samplerless = true;
	if (e.intrinsic == Intrinsic.TextureNumSamples) { return "textureSamples(" + args[0] + ")"; }
	if (e.intrinsic == Intrinsic.TextureNumLevels) {
		return "uint(textureQueryLevels(" + args[0] + "))";
	}
	if (e.intrinsic == Intrinsic.TextureNumLayers) {
		return "uint(textureSize(" + args[0] + ", 0).z)";
	}
	if (e.intrinsic == Intrinsic.TextureDimensions) {
		return "textureSize(" + args.join(", ") + ")";
	}
	return texture.shape == TextureShape.D2Array ?
		"texelFetch(" + args[0] + ", ivec3(" + args[1] + ", " + args[2] + "), " + args[3] + ")" :
		"texelFetch(" + args[0] + ", " + args[1] + ", " + args[2] + ")";
}

function imageName(t: ShaderType): string {
	return vectorPrefix(texelScalar(t.format)) + match (t.shape) {
		TextureShape.D2Array => "image2DArray",
		TextureShape.D3 => "image3D",
		TextureShape.D2 => "image2D",
		TextureShape.D1 => "image1D",
		_ => { broken("a storage texture of shape " + t.shape.toString()); },
	};
}

function compared(e: ShaderExpr, args: string[]): string {
	const level = e.intrinsic == Intrinsic.TextureSampleCompareLevel;
	const layered = e.operands[0].type.shape == TextureShape.Depth2dArray;
	const coords = args[2] + (layered ? ", float(" + args[3] + ")" : "") + ", " +
		args[sampleBase(e) - 1];
	const pair = "(" + args[0] + ", " + args[1] + ")";
	const suffix = offsetSuffix(e);
	const offset = offsetTail(e, args);
	return match (e.operands[0].type.shape) {
		TextureShape.Depth2dArray => level ? "textureGrad" + suffix + "(sampler2DArrayShadow" +
			pair + ", vec4(" + coords + "), vec2(0.0), vec2(0.0)" + offset + ")" :
			"texture" + suffix + "(sampler2DArrayShadow" + pair + ", vec4(" + coords + ")" +
				offset + ")",
		TextureShape.DepthCube => level ? "textureGrad(samplerCubeShadow" + pair + ", vec4(" +
			coords + "), vec3(0.0), vec3(0.0))" :
			"texture(samplerCubeShadow" + pair + ", vec4(" + coords + "))",
		TextureShape.Depth2d => level ? "textureLod" + suffix + "(sampler2DShadow" + pair +
			", vec3(" + coords + "), 0.0" + offset + ")" :
			"texture" + suffix + "(sampler2DShadow" + pair + ", vec3(" + coords + ")" +
				offset + ")",
		_ => {
			broken("a depth compare of a " + e.operands[0].type.shape.toString() + " texture");
		},
	};
}

function blockMemberText(this p: Glsl450, e: ShaderExpr): string {
	const owner = p.module.structs[p.module.resources[e.index].type.structIndex];
	const name = owner.members[e.member].name;
	if (!isTwoRowMatrix(e.type)) { return name; }
	let columns: string[] = [];
	for (let c: int32 = 0; c < e.type.columns; c++) { columns.push(columnName(name, c)); }
	return p.typeName(e.type) + "(" + columns.join(", ") + ")";
}

function splitField(e: ShaderExpr): boolean {
	const kind = e.operands[0].type.kind;
	return kind == ShaderTypeKind.ModfResult || kind == ShaderTypeKind.FrexpResult;
}

function atomicText(e: ShaderExpr, args: string[]): string {
	const unsigned = e.operands[0].type.scalar == ScalarKind.U32;
	const rest = match (e.intrinsic) {
		Intrinsic.AtomicLoad => unsigned ? "0u" : "0",
		Intrinsic.AtomicSub => "-(" + args[1] + ")",
		Intrinsic.AtomicStore | Intrinsic.AtomicAdd | Intrinsic.AtomicMax | Intrinsic.AtomicMin |
			Intrinsic.AtomicAnd | Intrinsic.AtomicOr | Intrinsic.AtomicXor |
			Intrinsic.AtomicExchange =>
			args.slice(1).join(", "),
		_ => { broken(e.intrinsic.toString() + " is no GLSL atomic expression"); },
	};
	return glslAtomicName(e.intrinsic) + "(" + args[0] + ", " + rest + ")";
}

function integerText(value: float64): string {
	return String(value as int64);
}

function literalText(e: ShaderExpr): string {
	if (e.type.scalar == ScalarKind.Bool) { return e.value != 0.0 ? "true" : "false"; }
	if (e.type.scalar != ScalarKind.F32) { return integerText(e.value); }
	const text = String(e.value);
	return text.indexOf(".") >= 0 || text.indexOf("e") >= 0 ? text : text + ".0";
}

function isIntegerScalar(t: ShaderType): boolean {
	return t.kind == ShaderTypeKind.Scalar &&
		(t.scalar == ScalarKind.I32 || t.scalar == ScalarKind.U32);
}

function value(this p: Glsl450, e: ShaderExpr): string {
	if (e.kind == ExprKind.Binary) {
		const left = e.operands[0];
		const right = e.operands[1];
		if (e.binary == BinaryOp.Mod && !isIntegerScalar(left.type)) {
			const leftText = p.expr(left);
			const rightText = p.expr(right);
			return leftText + " - " + rightText + " * trunc(" + leftText + " / " + rightText +
				")";
		}
		return p.expr(left) + " " + binaryOperator(e.binary) + " " + p.expr(right);
	}
	if (e.kind == ExprKind.Unary) {
		const operand = e.operands[0];
		if (e.unary == UnaryOp.Not && operand.type.kind == ShaderTypeKind.Vector &&
			operand.type.scalar == ScalarKind.Bool) {
			return "not(" + p.expr(operand) + ")";
		}
		const op = e.unary == UnaryOp.Negate ? "-" :
			operand.type.scalar == ScalarKind.Bool ? "!" : "~";
		return op +
			(operand.kind == ExprKind.Unary ? "(" + p.value(operand) + ")" : p.expr(operand));
	}
	if (e.kind == ExprKind.Conditional) {
		return p.expr(e.operands[0]) + " ? " + p.expr(e.operands[1]) + " : " +
			p.expr(e.operands[2]);
	}
	return p.expr(e);
}

function listed(this p: Glsl450, args: ShaderExpr[]): string {
	return "(" + args.map((a) => p.expr(a)).join(", ") + ")";
}

function swizzle(e: ShaderExpr): string {
	const letters = e.rgba ? "rgba" : "xyzw";
	let text = "";
	for (const c of e.components) { text += letters.slice(c, c + 1); }
	return text;
}

function expr(this p: Glsl450, e: ShaderExpr): string {
	const m = p.module;
	return match (e.kind) {
		ExprKind.Literal => literalText(e),
		ExprKind.Unary => e.unary == UnaryOp.Negate && e.operands[0].kind == ExprKind.Literal ?
			"-" + literalText(e.operands[0]) : "(" + p.value(e) + ")",
		ExprKind.Binary | ExprKind.Conditional => "(" + p.value(e) + ")",
		ExprKind.Local => p.localNames[p.fn][e.index],
		ExprKind.Param => p.paramNames[p.fn][e.index],
		ExprKind.Constant => p.constantNames[e.index],
		ExprKind.Io => p.ioName(e.index),
		ExprKind.Resource => m.resources[e.index].name,
		ExprKind.Workgroup => p.workgroupNames[e.index],
		ExprKind.Private => {
			broken("private variable '" + m.privates[e.index].name + "' has no GLSL 450 form");
		},
		ExprKind.BlockMember => p.blockMemberText(e),
		ExprKind.Call => p.functionNames[e.index] + p.listed(e.operands),
		ExprKind.Intrinsic => p.intrinsic(e),
		ExprKind.Construct => p.typeName(e.type) + p.listed(e.operands),
		ExprKind.Convert => e.type.kind == ShaderTypeKind.Scalar &&
			e.type.scalar == ScalarKind.U32 && e.operands[0].kind == ExprKind.Literal ?
			integerText(e.operands[0].value) + "u" :
			p.typeName(e.type) + "(" + p.value(e.operands[0]) + ")",
		ExprKind.Field => splitField(e) ?
			p.expr(e.operands[0]) + "." + splitMember(e.operands[0].type, e.index) :
			e.operands[0].type.kind == ShaderTypeKind.ExchangeResult ?
			p.expr(e.operands[0]) + (e.index == 0 ? ".old_value" : ".exchanged") :
			p.expr(e.operands[0]) + "." + p.structFields[e.operands[0].type.structIndex][e.index],
		ExprKind.Swizzle => p.expr(e.operands[0]) + "." + swizzle(e),
		ExprKind.Index => p.expr(e.operands[0]) + "[" + p.value(e.operands[1]) + "]",
	};
}

function intrinsicName(op: Intrinsic): string {
	return match (op) {
		Intrinsic.Saturate => "clamp",
		Intrinsic.Inverse => "inverse",
		Intrinsic.UpperLeft3x3 => "mat3",
		Intrinsic.Select => "mix",
		Intrinsic.TextureSample => "texture",
		Intrinsic.TextureLoad => "texelFetch",
		Intrinsic.TextureStore => "imageStore",
		Intrinsic.TextureDimensions => "textureSize",
		Intrinsic.TextureNumSamples => "textureSamples",
		Intrinsic.TextureSampleCompare => "texture",
		Intrinsic.TextureSampleCompareLevel | Intrinsic.TextureSampleLevel => "textureLod",
		Intrinsic.TextureSampleBias => "texture",
		Intrinsic.TextureSampleGrad => "textureGrad",
		Intrinsic.WorkgroupBarrier | Intrinsic.StorageBarrier => "barrier",
		Intrinsic.AtomicLoad | Intrinsic.AtomicStore | Intrinsic.AtomicAdd | Intrinsic.AtomicSub |
			Intrinsic.AtomicMax | Intrinsic.AtomicMin | Intrinsic.AtomicAnd | Intrinsic.AtomicOr |
			Intrinsic.AtomicXor | Intrinsic.AtomicExchange |
			Intrinsic.AtomicCompareExchangeWeak => glslAtomicName(op),
		_ => glslMathName(op),
	};
}

function callsFunction(e: ShaderExpr): boolean {
	return e.kind == ExprKind.Call || e.operands.some((o) => callsFunction(o));
}

function bitsText(this p: Glsl450, e: ShaderExpr, args: string[]): string {
	const at = repeatedBitsOperand(e.intrinsic);
	if (at >= 0 && callsFunction(e.operands[at])) {
		broken(e.intrinsic.toString() +
			" prints its offset twice, and the offset calls a function");
	}
	return glslBits(e.intrinsic, args, p.typeName(e.type), e.type.scalar == ScalarKind.U32);
}

function intrinsic(this p: Glsl450, e: ShaderExpr): string {
	const args = e.operands.map((a) => p.expr(a));
	const all = "(" + args.join(", ") + ")";
	return match (e.intrinsic) {
		Intrinsic.CountOneBits | Intrinsic.FirstLeadingBit | Intrinsic.FirstTrailingBit |
			Intrinsic.CountLeadingZeros | Intrinsic.CountTrailingZeros | Intrinsic.ExtractBits |
			Intrinsic.InsertBits => p.bitsText(e, args),
		Intrinsic.Bitcast => glslBitcast(e.operands[0].type.scalar, e.type.scalar,
			p.typeName(e.type), args[0]),
		Intrinsic.Saturate => "clamp(" + args[0] + ", 0.0, 1.0)",
		Intrinsic.Modf | Intrinsic.Frexp => p.splitHelpers[p.splitAt(e.type)] + all,
		Intrinsic.Select => e.operands[2].type.kind == ShaderTypeKind.Vector ? "mix" + all :
			"(" + args[2] + " ? " + args[1] + " : " + args[0] + ")",
		Intrinsic.TextureDimensions | Intrinsic.TextureLoad | Intrinsic.TextureNumSamples |
			Intrinsic.TextureNumLevels | Intrinsic.TextureNumLayers => p.fetched(e, args),
		Intrinsic.TextureStore => "imageStore(" + args[0] + ", " + imageAt(e, args) + ", " +
			args[args.length - 1] + ")",
		Intrinsic.TextureSampleCompare | Intrinsic.TextureSampleCompareLevel => compared(e, args),
		Intrinsic.TextureSample | Intrinsic.TextureSampleLevel | Intrinsic.TextureSampleBias |
			Intrinsic.TextureSampleGrad => sampled(e, args, intrinsicName(e.intrinsic)),
		// A compute barrier() carries workgroup-memory semantics, while the OpMemoryBarrier
		// of memoryBarrierShared() is refused by a WGSL reader (measured).
		Intrinsic.WorkgroupBarrier => "barrier()",
		Intrinsic.StorageBarrier => "memoryBarrierBuffer(); barrier()",
		Intrinsic.TextureBarrier => "memoryBarrierImage(); barrier()",
		Intrinsic.WorkgroupUniformLoad => args[0],
		Intrinsic.ArrayLength => e.type.scalar == ScalarKind.I32 ? args[0] + ".length()" :
			p.typeName(e.type) + "(" + args[0] + ".length())",
		Intrinsic.AtomicCompareExchangeWeak => {
			broken("AtomicCompareExchangeWeak outside a local's initializer or a statement of " +
				"its own: atomicCompSwap returns only the old value");
		},
		_ => isAtomic(e.intrinsic) ? atomicText(e, args) : intrinsicName(e.intrinsic) + all,
	};
}

function exchangeLet(this p: Glsl450, s: ShaderStmt, indent: string): string {
	const name = p.localNames[p.fn][s.local];
	const slot = exchangeSlot(s.expr.operands[0].type.scalar);
	const args = s.expr.operands.map((a) => p.expr(a));
	return indent + p.exchangeNames[slot] + " " + name + " = " + p.exchangeNames[slot] + "(" +
		p.value(s.expr.operands[1]) + ", false);\n" + indent + name + " = " +
		p.exchangeMakers[slot] + "(" + name + ".old_value, atomicCompSwap(" + args[0] + ", " +
		name + ".old_value, " + args[2] + "));\n";
}

function simple(this p: Glsl450, s: ShaderStmt): string {
	if (s.kind == StmtKind.Let) {
		const local = p.module.functions[p.fn].locals[s.local];
		return p.typeName(local.type) + " " + p.localNames[p.fn][s.local] + " = " +
			p.value(s.expr);
	}
	if (s.kind == StmtKind.Call) { return p.expr(s.expr); }
	const target = p.expr(s.target);
	if (s.assign == AssignOp.Increment || s.assign == AssignOp.Decrement) {
		return target + assignOperator(s.assign);
	}
	return target + " " + assignOperator(s.assign) + " " +
		(s.target.kind == ExprKind.Io ? p.expr(s.expr) : p.value(s.expr));
}

function statements(this p: Glsl450, list: ShaderStmt[], indent: string): string {
	return list.map((s) => p.stmt(s, indent)).join("");
}

function branches(this p: Glsl450, s: ShaderStmt, indent: string): string {
	const inner = indent + "    ";
	const out = "if (" + p.value(s.expr) + ") {\n" + p.statements(s.body, inner) + indent + "}";
	const other = s.otherwise;
	if (other.length == 0) { return out; }
	if (other.length == 1 && other[0].kind == StmtKind.If) {
		return out + " else " + p.branches(other[0], indent);
	}
	const list = other.length == 1 && other[0].kind == StmtKind.Block ? other[0].body : other;
	return out + " else {\n" + p.statements(list, inner) + indent + "}";
}

function caseText(this p: Glsl450, labels: string[], body: ShaderStmt[], indent: string): string {
	const inner = indent + "    ";
	let text = indent + labels.join(" ") + " {\n" + p.statements(body, inner);
	const last = body.length > 0 ? body[body.length - 1].kind : StmtKind.Block;
	if (last != StmtKind.Return && last != StmtKind.Continue) { text += inner + "break;\n"; }
	return text + indent + "}\n";
}

function switchText(this p: Glsl450, s: ShaderStmt, indent: string): string {
	let text = indent + "switch (" + p.value(s.expr) + ") {\n";
	for (const arm of s.cases) {
		let labels: string[] = arm.isDefault ? ["default:"] : [];
		for (const label of arm.labels) { labels.push("case " + p.value(label) + ":"); }
		text += p.caseText(labels, arm.body, indent + "    ");
	}
	return text + indent + "}\n";
}

function outputName(this p: Glsl450): string {
	for (let i = 0; i < p.module.ios.length; i++) {
		const io = p.module.ios[i];
		if (io.stage == p.entry.stage && io.direction == IoDirection.Out) { return p.ioName(i); }
	}
	broken("the entry returns a value and has no output");
}

function stmt(this p: Glsl450, s: ShaderStmt, indent: string): string {
	const inner = indent + "    ";
	const exchange = s.expr.kind == ExprKind.Intrinsic &&
		s.expr.intrinsic == Intrinsic.AtomicCompareExchangeWeak;
	if (s.kind == StmtKind.Let && isUniformLoad(s.expr)) {
		return indent + "barrier();\n" + indent + p.simple(s) + ";\n" + indent + "barrier();\n";
	}
	if (exchange && s.kind == StmtKind.Let) { return p.exchangeLet(s, indent); }
	if (exchange && s.kind == StmtKind.Call) {
		return indent + atomicText(s.expr, s.expr.operands.map((a) => p.expr(a))) + ";\n";
	}
	return match (s.kind) {
		StmtKind.Block => indent + "{\n" + p.statements(s.body, inner) + indent + "}\n",
		StmtKind.FeatureIf => opening(s.condition) + "\n" + p.statements(s.body, indent) +
			(s.otherwise.length > 0 ? "#else\n" + p.statements(s.otherwise, indent) : "") +
			"#endif\n",
		StmtKind.If => indent + p.branches(s, indent) + "\n",
		StmtKind.While => indent + "while (" + p.value(s.expr) + ") {\n" +
			p.statements(s.body, inner) + indent + "}\n",
		StmtKind.For => indent + "for (" + p.simple(s.init[0]) + "; " + p.value(s.expr) + "; " +
			p.simple(s.update[0]) + ") {\n" + p.statements(s.body, inner) + indent + "}\n",
		StmtKind.Switch => p.switchText(s, indent),
		StmtKind.Break => indent + "break;\n",
		StmtKind.Continue => indent + "continue;\n",
		StmtKind.Discard => indent + "discard;\n",
		StmtKind.Return => p.fn != p.entry.functionIndex ?
			indent + "return " + p.value(s.expr) + ";\n" :
			s.expr.type.kind == ShaderTypeKind.Void ? indent + "return;\n" :
			indent + p.outputName() + " = " + p.value(s.expr) + ";\n" + indent + "return;\n",
		StmtKind.Let | StmtKind.Assign | StmtKind.Call => indent + p.simple(s) + ";\n",
	};
}

function sampleTypeName(t: SampleType): string {
	return match (t) {
		SampleType.Float => "float",
		SampleType.UnfilterableFloat => "unfilterable_float",
		SampleType.Depth => "depth",
		SampleType.Sint => "sint",
		SampleType.Uint => "uint",
	};
}

function samplerTypeName(t: SamplerType): string {
	return match (t) {
		SamplerType.Filtering => "filtering",
		SamplerType.NonFiltering => "nonfiltering",
		SamplerType.Comparison => "comparison",
	};
}

function formatName(f: TexelFormat): string {
	if (f == TexelFormat.Bgra8unorm) { broken("bgra8unorm has no GLSL image format"); }
	return glslImageFormat(f);
}

function sampleTag(r: ShaderResource): string {
	return r.sampleType == SampleType.Float ? "" : "@image_sample_type " + r.name + " " +
		sampleTypeName(r.sampleType) + "\n";
}

function blockMemberDeclarations(this p: Glsl450, f: ShaderField): string {
	if (!isTwoRowMatrix(f.type)) { return "    " + p.declared(f.type, f.name) + ";\n"; }
	let text = "";
	for (let c: int32 = 0; c < f.type.columns; c++) {
		text += "    vec2 " + columnName(f.name, c) + ";\n";
	}
	return text;
}

function resourceText(this p: Glsl450, r: ShaderResource): string {
	const at = "layout(binding=" + String(r.binding) + ")";
	const slot = at + " uniform ";
	return match (r.kind) {
		ResourceKind.UniformBlock => slot + r.name + " {\n" +
			p.module.structs[r.type.structIndex].members.map((f) =>
				p.blockMemberDeclarations(f)).join("") + "};\n",
		ResourceKind.Texture => match (r.type.shape) {
			TextureShape.D2Array => sampleTag(r) + slot + vectorPrefix(r.type.scalar) +
				"texture2DArray " + r.name + ";\n",
			TextureShape.Cube => sampleTag(r) + slot + "textureCube " + r.name + ";\n",
			TextureShape.Depth2dArray | TextureShape.DepthCube =>
				"@image_sample_type " + r.name + " depth\n" + slot + (r.type.shape ==
					TextureShape.DepthCube ? "textureCube " : "texture2DArray ") + r.name + ";\n",
			TextureShape.D3 => sampleTag(r) + slot + vectorPrefix(r.type.scalar) + "texture3D " +
				r.name + ";\n",
			TextureShape.D1 => sampleTag(r) + slot + "texture1D " + r.name + ";\n",
			TextureShape.Multisampled2d => sampleTag(r) + slot + "texture2DMS " + r.name + ";\n",
			TextureShape.D2 | TextureShape.Depth2d => sampleTag(r) + slot +
				vectorPrefix(r.type.scalar) + "texture2D " + r.name + ";\n",
			_ => { broken(r.name + " is a " + r.type.shape.toString() + " texture, no GLSL 450"); },
		},
		ResourceKind.Sampler => (r.samplerType == SamplerType.Filtering ? "" : "@sampler_type " +
			r.name + " " + samplerTypeName(r.samplerType) + "\n") + slot + "sampler " + r.name +
			";\n",
		ResourceKind.StorageBuffer => at + " " + (r.access == Access.ReadWrite ? "" : "readonly ") +
			"buffer " + r.name + "Buffer {\n    " + p.typeName(r.type.element[0]) + " " + r.name +
			"[];\n};\n",
		ResourceKind.StorageTexture => "layout(binding=" + String(r.binding) + ", " +
			formatName(r.type.format) + ") uniform " + glslAccessWord(r.type.access) +
			imageName(r.type) + " " + r.name + ";\n",
	};
}

function ioText(this p: Glsl450, index: int32): string {
	const io = p.module.ios[index];
	const spelled = p.declared(io.type, p.ioNames[index]);
	if (io.direction == IoDirection.Out && io.stage == ShaderStage.Fragment) {
		return "layout(location=" + String(io.location) + ") out " + spelled + ";\n";
	}
	return glslInterpolation(io.interpolation) + glslSampling(io.sampling) +
		(io.direction == IoDirection.In ? "in " : "out ") + spelled + ";\n";
}

function isVarying(io: ShaderIo): boolean {
	return io.builtin == Builtin.None && (io.stage == ShaderStage.Vertex ?
		io.direction == IoDirection.Out : io.direction == IoDirection.In);
}

function nameGlobals(this p: Glsl450, names: Names): void {
	const m = p.module;
	for (const r of m.resources) {
		names.globals.push(r.name);
		if (r.kind == ResourceKind.UniformBlock) {
			for (const f of m.structs[r.type.structIndex].members) { names.globals.push(f.name); }
		}
	}
	for (const r of m.resources) {
		if (r.kind != ResourceKind.UniformBlock) { continue; }
		for (const f of m.structs[r.type.structIndex].members) {
			if (!isTwoRowMatrix(f.type)) { continue; }
			for (let c: int32 = 0; c < f.type.columns; c++) {
				const column = columnName(f.name, c);
				if (names.globals.includes(column)) {
					broken("the column " + column + " of uniform member " + f.name +
						" is also the name of a member or resource");
				}
				names.globals.push(column);
			}
		}
	}
	for (let i = 0; i < m.ios.length; i++) {
		const io = m.ios[i];
		if (io.stage == p.entry.stage && io.builtin == Builtin.None) {
			names.globals.push(p.ioNames[i]);
		}
	}
}

function nameHelpers(this p: Glsl450, names: Names): void {
	const m = p.module;
	for (const f of m.functions) {
		for (const l of f.locals) {
			if (l.type.kind != ShaderTypeKind.ExchangeResult) { continue; }
			const slot = exchangeSlot(l.type.scalar);
			if (p.exchangeNames[slot] != "") { continue; }
			const suffix = slot == 0 ? "I32" : "U32";
			const scalar = scalarName(l.type.scalar);
			p.exchangeNames[slot] = nameStruct(names, "AtomicExchange" + suffix);
			p.exchangeMakers[slot] = nameFunction(names, "atomicExchangeResult" + suffix,
				"(" + scalar + ", " + scalar + ")");
		}
	}
	for (const t of splitResults(m, m.functions.map((_f, i) => i as int32))) {
		const argType = glslSplitTypes(t)[0];
		p.splits.push(t);
		p.splitStructs.push(nameStruct(names, splitStructName(t)));
		p.splitHelpers.push(nameFunction(names, splitHelperName(t), "(" + argType + ")"));
	}
}

function nameFunctionParts(this p: Glsl450, names: Names, index: int32): void {
	const f = p.module.functions[index];
	if (index == p.entry.functionIndex) {
		names.params = [];
		names.locals = [];
	} else {
		const types = "(" + f.params.map((a) => p.typeName(a.type)).join(", ") + ")";
		p.functionNames[index] = nameFunction(names, f.name, types);
		p.paramNames[index] = f.params.map((a) => nameParam(names, a.name));
	}
	p.localNames[index] = f.locals.map((l) => nameLocal(names, l.name));
}

function nameDeclarations(this p: Glsl450): void {
	const m = p.module;
	let names = new Names();
	names.reserved = glslReservedWords();
	names.values = ["main", "fragColor"];
	p.nameGlobals(names);
	p.structNames = m.structs.map((_s) => "");
	p.structFields = m.structs.map((_s) => []);
	p.constantNames = m.constants.map((_c) => "");
	p.workgroupNames = m.workgroups.map((_w) => "");
	p.functionNames = m.functions.map((_f) => "");
	p.paramNames = m.functions.map((_f) => []);
	p.localNames = m.functions.map((_f) => []);
	p.nameHelpers(names);
	for (const d of m.declarations) {
		const i = d.index;
		match (d.kind) {
			DeclarationKind.Struct => {
				p.structNames[i] = nameStruct(names, m.structs[i].name);
				p.structFields[i] = fieldNames(names.reserved,
					m.structs[i].members.map((f) => f.name));
			},
			DeclarationKind.Constant => {
				p.constantNames[i] = nameConstant(names, m.constants[i].name);
			},
			DeclarationKind.Workgroup => {
				p.workgroupNames[i] = nameConstant(names, m.workgroups[i].name);
			},
			DeclarationKind.Function => { p.nameFunctionParts(names, i); },
		}
	}
}

function recordText(name: string, members: string[]): string {
	return "struct " + name + " {\n" + members.map((m) => "    " + m + ";\n").join("") + "};\n";
}

function structText(this p: Glsl450, index: int32): string {
	return recordText(p.structNames[index], p.module.structs[index].members.map((f, k) =>
		p.typeName(f.type) + " " + p.structFields[index][k]));
}

function exchangeText(this p: Glsl450, slot: int32): string {
	const name = p.exchangeNames[slot];
	if (name == "") { return ""; }
	const scalar = slot == 0 ? "int" : "uint";
	return recordText(name, [scalar + " old_value", "bool exchanged"]) + name + " " +
		p.exchangeMakers[slot] + "(" + scalar + " compare, " + scalar + " old) {\n    return " +
		name + "(old, old == compare);\n}\n";
}

function splitText(this p: Glsl450, index: int32): string {
	const t = p.splits[index];
	const name = p.splitStructs[index];
	const [argType, otherType] = glslSplitTypes(t);
	const call = t.kind == ShaderTypeKind.ModfResult ? "modf" : "frexp";
	return recordText(name, [argType + " " + splitMember(t, 0), otherType + " " +
		splitMember(t, 1)]) + name + " " + p.splitHelpers[index] + "(" + argType + " arg) {\n    " +
		otherType + " other;\n    " + argType + " part = " + call + "(arg, other);\n    return " +
		name + "(part, other);\n}\n";
}

function interfaceText(this p: Glsl450, direction: IoDirection): string {
	return p.module.ios.map((io, i) => io.stage == p.entry.stage && io.direction == direction &&
		io.builtin == Builtin.None ? gated(io.condition, p.ioText(i as int32)) : "").join("");
}

function functionText(this p: Glsl450, index: int32): string {
	const f = p.module.functions[index];
	p.fn = index;
	const params = f.params.map((a, k) => p.typeName(a.type) + " " + p.paramNames[index][k]);
	return gated(f.condition, p.typeName(f.result) + " " + p.functionNames[index] + "(" +
		params.join(", ") + ") {\n" + p.statements(f.body, "    ") + "}\n");
}

function declarationText(this p: Glsl450, d: ShaderDeclaration): string {
	const m = p.module;
	return match (d.kind) {
		DeclarationKind.Struct => "",
		DeclarationKind.Constant => "const " + p.typeName(m.constants[d.index].type) + " " +
			p.constantNames[d.index] + " = " + p.expr(m.constants[d.index].value) + ";\n",
		DeclarationKind.Workgroup => "shared " + p.typeName(m.workgroups[d.index].type) + " " +
			p.workgroupNames[d.index] + ";\n",
		DeclarationKind.Function => d.index == p.entry.functionIndex ? "" :
			p.functionText(d.index),
	};
}

export function printGlsl450(m: ShaderModule): string {
	let p = new Glsl450();
	p.module = m;
	p.entry = m.entries[0];
	const attributes = m.ios.filter((io) => io.stage == ShaderStage.Vertex &&
		io.direction == IoDirection.In && io.builtin == Builtin.None).map((io) => io.name);
	p.ioNames = m.ios.map((io) => isVarying(io) ? suffixed(io.name, attributes) : io.name);
	p.nameDeclarations();

	let out = "";
	if (p.entry.stage == ShaderStage.Compute) {
		const size = p.entry.workgroupSize;
		out += "layout(local_size_x=" + String(size[0]) + ", local_size_y=" + String(size[1]) +
			", local_size_z=" + String(size[2]) + ") in;\n";
	}
	for (const d of m.declarations) {
		if (d.kind == DeclarationKind.Struct) { out += p.structText(d.index); }
	}
	out += p.exchangeText(0) + p.exchangeText(1);
	for (let i: int32 = 0; i < p.splits.length; i++) { out += p.splitText(i); }
	for (const r of m.resources) { out += gated(r.condition, p.resourceText(r)); }
	out += p.interfaceText(IoDirection.In) + p.interfaceText(IoDirection.Out);
	for (const d of m.declarations) { out += p.declarationText(d); }
	p.fn = p.entry.functionIndex;
	out += "void main() {\n" + p.statements(m.functions[p.fn].body, "    ") + "}\n";
	return (p.samplerless ? "#extension GL_EXT_samplerless_texture_functions : require\n" : "") +
		out;
}
