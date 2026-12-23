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
	ShaderCase,
	ShaderExpr,
	ShaderIo,
	ShaderModule,
	ShaderStage,
	ShaderStmt,
	ShaderType,
	ShaderTypeKind,
	StmtKind,
	TexelFormat,
	TextureShape,
	hasOffset,
	isAtomic,
	isDepthShape,
	isDerivative,
	isEffect,
	isPredeclaredResult,
	offsetOf,
	rootOf,
	sameShaderType,
	sampleBase,
} from "./ir";
import { BindingSlot } from "./layout";
import { builtinType, hasCallOrEffect, ioLocation, structOrder, withoutSamplers } from "./irWalk";
import {
	binaryOperator,
	floatText,
	isComponentCompare,
	isIntMin,
	isMath,
	mathName,
} from "./spelling";
import { Reads, printableEntry } from "./specialize";
import { assignOperator, isNone, isSquareMatrix, swizzleText } from "./print/shaderPrinter";
import { CompactPrinter, UPPER_LEFT, inverseName } from "./print/compactPrinter";

function wgslReservedWords(): string[] {
	let words = [
		"alias", "break", "case", "const", "const_assert", "continue", "continuing", "default",
		"diagnostic", "discard", "else", "enable", "false", "fn", "for", "if", "let", "loop",
		"override", "requires", "return", "struct", "switch", "true", "var", "while",
		"NULL", "Self", "abstract", "active", "alignas", "alignof", "as", "asm", "asm_fragment",
		"async", "attribute", "auto", "await", "become", "cast", "catch", "class", "co_await",
		"co_return", "co_yield", "coherent", "column_major", "common", "compile",
		"compile_fragment", "concept", "const_cast", "consteval", "constexpr", "constinit",
		"crate", "debugger", "decltype", "delete", "demote", "demote_to_helper", "do",
		"dynamic_cast", "enum", "explicit", "export", "extends", "extern", "external",
		"fallthrough", "filter", "final", "finally", "friend", "from", "fxgroup", "get", "goto",
		"groupshared", "highp", "impl", "implements", "import", "inline", "instanceof",
		"interface", "layout", "lowp", "macro", "macro_rules", "match", "mediump", "meta", "mod",
		"module", "move", "mut", "mutable", "namespace", "new", "nil", "noexcept", "noinline",
		"nointerpolation", "non_coherent", "noncoherent", "noperspective", "null", "nullptr",
		"of", "operator", "package", "packoffset", "partition", "pass", "patch", "pixelfragment",
		"precise", "precision", "premerge", "priv", "protected", "pub", "public", "readonly",
		"ref", "regardless", "register", "reinterpret_cast", "require", "resource", "restrict",
		"self", "set", "shared", "sizeof", "smooth", "snorm", "static", "static_assert",
		"static_cast", "std", "subroutine", "super", "target", "template", "this",
		"thread_local", "throw", "trait", "try", "type", "typedef", "typeid", "typename",
		"typeof", "union", "unless", "unorm", "unsafe", "unsized", "use", "using", "varying",
		"virtual", "volatile", "wgsl", "where", "with", "writeonly", "yield",
		"bool", "f16", "f32", "i32", "u32", "array", "atomic", "ptr", "sampler",
		"sampler_comparison", "texture_1d", "texture_2d", "texture_2d_array", "texture_3d",
		"texture_cube", "texture_cube_array", "texture_multisampled_2d", "texture_depth_2d",
		"texture_depth_2d_array", "texture_depth_cube", "texture_depth_cube_array",
		"texture_depth_multisampled_2d", "texture_storage_1d", "texture_storage_2d",
		"texture_storage_2d_array", "texture_storage_3d", "texture_external",
		"function", "private", "workgroup", "uniform", "storage", "handle", "read", "write",
		"read_write", "rgba8unorm", "rgba8snorm", "rgba8uint", "rgba8sint", "rgba16uint",
		"rgba16sint", "rgba16float", "r32uint", "r32sint", "r32float", "rg32uint", "rg32sint",
		"rg32float", "rgba32uint", "rgba32sint", "rgba32float", "bgra8unorm",
		"all", "any", "select", "bitcast", "textureSample", "textureSampleLevel", "textureLoad",
		"textureStore", "textureDimensions", "textureSampleCompare", "textureSampleCompareLevel",
		"main",
	];
	for (let n = 2; n <= 4; n++) {
		words.push("vec" + String(n));
		for (const suffix of ["f", "h", "i", "u"]) { words.push("vec" + String(n) + suffix); }
		for (let r = 2; r <= 4; r++) {
			const mat = "mat" + String(n) + "x" + String(r);
			words.push(mat);
			words.push(mat + "f");
			words.push(mat + "h");
		}
	}
	for (let i = 0; i <= (Intrinsic.TextureDimensions as int32); i++) {
		const op = i as Intrinsic;
		if (!isMath(op) && op != Intrinsic.Select) { continue; }
		const name = builtinName(op);
		if (name != "") { words.push(name); }
	}
	return words;
}

function builtinName(op: Intrinsic): string {
	return match (op) {
		Intrinsic.InverseSqrt => "inverseSqrt",
		Intrinsic.FaceForward => "faceForward",
		Intrinsic.Dpdx => "dpdx",
		Intrinsic.Dpdy => "dpdy",
		Intrinsic.DpdxCoarse => "dpdxCoarse",
		Intrinsic.DpdxFine => "dpdxFine",
		Intrinsic.DpdyCoarse => "dpdyCoarse",
		Intrinsic.DpdyFine => "dpdyFine",
		Intrinsic.Select => "select",
		Intrinsic.CountOneBits => "countOneBits",
		Intrinsic.ReverseBits => "reverseBits",
		Intrinsic.FirstLeadingBit => "firstLeadingBit",
		Intrinsic.FirstTrailingBit => "firstTrailingBit",
		Intrinsic.ExtractBits => "extractBits",
		Intrinsic.InsertBits => "insertBits",
		Intrinsic.Pack4x8Unorm => "pack4x8unorm",
		Intrinsic.Pack4x8Snorm => "pack4x8snorm",
		Intrinsic.Pack2x16Unorm => "pack2x16unorm",
		Intrinsic.Pack2x16Snorm => "pack2x16snorm",
		Intrinsic.Pack2x16Float => "pack2x16float",
		Intrinsic.Unpack4x8Unorm => "unpack4x8unorm",
		Intrinsic.Unpack4x8Snorm => "unpack4x8snorm",
		Intrinsic.Unpack2x16Unorm => "unpack2x16unorm",
		Intrinsic.Unpack2x16Snorm => "unpack2x16snorm",
		Intrinsic.Unpack2x16Float => "unpack2x16float",
		_ => mathName(op),
	};
}

function runsEffect(e: ShaderExpr): boolean {
	return e.kind == ExprKind.Call || e.kind == ExprKind.Intrinsic && isEffect(e.intrinsic);
}

// select evaluates both arms, so a conditional with a call in an arm becomes a var assigned in
// an if/else ahead of its statement.
function isHoisted(e: ShaderExpr): boolean {
	return e.kind == ExprKind.Conditional &&
		(hasCallOrEffect(e.operands[1]) || hasCallOrEffect(e.operands[2]));
}

function hoists(e: ShaderExpr): boolean {
	return isHoisted(e) || e.operands.some((o) => hoists(o));
}

function bareEffect(e: ShaderExpr): boolean {
	if (isHoisted(e)) { return false; }
	return runsEffect(e) || e.operands.some((o) => bareEffect(o));
}

function keepsOrder(e: ShaderExpr): boolean {
	if (!isHoisted(e) && hoists(e) && bareEffect(e)) { return false; }
	return !e.operands.some((o) => !keepsOrder(o));
}

function hoistReason(s: ShaderStmt): string {
	const parts = [s.target, s.expr];
	const hoisting = parts.some((e) => hoists(e));
	const ordered = !parts.some((e) => !keepsOrder(e)) &&
		!(hoisting && parts.some((e) => bareEffect(e)));
	return ordered ? "" : "beside a call it would run ahead of";
}

function scalarWord(s: ScalarKind): string {
	return match (s) {
		ScalarKind.F32 => "f32",
		ScalarKind.I32 => "i32",
		ScalarKind.U32 => "u32",
		ScalarKind.Bool => "bool",
	};
}

function textureText(shape: TextureShape, scalar: string): string {
	const texel = "<" + scalar + ">";
	return match (shape) {
		TextureShape.D1 => "texture_1d" + texel,
		TextureShape.D2 => "texture_2d" + texel,
		TextureShape.D2Array => "texture_2d_array" + texel,
		TextureShape.D3 => "texture_3d" + texel,
		TextureShape.Cube => "texture_cube" + texel,
		TextureShape.CubeArray => "texture_cube_array" + texel,
		TextureShape.Depth2d => "texture_depth_2d",
		TextureShape.Depth2dArray => "texture_depth_2d_array",
		TextureShape.DepthCube => "texture_depth_cube",
		TextureShape.Multisampled2d => "texture_multisampled_2d" + texel,
	};
}

function formatText(f: TexelFormat): string {
	return match (f) {
		TexelFormat.Rgba8unorm => "rgba8unorm",
		TexelFormat.Rgba8snorm => "rgba8snorm",
		TexelFormat.Rgba8uint => "rgba8uint",
		TexelFormat.Rgba8sint => "rgba8sint",
		TexelFormat.Rgba16uint => "rgba16uint",
		TexelFormat.Rgba16sint => "rgba16sint",
		TexelFormat.Rgba16float => "rgba16float",
		TexelFormat.Rgba32uint => "rgba32uint",
		TexelFormat.Rgba32sint => "rgba32sint",
		TexelFormat.Rgba32float => "rgba32float",
		TexelFormat.R32float => "r32float",
		TexelFormat.R32uint => "r32uint",
		TexelFormat.R32sint => "r32sint",
		TexelFormat.Rg32float => "rg32float",
		TexelFormat.Rg32uint => "rg32uint",
		TexelFormat.Rg32sint => "rg32sint",
		TexelFormat.Bgra8unorm => "bgra8unorm",
	};
}

function accessText(a: Access): string {
	return match (a) {
		Access.Read => "read",
		Access.Write => "write",
		Access.ReadWrite => "read_write",
	};
}

function inverseHelper(n: int32): string {
	const mat = "mat" + String(n) + "x" + String(n) + "f";
	const body = match (n) {
		2 => [
			"let k = 1.0f / determinant(m);",
			"return mat2x2f(m[1].y * k, -m[0].y * k, -m[1].x * k, m[0].x * k);",
		],
		3 => [
			"let k = 1.0f / determinant(m);",
			"return transpose(mat3x3f(cross(m[1], m[2]) * k, cross(m[2], m[0]) * k, " +
				"cross(m[0], m[1]) * k));",
		],
		_ => [
			"let a = m[0].xyz;",
			"let b = m[1].xyz;",
			"let c = m[2].xyz;",
			"let d = m[3].xyz;",
			"let s = cross(a, b);",
			"let t = cross(c, d);",
			"let u = a * m[1].w - b * m[0].w;",
			"let v = c * m[3].w - d * m[2].w;",
			"let k = 1.0f / (dot(s, v) + dot(t, u));",
			"return transpose(mat4x4f(",
			"  vec4f(cross(b, v * k) + t * k * m[1].w, -dot(b, t * k)),",
			"  vec4f(cross(v * k, a) - t * k * m[0].w, dot(a, t * k)),",
			"  vec4f(cross(d, u * k) + s * k * m[3].w, -dot(d, s * k)),",
			"  vec4f(cross(u * k, c) - s * k * m[2].w, dot(c, s * k))));",
		],
	};
	return "fn " + inverseName(n) + "(m : " + mat + ") -> " + mat + " {\n" +
		body.map((line) => "  " + line + "\n").join("") + "}";
}

abstract class WgslPrinter extends CompactPrinter {
	derivatives: boolean = false;
	primitiveIndex: boolean = false;
	unhoistable: string = "";

	printer(): string { return "printWgsl"; }

	language(): string { return "WGSL"; }

	unusedValue(): string { return "_ = "; }

	scalarText(s: ScalarKind): string { return scalarWord(s); }

	storageShapeText(shape: TextureShape): string {
		return match (shape) {
			TextureShape.D1 => "1d",
			TextureShape.D2 => "2d",
			TextureShape.D2Array => "2d_array",
			TextureShape.D3 => "3d",
			_ => this.fail("a storage texture of shape " + shape.toString()),
		};
	}

	typeName(t: ShaderType): string {
		const rows = String(t.rows);
		return match (t.kind) {
			ShaderTypeKind.Scalar => scalarWord(t.scalar),
			ShaderTypeKind.Vector => t.scalar == ScalarKind.Bool ? "vec" + rows + "<bool>" :
				"vec" + rows + scalarWord(t.scalar).substring(0, 1),
			ShaderTypeKind.Matrix => "mat" + String(t.columns) + "x" + rows + "f",
			ShaderTypeKind.Array => "array<" + this.typeName(t.element[0]) + ", " +
				String(t.length) + ">",
			ShaderTypeKind.RuntimeArray => "array<" + this.typeName(t.element[0]) + ">",
			ShaderTypeKind.Struct => this.structNames[t.structIndex],
			ShaderTypeKind.Texture => textureText(t.shape, this.texelName(t.scalar)),
			ShaderTypeKind.Sampler => "sampler",
			ShaderTypeKind.StorageTexture => "texture_storage_" + this.storageShapeText(t.shape) +
				"<" + formatText(t.format) + ", " + accessText(t.access) + ">",
			ShaderTypeKind.Atomic => "atomic<" + scalarWord(t.scalar) + ">",
			ShaderTypeKind.ExchangeResult | ShaderTypeKind.ModfResult |
				ShaderTypeKind.FrexpResult => this.fail("a " + t.kind.toString() +
				", which WGSL cannot name, outside the local it initializes"),
			ShaderTypeKind.Void => this.fail("a value of type void"),
		};
	}

	upperLeftText(): string {
		return "fn " + UPPER_LEFT + "(m : mat4x4f) -> mat3x3f {\n" +
			"  return mat3x3f(m[0].xyz, m[1].xyz, m[2].xyz);\n}";
	}

	inverseText(n: int32): string { return inverseHelper(n); }
}

function scalarLiteral(s: ScalarKind, value: float64): string {
	if (s == ScalarKind.Bool) { return value != 0.0 ? "true" : "false"; }
	if (s == ScalarKind.F32) {
		const text = floatText(value) + "f";
		return value < 0.0 || text.startsWith("-") ? "(" + text + ")" : text;
	}
	if (isIntMin(s, value)) { return "(-2147483647i - 1i)"; }
	const text = String(value as int64) + (s == ScalarKind.I32 ? "i" : "u");
	return value < 0.0 ? "(" + text + ")" : text;
}

function literalText(this p: WgslPrinter, t: ShaderType, value: float64): string {
	return match (t.kind) {
		ShaderTypeKind.Scalar => scalarLiteral(t.scalar, value),
		ShaderTypeKind.Vector => p.typeName(t) + "(" + scalarLiteral(t.scalar, value) + ")",
		_ => p.fail("a literal of a " + t.kind.toString()),
	};
}

function atomicText(this p: WgslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	const place = "&" + p.expr(o[0]);
	const rest = o.slice(1).map((a) => ", " + p.expr(a)).join("");
	const name = match (e.intrinsic) {
		Intrinsic.AtomicLoad => "atomicLoad",
		Intrinsic.AtomicStore => "atomicStore",
		Intrinsic.AtomicAdd => "atomicAdd",
		Intrinsic.AtomicSub => "atomicSub",
		Intrinsic.AtomicMax => "atomicMax",
		Intrinsic.AtomicMin => "atomicMin",
		Intrinsic.AtomicAnd => "atomicAnd",
		Intrinsic.AtomicOr => "atomicOr",
		Intrinsic.AtomicXor => "atomicXor",
		Intrinsic.AtomicExchange => "atomicExchange",
		Intrinsic.AtomicCompareExchangeWeak => "atomicCompareExchangeWeak",
		_ => p.fail(e.intrinsic.toString() + " has no WGSL atomic spelling"),
	};
	return name + "(" + place + rest + ")";
}

function derivativeCall(this p: WgslPrinter, name: string, o: ShaderExpr[]): string {
	p.derivatives = true;
	return name + "(" + p.args(o) + ")";
}

function counted(this p: WgslPrinter, call: string, t: ShaderType): string {
	return t.scalar == ScalarKind.U32 ? call : p.typeName(t) + "(" + call + ")";
}

function unfilteredSample(this p: WgslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	const level = isDepthShape(o[0].type.shape) ? "0i" : "0.0f";
	return "textureSampleLevel(" + p.args(o.slice(0, sampleBase(e))) + ", " + level +
		(hasOffset(e) ? ", " + p.expr(offsetOf(e)) : "") + ")";
}

function intrinsicText(this p: WgslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	const op = e.intrinsic;
	const name = isMath(op) || op == Intrinsic.Select ? builtinName(op) : "";
	if (isDerivative(op)) { p.derivatives = true; }
	if (op == Intrinsic.Bitcast) {
		return "bitcast<" + p.typeName(e.type) + ">(" + p.expr(o[0]) + ")";
	}
	if (name != "") { return name + "(" + p.args(o) + ")"; }
	if (isComponentCompare(op)) { return p.componentCompareText(e); }
	if (op == Intrinsic.TextureLoad && o[0].type.kind == ShaderTypeKind.Texture &&
		withoutSamplers(o).length < 3) {
		return p.fail("textureLoad of a sampled texture takes a level");
	}
	return match (op) {
		Intrinsic.Inverse => isSquareMatrix(e.type) ? p.inverseCall(e) :
			p.fail("inverse of a " + e.type.kind.toString() + " that is no square matrix"),
		Intrinsic.UpperLeft3x3 => p.upperLeftCall(e),
		Intrinsic.TextureSample => p.stage == ShaderStage.Fragment ?
			p.derivativeCall("textureSample", o) : p.unfilteredSample(e),
		Intrinsic.TextureLoad => "textureLoad(" + p.args(withoutSamplers(o)) + ")",
		Intrinsic.TextureStore => "textureStore(" + p.args(o) + ")",
		Intrinsic.TextureDimensions =>
			p.counted("textureDimensions(" + p.args(withoutSamplers(o)) + ")", e.type),
		Intrinsic.TextureNumSamples =>
			p.counted("textureNumSamples(" + p.expr(o[0]) + ")", e.type),
		Intrinsic.TextureNumLevels =>
			p.counted("textureNumLevels(" + p.expr(o[0]) + ")", e.type),
		Intrinsic.TextureNumLayers =>
			p.counted("textureNumLayers(" + p.expr(o[0]) + ")", e.type),
		Intrinsic.ArrayLength => p.counted("arrayLength(&" + p.expr(o[0]) + ")", e.type),
		Intrinsic.TextureSampleCompare => p.derivativeCall("textureSampleCompare", o),
		Intrinsic.TextureSampleCompareLevel => "textureSampleCompareLevel(" + p.args(o) + ")",
		Intrinsic.TextureSampleLevel => "textureSampleLevel(" + p.args(o) + ")",
		Intrinsic.TextureSampleBias => p.derivativeCall("textureSampleBias", o),
		Intrinsic.TextureSampleGrad => "textureSampleGrad(" + p.args(o) + ")",
		Intrinsic.WorkgroupBarrier => "workgroupBarrier()",
		Intrinsic.StorageBarrier => "storageBarrier()",
		Intrinsic.TextureBarrier => "textureBarrier()",
		Intrinsic.WorkgroupUniformLoad => "workgroupUniformLoad(&" + p.expr(o[0]) + ")",
		_ => isAtomic(op) ? p.atomicText(e) : p.fail(op.toString() + " has no WGSL spelling"),
	};
}

function ioName(this p: WgslPrinter, index: int32): string {
	const io = p.module.ios[index];
	if (io.stage != p.stage) {
		return p.fail("io '" + io.name + "' belongs to the " + io.stage.toString() + " stage");
	}
	return p.ioNames[index];
}

function conditionalText(this p: WgslPrinter, e: ShaderExpr): string {
	const [condition, yes, no] = [e.operands[0], e.operands[1], e.operands[2]];
	if (e.type.kind != ShaderTypeKind.Scalar && e.type.kind != ShaderTypeKind.Vector) {
		return p.fail("a conditional of a " + e.type.kind.toString());
	}
	if (!isHoisted(e)) {
		return "select(" + p.expr(no) + ", " + p.expr(yes) + ", " + p.expr(condition) + ")";
	}
	if (p.unhoistable != "") {
		return p.fail("a conditional whose branch calls a function, " + p.unhoistable);
	}
	const test = p.expr(condition);
	const name = p.claim(p.scope, "selected");
	p.emit("var " + name + " : " + p.typeName(e.type) + ";");
	p.open("if (" + test + ")");
	p.emit(name + " = " + p.expr(yes) + ";");
	p.otherwise();
	p.emit(name + " = " + p.expr(no) + ";");
	p.close();
	return name;
}

function guardedBinary(this p: WgslPrinter, e: ShaderExpr): string {
	const shortCircuit = e.binary == BinaryOp.LogicalAnd || e.binary == BinaryOp.LogicalOr;
	if (shortCircuit && hoists(e.operands[1])) {
		return p.fail("a conditional whose branch calls a function, right of '" +
			binaryOperator(e.binary) + "'");
	}
	return p.binaryText(e);
}

function expressionText(this p: WgslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	return match (e.kind) {
		ExprKind.Literal => p.literalText(e.type, e.value),
		ExprKind.Local | ExprKind.Param | ExprKind.Constant | ExprKind.Workgroup |
			ExprKind.Private => p.declaredName(e),
		ExprKind.Io => p.ioName(e.index),
		ExprKind.Resource => p.resourceNames[e.index],
		ExprKind.BlockMember => p.resourceNames[e.index] + "." +
			p.memberName(p.module.resources[e.index].type, e.member),
		ExprKind.Unary => p.unaryText(e),
		ExprKind.Binary => p.guardedBinary(e),
		ExprKind.Conditional => p.conditionalText(e),
		ExprKind.Call => p.functionNames[e.index] + "(" + p.args(o) + ")",
		ExprKind.Intrinsic => p.intrinsicText(e),
		ExprKind.Construct | ExprKind.Convert => p.typeName(e.type) + "(" + p.args(o) + ")",
		ExprKind.Field => p.expr(o[0]) + "." + p.memberName(o[0].type, e.index),
		ExprKind.Swizzle => p.expr(o[0]) + "." + swizzleText(e.components),
		ExprKind.Index => p.expr(o[0]) + "[" + p.expr(o[1]) + "]",
	};
}

function splitsSwizzle(s: ShaderStmt): boolean {
	return s.kind == StmtKind.Assign && s.target.kind == ExprKind.Swizzle &&
		s.target.components.length > 1;
}

function splitAssignment(this p: WgslPrinter, s: ShaderStmt): void {
	if (s.assign == AssignOp.Increment || s.assign == AssignOp.Decrement) {
		p.fail("an increment of a swizzle");
		return;
	}
	const value = p.claim(p.scope, "swizzled");
	const base = p.expr(s.target.operands[0]);
	p.open("");
	p.emit("let " + value + " = " + p.expr(s.expr) + ";");
	for (let k = 0; k < s.target.components.length; k++) {
		p.emit(base + "." + swizzleText([s.target.components[k]]) + " " +
			assignOperator(s.assign) + " " + value + "." + swizzleText([k as int32]) + ";");
	}
	p.close();
}

function fitsHeader(stmts: ShaderStmt[], update: boolean): boolean {
	if (stmts.length > 1) { return false; }
	if (stmts.length == 0) { return true; }
	const s = stmts[0];
	return !splitsSwizzle(s) && (s.kind == StmtKind.Assign || s.kind == StmtKind.Call ||
		!update && s.kind == StmtKind.Let);
}

function loopStatement(this p: WgslPrinter, s: ShaderStmt): void {
	const header = fitsHeader(s.init, false) && fitsHeader(s.update, true);
	if (header && s.init.length > 0) { p.unhoistable = hoistReason(s.init[0]); }
	const init = header && s.init.length > 0 ? p.simple(s.init[0]) : "";
	p.unhoistable = "in a loop condition or update";
	const condition = isNone(s.expr) ? "" : p.expr(s.expr);
	if (header) {
		const update = s.update.length == 0 ? "" : p.simple(s.update[0]);
		p.open("for (" + init + "; " + condition + "; " + update + ")");
		p.statements(s.body);
		p.close();
		return;
	}
	p.open("");
	p.statements(s.init);
	p.open("loop");
	if (condition != "") { p.emit("if (!" + condition + ") { break; }"); }
	p.statements(s.body);
	if (s.update.length > 0) {
		p.open("continuing");
		p.statements(s.update);
		p.close();
	}
	p.close();
	p.close();
}

function writtenParams(stmts: ShaderStmt[], written: int32[]): void {
	for (const s of stmts) {
		const root = rootOf(s.target);
		if (s.kind == StmtKind.Assign && root.kind == ExprKind.Param &&
			!written.includes(root.index)) {
			written.push(root.index);
		}
		for (const list of [s.init, s.update, s.body, s.otherwise]) {
			writtenParams(list, written);
		}
		for (const arm of s.cases) { writtenParams(arm.body, written); }
	}
}

function builtinText(b: Builtin): string {
	return match (b) {
		Builtin.None => "",
		Builtin.VertexIndex => "vertex_index",
		Builtin.InstanceIndex => "instance_index",
		Builtin.Position => "position",
		Builtin.FrontFacing => "front_facing",
		Builtin.FragDepth => "frag_depth",
		Builtin.LocalInvocationId => "local_invocation_id",
		Builtin.LocalInvocationIndex => "local_invocation_index",
		Builtin.GlobalInvocationId => "global_invocation_id",
		Builtin.WorkgroupId => "workgroup_id",
		Builtin.NumWorkgroups => "num_workgroups",
		Builtin.SampleIndex => "sample_index",
		Builtin.SampleMask => "sample_mask",
		Builtin.PrimitiveIndex => "primitive_index",
	};
}

function interpolationText(io: ShaderIo): string {
	if (io.interpolation == Interpolation.Flat) { return " @interpolate(flat)"; }
	const linear = io.interpolation == Interpolation.Linear;
	if (!linear && io.sampling == Sampling.Center) { return ""; }
	const sampling = match (io.sampling) {
		Sampling.Center => "",
		Sampling.Centroid => ", centroid",
		Sampling.Sample => ", sample",
	};
	return " @interpolate(" + (linear ? "linear" : "perspective") + sampling + ")";
}

function interfaceText(this p: WgslPrinter, io: ShaderIo, ordinal: int32): string {
	if (io.builtin != Builtin.None) {
		const wanted = builtinType(io.builtin);
		if (!sameShaderType(io.type, wanted)) {
			return p.fail("io '" + io.name + "' is " + p.typeName(io.type) + "; @builtin(" +
				builtinText(io.builtin) + ") is " + p.typeName(wanted));
		}
		if (io.builtin == Builtin.PrimitiveIndex) { p.primitiveIndex = true; }
		return "@builtin(" + builtinText(io.builtin) + ")";
	}
	const location = "@location(" + String(ioLocation(io, ordinal)) + ")";
	const varying = io.stage == ShaderStage.Vertex && io.direction == IoDirection.Out ||
		io.stage == ShaderStage.Fragment && io.direction == IoDirection.In;
	return varying ? location + interpolationText(io) : location;
}

function resourceText(this p: WgslPrinter, slot: BindingSlot): string {
	const r = p.module.resources[slot.resource];
	const head = "@binding(" + String(slot.binding) + ") @group(" + String(slot.group) + ") var";
	const name = p.resourceNames[slot.resource];
	return match (r.kind) {
		ResourceKind.UniformBlock => head + "<uniform> " + name + " : " + p.typeName(r.type) + ";",
		ResourceKind.StorageBuffer => head + "<storage, " +
			(r.access == Access.Read ? "read" : "read_write") + "> " + name + " : " +
			p.typeName(r.type) + ";",
		ResourceKind.Sampler => head + " " + name + " : " +
			(r.samplerType == SamplerType.Comparison ? "sampler_comparison" : "sampler") + ";",
		ResourceKind.Texture | ResourceKind.StorageTexture => head + " " + name + " : " +
			p.typeName(r.type) + ";",
	};
}

function stageText(m: ShaderModule, entry: int32): string {
	const e = m.entries[entry];
	const size = e.workgroupSize.map((n) => String(n)).join(", ");
	return match (e.stage) {
		ShaderStage.Vertex => "@vertex",
		ShaderStage.Fragment => "@fragment",
		ShaderStage.Compute => "@compute @workgroup_size(" + size + ")",
	};
}

struct StageInterface {
	globals: string[];
	params: string[];
	copies: string[];
	outputs: string[];
	results: string[];
}

function stageInterface(this p: WgslPrinter): StageInterface {
	let stage: StageInterface = { globals: [], params: [], copies: [], outputs: [], results: [] };
	let ordinals = [0, 0];
	for (let i = 0; i < p.module.ios.length; i++) {
		const io = p.module.ios[i];
		if (io.stage != p.stage) { continue; }
		const name = p.ioNames[i];
		const type = p.typeName(io.type);
		stage.globals.push("var<private> " + name + " : " + type + ";");
		const side = io.direction == IoDirection.In ? 0 : 1;
		const attribute = p.interfaceText(io, ordinals[side]);
		if (io.builtin == Builtin.None) { ordinals[side] += 1; }
		if (io.direction == IoDirection.In) {
			const param = p.claim(p.globals, name + "_param");
			stage.params.push(attribute + " " + param + " : " + type);
			stage.copies.push("  " + name + " = " + param + ";\n");
		} else {
			stage.outputs.push(attribute + " " + name + " : " + type);
			stage.results.push(name);
		}
	}
	return stage;
}

class EntryPrinter extends WgslPrinter {
	expr(e: ShaderExpr): string { return this.expressionText(e); }

	letText(s: ShaderStmt): string {
		const type = this.fn.locals[s.local].type;
		const inferred = isPredeclaredResult(type) && !isNone(s.expr);
		return "var " + this.locals[s.local] + (inferred ? "" : " : " + this.typeName(type)) +
			(isNone(s.expr) ? "" : " = " + this.expr(s.expr));
	}

	assignment(s: ShaderStmt): string { return this.compound(this.expr(s.target), s); }

	arms(cases: ShaderCase[]): void {
		for (const arm of cases) {
			let labels = arm.labels.map((l) => this.expr(l));
			if (arm.isDefault) { labels.push("default"); }
			this.open((arm.labels.length == 0 ? "default" : "case " + labels.join(", ")) + ":");
			this.statements(arm.body);
			this.close();
		}
		if (!cases.some((arm) => arm.isDefault)) { this.emit("default: {}"); }
	}

	forLoop(s: ShaderStmt): void { this.loopStatement(s); }

	statement(s: ShaderStmt): void {
		this.unhoistable = s.kind == StmtKind.While ? "in a loop condition" : hoistReason(s);
		if (splitsSwizzle(s)) {
			this.splitAssignment(s);
			return;
		}
		super.statement(s);
	}
}

function functionText(this p: EntryPrinter, index: int32): string {
	const f = p.module.functions[index];
	p.enter(f);
	let written: int32[] = [];
	writtenParams(f.body, written);
	let header: string[] = [];
	for (let i = 0; i < f.params.length; i++) {
		const type = p.typeName(f.params[i].type);
		if (!written.includes(i)) {
			header.push(p.params[i] + " : " + type);
			continue;
		}
		const incoming = p.claim(p.scope, f.params[i].name + "_in");
		header.push(incoming + " : " + type);
		p.emit("var " + p.params[i] + " : " + type + " = " + incoming + ";");
	}
	const body = p.bodyText(f.body);
	const result = f.result.kind == ShaderTypeKind.Void ? "" : " -> " + p.typeName(f.result);
	return "fn " + p.functionNames[index] + "(" + header.join(", ") + ")" + result + " {\n" +
		body + "}";
}

function recordText(name: string, members: string[]): string {
	return "struct " + name + " {\n" + members.map((m) => "  " + m + ",\n").join("") + "}";
}

function structDeclarations(this p: EntryPrinter, reads: Reads): string[] {
	const m = p.module;
	let reached = reads.structs.map((n) => n);
	for (const io of m.ios) {
		if (io.stage == p.stage) { structOrder(m, io.type, reached); }
	}
	let texts: string[] = [];
	for (let i = 0; i < m.structs.length; i++) {
		if (!reached.includes(i)) { continue; }
		texts.push(recordText(p.structNames[i], m.structs[i].members.map((f, k) =>
			p.fieldNames[i][k] + " : " + p.typeName(f.type))));
	}
	return texts;
}

function variableDeclarations(
	this p: EntryPrinter,
	reads: Reads,
	bindings: BindingSlot[],
): string[] {
	const m = p.module;
	let texts: string[] = [];
	for (let i = 0; i < m.constants.length; i++) {
		if (!reads.constants.includes(i)) { continue; }
		texts.push("const " + p.constantNames[i] + " : " + p.typeName(m.constants[i].type) + " = " +
			p.expr(m.constants[i].value) + ";");
	}
	let declared: int32[] = [];
	for (const s of bindings) {
		if (reads.resources.includes(s.resource) && !declared.includes(s.resource)) {
			declared.push(s.resource);
			texts.push(p.resourceText(s));
		}
	}
	for (const w of reads.workgroups) {
		texts.push("var<workgroup> " + p.workgroupNames[w] + " : " +
			p.typeName(m.workgroups[w].type) + ";");
	}
	for (const v of reads.privates) {
		texts.push("var<private> " + p.privateNames[v] + " : " + p.typeName(m.privates[v].type) +
			";");
	}
	return texts;
}

export function printWgsl(m: ShaderModule, entry: int32, bindings: BindingSlot[]):
	Result<string, string> {
	const printable = printableEntry(m, entry);
	if (!printable.ok) { return Result.err("printWgsl: " + printable.error); }
	const reads = printable.value;
	for (const index of reads.resources) {
		if (!bindings.some((s) => s.resource == index)) {
			return Result.err("printWgsl: resource '" + m.resources[index].name +
				"' has no binding slot");
		}
	}
	const e = m.entries[entry];

	let p = new EntryPrinter();
	p.over(m, e.stage);
	p.reserved = wgslReservedWords();
	p.claimDeclarations(["main_out"]);
	p.privateNames = m.privates.map((v) => p.claim(p.globals, v.name));

	let functions: string[] = [];
	for (let i = 0; i < m.functions.length; i++) {
		if (reads.functions.includes(i)) { functions.push(p.functionText(i)); }
	}
	const stage = p.stageInterface();
	const enables: string[] = p.primitiveIndex ? ["enable primitive_index;"] : [];
	const diagnostics: string[] = p.derivatives ? ["diagnostic(off, derivative_uniformity);"] : [];
	const structs = p.structDeclarations(reads);
	const variables = p.variableDeclarations(reads, bindings);
	const writes = stage.outputs.length > 0;
	const outputs: string[] = writes ? [recordText("main_out", stage.outputs)] : [];
	const entryText = stageText(m, entry) + "\nfn main(" + stage.params.join(", ") + ")" +
		(writes ? " -> main_out" : "") + " {\n" + stage.copies.join("") + "  " +
		p.functionNames[e.functionIndex] + "();\n" +
		(writes ? "  return main_out(" + stage.results.join(", ") + ");\n" : "") + "}";
	if (p.error != "") { return Result.err(p.error); }
	const decls = enables.concat(diagnostics).concat(structs).concat(variables)
		.concat(stage.globals).concat(p.matrixHelpers()).concat(functions).concat(outputs)
		.concat([entryText]);
	return Result.ok(decls.join("\n\n") + "\n");
}
