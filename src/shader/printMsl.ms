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
	ShaderCase,
	ShaderEntry,
	ShaderExpr,
	ShaderIo,
	ShaderModule,
	ShaderStage,
	ShaderStmt,
	ShaderType,
	ShaderTypeKind,
	StmtKind,
	TextureShape,
	frexpResultType,
	hasOffset,
	isArrayTexture,
	isAtomic,
	isUniformLoad,
	modfResultType,
	offsetOf,
	sameShaderType,
	sampleBase,
	structType,
	texelScalar,
} from "./ir";
import { BindingSlot, StructLayout, storageElementLayout, uniformBlockLayout } from "./layout";
import {
	builtinType,
	functionOrder,
	hasCallOrEffect,
	ioLocation,
	stmtExprs,
	structOrder,
	withoutSamplers,
} from "./irWalk";
import {
	exchangeSlot,
	floatText,
	isComponentCompare,
	isIntMin,
	isMath,
	mathName,
	pointed,
	repeatedBitsOperand,
	scalarName,
	splitHelperName,
	splitMember,
	splitStructName,
} from "./spelling";
import { Reads, printableEntry, readsFrom } from "./specialize";
import { GPU_MSL_LENGTHS_SLOT } from "../webgpu/types.ms";
import { isNone, isScalarKind, isSquareMatrix, swizzleText } from "./print/shaderPrinter";
import { CompactPrinter, UPPER_LEFT, inverseName } from "./print/compactPrinter";

function mslReservedWords(): string[] {
	let words = [
		"alignas", "alignof", "and", "and_eq", "asm", "auto", "bitand", "bitor", "bool", "break",
		"case", "catch", "char", "char16_t", "char32_t", "class", "compl", "const", "constexpr",
		"const_cast", "continue", "decltype", "default", "delete", "do", "double", "dynamic_cast",
		"else", "enum", "explicit", "export", "extern", "false", "final", "float", "for", "friend",
		"goto", "if", "inline", "int", "long", "mutable", "namespace", "new", "noexcept", "not",
		"not_eq", "nullptr", "operator", "or", "or_eq", "override", "private", "protected",
		"public", "register", "reinterpret_cast", "return", "short", "signed", "sizeof", "static",
		"static_assert", "static_cast", "struct", "switch", "template", "this", "thread_local",
		"throw", "true", "try", "typedef", "typeid", "typename", "union", "unsigned", "using",
		"virtual", "void", "volatile", "wchar_t", "while", "xor", "xor_eq",
		"metal", "std", "main", "kernel", "vertex", "fragment", "compute", "device", "constant",
		"thread", "threadgroup", "threadgroup_imageblock", "ray_data", "object_data", "stage_in",
		"half", "uint", "ushort", "uchar", "size_t", "ptrdiff_t", "access", "array", "vec",
		"matrix", "packed_float2", "packed_float3", "packed_float4", "sampler", "texture1d",
		"texture2d", "texture3d", "texturecube", "texture2d_array", "texturecube_array",
		"texture2d_ms", "depth2d", "depth2d_array", "depthcube", "depth2d_ms", "level", "bias",
		"discard_fragment", "select", "fmod", "rint", "rsqrt", "faceforward", "dfdx", "dfdy",
		"all", "any", "as_type", "ctz", "clz", "extract_bits", "insert_bits", "popcount",
		"reverse_bits", "half", "modf", "frexp",
	];
	for (const scalar of ["float", "int", "uint", "bool", "half"]) {
		for (let n = 2; n <= 4; n++) {
			words.push(scalar + String(n));
			if (scalar == "float" || scalar == "half") {
				for (let r = 2; r <= 4; r++) { words.push(scalar + String(n) + "x" + String(r)); }
			}
		}
	}
	for (let i = 0; i <= (Intrinsic.TextureDimensions as int32); i++) {
		const op = i as Intrinsic;
		if (!isMath(op)) { continue; }
		const name = builtinName(op);
		if (name != "") { words.push(name); }
	}
	return words;
}

function builtinName(op: Intrinsic): string {
	return match (op) {
		Intrinsic.Round => "rint",
		Intrinsic.InverseSqrt => "rsqrt",
		Intrinsic.Dpdx => "dfdx",
		Intrinsic.Dpdy => "dfdy",
		Intrinsic.DpdxCoarse | Intrinsic.DpdxFine => "dfdx",
		Intrinsic.DpdyCoarse | Intrinsic.DpdyFine => "dfdy",
		Intrinsic.FwidthCoarse | Intrinsic.FwidthFine => "fwidth",
		Intrinsic.CountLeadingZeros => "clz",
		Intrinsic.CountTrailingZeros => "ctz",
		Intrinsic.CountOneBits => "popcount",
		Intrinsic.ReverseBits => "reverse_bits",
		Intrinsic.Pack4x8Unorm => "pack_float_to_unorm4x8",
		Intrinsic.Pack4x8Snorm => "pack_float_to_snorm4x8",
		Intrinsic.Pack2x16Unorm => "pack_float_to_unorm2x16",
		Intrinsic.Pack2x16Snorm => "pack_float_to_snorm2x16",
		Intrinsic.Unpack4x8Unorm => "unpack_unorm4x8_to_float",
		Intrinsic.Unpack4x8Snorm => "unpack_snorm4x8_to_float",
		Intrinsic.Unpack2x16Unorm => "unpack_unorm2x16_to_float",
		Intrinsic.Unpack2x16Snorm => "unpack_snorm2x16_to_float",
		Intrinsic.FirstLeadingBit | Intrinsic.FirstTrailingBit | Intrinsic.ExtractBits |
			Intrinsic.InsertBits | Intrinsic.Pack2x16Float | Intrinsic.Unpack2x16Float => "",
		Intrinsic.Sign | Intrinsic.Degrees | Intrinsic.Radians | Intrinsic.Modf |
			Intrinsic.Frexp => "",
		_ => mathName(op),
	};
}

const FORCE_INLINE = "static inline __attribute__((always_inline))";

function recordText(name: string, members: string[]): string {
	return "struct " + name + " {\n" + members.map((m) => "  " + m + ";\n").join("") + "};";
}

function exchangeSuffix(slot: int32): string { return slot == 0 ? "I32" : "U32"; }

function exchangeText(slot: int32): string {
	const scalar = slot == 0 ? "int" : "uint";
	const result = "AtomicExchange" + exchangeSuffix(slot);
	return recordText(result, [scalar + " old_value", "bool exchanged"]) + "\n\n" +
		"template <typename A>\n" + FORCE_INLINE + " " + result + " atomicCompareExchangeWeak" +
		exchangeSuffix(slot) + "(A place, " + scalar + " compare, " + scalar + " value) {\n" +
		"  bool exchanged = atomic_compare_exchange_weak_explicit(place, &compare, value, " +
		"memory_order_relaxed, memory_order_relaxed);\n  return " + result +
		"{compare, exchanged};\n}";
}

function inverseHelper(n: int32): string {
	const mat = "float" + String(n) + "x" + String(n);
	const body = match (n) {
		2 => [
			"float k = 1.0 / determinant(m);",
			"return float2x2(float2(m[1].y, -m[0].y) * k, float2(-m[1].x, m[0].x) * k);",
		],
		3 => [
			"float k = 1.0 / determinant(m);",
			"return transpose(float3x3(cross(m[1], m[2]) * k, cross(m[2], m[0]) * k, " +
				"cross(m[0], m[1]) * k));",
		],
		_ => [
			"float3 a = m[0].xyz;",
			"float3 b = m[1].xyz;",
			"float3 c = m[2].xyz;",
			"float3 d = m[3].xyz;",
			"float3 s = cross(a, b);",
			"float3 t = cross(c, d);",
			"float3 u = a * m[1].w - b * m[0].w;",
			"float3 v = c * m[3].w - d * m[2].w;",
			"float k = 1.0 / (dot(s, v) + dot(t, u));",
			"return transpose(float4x4(",
			"  float4(cross(b, v * k) + t * k * m[1].w, -dot(b, t * k)),",
			"  float4(cross(v * k, a) - t * k * m[0].w, dot(a, t * k)),",
			"  float4(cross(d, u * k) + s * k * m[3].w, -dot(d, s * k)),",
			"  float4(cross(u * k, c) - s * k * m[2].w, dot(c, s * k))));",
		],
	};
	return FORCE_INLINE + " " + mat + " " + inverseName(n) + "(" + mat + " m) {\n" +
		body.map((line) => "  " + line + "\n").join("") + "}";
}

function splitText(t: ShaderType, half: string, other: string): string {
	const result = splitStructName(t);
	const call = t.kind == ShaderTypeKind.ModfResult ? "modf" : "frexp";
	return recordText(result, [half + " " + splitMember(t, 0), other + " " + splitMember(t, 1)]) +
		"\n\n" + FORCE_INLINE + " " + result + " " + splitHelperName(t) + "(" + half +
		" arg) {\n  " + other + " other;\n  " + half + " part = " + call +
		"(arg, other);\n  return " + result + "{part, other};\n}";
}

class Threaded {
	stageIn: boolean = false;
	stageOut: boolean = false;
	builtins: int32[] = [];
	resources: int32[] = [];
	workgroups: int32[] = [];
	lengths: boolean = false;
}

function textureText(shape: TextureShape, scalar: string): string {
	const texel = "<" + scalar + ">";
	return match (shape) {
		TextureShape.D1 => "texture1d" + texel,
		TextureShape.D2 => "texture2d" + texel,
		TextureShape.D2Array => "texture2d_array" + texel,
		TextureShape.D3 => "texture3d" + texel,
		TextureShape.Cube => "texturecube" + texel,
		TextureShape.CubeArray => "texturecube_array" + texel,
		TextureShape.Depth2d => "depth2d<float>",
		TextureShape.Depth2dArray => "depth2d_array<float>",
		TextureShape.DepthCube => "depthcube<float>",
		TextureShape.Multisampled2d => "texture2d_ms" + texel,
	};
}

function accessText(a: Access): string {
	return match (a) {
		Access.Read => "access::read",
		Access.Write => "access::write",
		Access.ReadWrite => "access::read_write",
	};
}

const THREADGROUP_BARRIER = "threadgroup_barrier(mem_flags::mem_threadgroup)";

abstract class MslPrinter extends CompactPrinter {
	packed: boolean[][] = [];
	threaded: Threaded[] = [];
	exchanges: boolean[] = [false, false];
	splits: ShaderType[] = [];
	lengths: string = "";
	slots: int32[] = [];

	printer(): string { return "printMsl"; }

	language(): string { return "MSL"; }

	discardText(): string { return "discard_fragment()"; }

	unusedValue(): string { return "(void)"; }

	scalarText(s: ScalarKind): string { return scalarName(s); }

	usedSplit(t: ShaderType): string {
		if (!this.splits.some((s) => sameShaderType(s, t))) { this.splits.push(t); }
		return splitStructName(t);
	}

	typeName(t: ShaderType): string {
		return match (t.kind) {
			ShaderTypeKind.Scalar => scalarName(t.scalar),
			ShaderTypeKind.Vector => scalarName(t.scalar) + String(t.rows),
			ShaderTypeKind.Matrix => "float" + String(t.columns) + "x" + String(t.rows),
			ShaderTypeKind.Array => this.fail("an array where only a declaration can hold one"),
			ShaderTypeKind.RuntimeArray => this.fail("a runtime array outside a storage buffer"),
			ShaderTypeKind.Struct => this.structNames[t.structIndex],
			ShaderTypeKind.Texture => textureText(t.shape, this.texelName(t.scalar)),
			ShaderTypeKind.Sampler => "sampler",
			ShaderTypeKind.StorageTexture => this.storageShapeText(t.shape) + "<" +
				scalarName(texelScalar(t.format)) + ", " + accessText(t.access) + ">",
			ShaderTypeKind.Atomic => "atomic_" + scalarName(t.scalar),
			ShaderTypeKind.ExchangeResult => "AtomicExchange" +
				exchangeSuffix(exchangeSlot(t.scalar)),
			ShaderTypeKind.ModfResult | ShaderTypeKind.FrexpResult => this.usedSplit(t),
			ShaderTypeKind.Void => "void",
		};
	}

	storageShapeText(shape: TextureShape): string {
		return match (shape) {
			TextureShape.D1 => "texture1d",
			TextureShape.D2 => "texture2d",
			TextureShape.D2Array => "texture2d_array",
			TextureShape.D3 => "texture3d",
			_ => this.fail("a storage texture of shape " + shape.toString()),
		};
	}

	declaration(t: ShaderType, name: string): string {
		if (t.kind == ShaderTypeKind.Array) {
			return this.declaration(t.element[0], name + "[" + String(t.length) + "]");
		}
		if (t.kind == ShaderTypeKind.Void) { return this.fail("a value of type void"); }
		return this.typeName(t) + " " + name;
	}

	initializer(e: ShaderExpr): string {
		if (e.type.kind == ShaderTypeKind.Array && e.kind == ExprKind.Construct) {
			return "{" + e.operands.map((o) => this.initializer(o)).join(", ") + "}";
		}
		return this.expr(e);
	}

	upperLeftText(): string {
		return FORCE_INLINE + " float3x3 " + UPPER_LEFT + "(float4x4 m) {\n" +
			"  return float3x3(m[0].xyz, m[1].xyz, m[2].xyz);\n}";
	}

	inverseText(n: int32): string { return inverseHelper(n); }
}

function naturalExtent(m: ShaderModule, t: ShaderType): [int32, int32] {
	if (t.kind == ShaderTypeKind.Scalar || t.kind == ShaderTypeKind.Atomic) { return [4, 4]; }
	if (t.kind == ShaderTypeKind.Vector) { return t.rows == 2 ? [8, 8] : [16, 16]; }
	if (t.kind == ShaderTypeKind.Matrix) {
		const column = t.rows == 2 ? 8 : 16;
		return [column, column * t.columns];
	}
	if (t.kind == ShaderTypeKind.Array) {
		const [align, size] = naturalExtent(m, t.element[0]);
		return [align, size * t.length];
	}
	let align = 1;
	let end = 0;
	for (const f of m.structs[t.structIndex].members) {
		const [a, size] = naturalExtent(m, f.type);
		end = (end + a - 1) / a * a + size;
		align = a > align ? a : align;
	}
	return [align, (end + align - 1) / align * align];
}

// A vec3 followed closer than 16 bytes by the next member keeps its 12 bytes as a packed vector.
function packedMembers(m: ShaderModule, structIndex: int32, layout: StructLayout): boolean[] {
	const members = m.structs[structIndex].members;
	return members.map((f, k) => f.type.kind == ShaderTypeKind.Vector && f.type.rows == 3 &&
		k + 1 < members.length && layout.offsets[k + 1] < layout.offsets[k] + 16);
}

function checkLayout(
	m: ShaderModule,
	structIndex: int32,
	layout: StructLayout,
	owner: string,
	sized: boolean,
): Result<void, string> {
	const s = m.structs[structIndex];
	const packed = packedMembers(m, structIndex, layout);
	let end = 0;
	let maxAlign = 1;
	for (let k = 0; k < s.members.length; k++) {
		const f = s.members[k];
		if (f.type.kind == ShaderTypeKind.Struct) {
			return Result.err(owner + " nests struct '" + f.name + "'");
		}
		// Parked on ~/metascript/.inbox/compiler/2026-10-27-tuple-literal-ternary-arm-destructured-unresolved.md:
		// destructure the ternary directly once that lands.
		const extent: [int32, int32] = packed[k] ? [4, 12] : naturalExtent(m, f.type);
		const [align, size] = extent;
		const offset = (end + align - 1) / align * align;
		if (offset != layout.offsets[k]) {
			return Result.err(owner + ": member '" + f.name + "' sits at byte " +
				String(layout.offsets[k]) + " in the host layout and " + String(offset) +
				" in MSL");
		}
		end = offset + size;
		maxAlign = align > maxAlign ? align : maxAlign;
	}
	const align = packed.includes(true) ? layout.align : maxAlign;
	const natural = (end + align - 1) / align * align;
	if (sized && natural != layout.size) {
		return Result.err(owner + ": an element is " + String(layout.size) +
			" bytes in the host layout and " + String(natural) + " in MSL");
	}
	return Result.ok(null);
}

struct HostLayouts {
	packed: boolean[][];
	aligns: int32[];
}

function hostLayouts(m: ShaderModule, resources: int32[]): Result<HostLayouts, string> {
	let packed = m.structs.map((s) => s.members.map((_f) => false));
	let aligns = m.structs.map((_s) => 0);
	let laidOut = m.structs.map((_s) => false);
	for (const index of resources) {
		const r = m.resources[index];
		const uniform = r.kind == ResourceKind.UniformBlock;
		if (!uniform && r.kind != ResourceKind.StorageBuffer) { continue; }
		const layout = uniform ? uniformBlockLayout(m, index) : storageElementLayout(m, index);
		if (!layout.ok) { return Result.err(layout.error); }
		const structIndex = uniform ? r.type.structIndex : r.type.element[0].structIndex;
		const checked = checkLayout(m, structIndex, layout.value,
			(uniform ? "uniform block '" : "storage buffer '") + r.name + "'", !uniform);
		if (!checked.ok) { return Result.err(checked.error); }
		const flags = packedMembers(m, structIndex, layout.value);
		if (laidOut[structIndex] && packed[structIndex].join(",") != flags.join(",")) {
			return Result.err("struct '" + m.structs[structIndex].name + "' is laid out two ways " +
				"by its buffers, so one MSL declaration cannot match both");
		}
		laidOut[structIndex] = true;
		packed[structIndex] = flags;
		if (flags.includes(true)) { aligns[structIndex] = layout.value.align; }
	}
	return Result.ok({ packed, aligns });
}

function texelCoordinate(this p: MslPrinter, at: ShaderExpr): string {
	const rows = at.type.kind == ShaderTypeKind.Vector ? String(at.type.rows) : "";
	return "uint" + rows + "(" + p.expr(at) + ")";
}

function lookup(this p: MslPrinter, o: ShaderExpr[]): string[] {
	let args = [p.expr(o[1]), p.expr(o[2])];
	if (isArrayTexture(o[0].type)) { args.push("uint(" + p.expr(o[3]) + ")"); }
	return args;
}

function gradientName(this p: MslPrinter, shape: TextureShape): string {
	return match (shape) {
		TextureShape.D3 => "gradient3d(",
		TextureShape.Cube | TextureShape.CubeArray | TextureShape.DepthCube => "gradientcube(",
		TextureShape.D2 | TextureShape.D2Array | TextureShape.Depth2d |
			TextureShape.Depth2dArray => "gradient2d(",
		TextureShape.Multisampled2d => p.fail("a gradient sample of a multisampled texture"),
		TextureShape.D1 => p.fail("a gradient sample of a 1D texture"),
	};
}

function levelText(this p: MslPrinter, e: ShaderExpr): string {
	const shape = e.operands[0].type.shape;
	const picked = e.operands.slice(isArrayTexture(e.operands[0].type) ? 4 : 3);
	return match (e.intrinsic) {
		Intrinsic.TextureSample => p.stage == ShaderStage.Fragment || shape == TextureShape.D1 ?
			"" : "level(0.0)",
		Intrinsic.TextureSampleLevel => shape == TextureShape.D1 ? "" :
			"level(" + p.expr(picked[0]) + ")",
		Intrinsic.TextureSampleBias => "bias(" + p.expr(picked[0]) + ")",
		Intrinsic.TextureSampleGrad => p.gradientName(shape) + p.expr(picked[0]) + ", " +
			p.expr(picked[1]) + ")",
		_ => p.fail(e.intrinsic.toString() + " is no explicit sample"),
	};
}

function sampleText(this p: MslPrinter, e: ShaderExpr): string {
	let args = p.lookup(e.operands);
	const level = p.levelText(e);
	if (level != "") { args.push(level); }
	if (hasOffset(e)) { args.push(p.expr(offsetOf(e))); }
	return p.expr(e.operands[0]) + ".sample(" + args.join(", ") + ")";
}

function compareText(this p: MslPrinter, e: ShaderExpr, level: boolean): string {
	let args = p.lookup(e.operands);
	args.push(p.expr(e.operands[sampleBase(e) - 1]));
	if (level) { args.push("level(0.0)"); }
	if (hasOffset(e)) { args.push(p.expr(offsetOf(e))); }
	return p.expr(e.operands[0]) + ".sample_compare(" + args.join(", ") + ")";
}

function loadText(this p: MslPrinter, e: ShaderExpr): string {
	const o = withoutSamplers(e.operands);
	if (o.length < 2) { return p.fail("TextureLoad without coordinates"); }
	const t = o[0].type;
	const texture = p.expr(o[0]);
	const at = p.texelCoordinate(o[1]);
	if (t.kind == ShaderTypeKind.StorageTexture) {
		if (t.access == Access.Write) {
			return p.fail("TextureLoad of a write-only storage texture");
		}
		return texture + ".read(" + at + p.layerText(o) + ")";
	}
	if (t.kind != ShaderTypeKind.Texture) {
		return p.fail("TextureLoad of a " + t.kind.toString());
	}
	if (t.shape == TextureShape.Cube || t.shape == TextureShape.CubeArray ||
		t.shape == TextureShape.DepthCube) {
		return p.fail("TextureLoad of a cube texture, which names no face");
	}
	const wanted = isArrayTexture(t) ? 4 : 3;
	if (o.length < wanted) {
		return p.fail(t.shape == TextureShape.Multisampled2d ?
			"TextureLoad of a multisampled texture takes a sample index" :
			"TextureLoad of a sampled texture takes a level");
	}
	let args = [at];
	for (let k = 2; k < wanted && t.shape != TextureShape.D1; k++) {
		args.push("uint(" + p.expr(o[k]) + ")");
	}
	return texture + ".read(" + args.join(", ") + ")";
}

function layerText(this p: MslPrinter, o: ShaderExpr[]): string {
	return o[0].type.shape == TextureShape.D2Array ? ", uint(" + p.expr(o[2]) + ")" : "";
}

function storeText(this p: MslPrinter, e: ShaderExpr): string {
	const value = p.storedValue(e);
	if (value === null) { return ""; }
	const o = e.operands;
	if (o[0].type.access == Access.Read) {
		return p.fail("TextureStore to a read-only storage texture");
	}
	return p.expr(o[0]) + ".write(" + p.expr(value) + ", " + p.texelCoordinate(o[1]) +
		p.layerText(o) + ")";
}

function dimensionsText(this p: MslPrinter, e: ShaderExpr): string {
	const o = withoutSamplers(e.operands);
	const t = o[0].type;
	if (t.kind != ShaderTypeKind.Texture && t.kind != ShaderTypeKind.StorageTexture) {
		return p.fail("TextureDimensions of a " + t.kind.toString());
	}
	const levelled = t.kind == ShaderTypeKind.Texture && t.shape != TextureShape.Multisampled2d &&
		t.shape != TextureShape.D1 && o.length > 1;
	if (levelled && hasCallOrEffect(o[1])) {
		return p.fail("TextureDimensions whose level calls a function");
	}
	const level = levelled ? "uint(" + p.expr(o[1]) + ")" : "";
	const texture = p.expr(o[0]);
	let sizes = [texture + ".get_width(" + level + ")"];
	if (t.shape != TextureShape.D1) { sizes.push(texture + ".get_height(" + level + ")"); }
	if (t.shape == TextureShape.D3) { sizes.push(texture + ".get_depth(" + level + ")"); }
	const wanted = e.type.kind == ShaderTypeKind.Vector ? e.type.rows :
		e.type.kind == ShaderTypeKind.Scalar ? 1 : 0;
	if (wanted != sizes.length) {
		return p.fail("TextureDimensions of " + String(sizes.length) + " sizes into a " +
			e.type.kind.toString());
	}
	return p.typeName(e.type) + "(" + sizes.join(", ") + ")";
}

function countText(this p: MslPrinter, e: ShaderExpr, method: string): string {
	return p.typeName(e.type) + "(" + p.expr(e.operands[0]) + "." + method + "())";
}

function exprReadsLength(e: ShaderExpr): boolean {
	return e.kind == ExprKind.Intrinsic && e.intrinsic == Intrinsic.ArrayLength ||
		e.operands.some((o) => exprReadsLength(o));
}

// Whether the function or one it calls reads a storage array's length.
function readsLength(m: ShaderModule, index: int32): boolean {
	let order: int32[] = [];
	functionOrder(m, index, [], order);
	let found = false;
	for (const f of order) {
		stmtExprs(m.functions[f].body, (e) => { if (exprReadsLength(e)) { found = true; } });
	}
	return found;
}

function threadedOf(this p: MslPrinter, index: int32): Threaded {
	let t = new Threaded();
	const read = readsFrom(p.module, index);
	if (!read.ok) {
		p.fail(read.error);
		return t;
	}
	let ios = read.value.ios.map((n) => n);
	ios.sort((a, b) => a - b);
	for (const i of ios) {
		const io = p.module.ios[i];
		if (io.stage != p.stage) { continue; }
		if (io.direction == IoDirection.Out) {
			t.stageOut = true;
		} else if (io.builtin == Builtin.None) {
			t.stageIn = true;
		} else {
			t.builtins.push(i);
		}
	}
	t.resources = read.value.resources.map((n) => n);
	t.resources.sort((a, b) => a - b);
	t.workgroups = read.value.workgroups.map((n) => n);
	t.workgroups.sort((a, b) => a - b);
	t.lengths = readsLength(p.module, index);
	return t;
}

function threadedArgs(this p: MslPrinter, index: int32): string[] {
	const t = p.threaded[index];
	let args: string[] = [];
	if (t.stageIn) { args.push("in"); }
	if (t.stageOut) { args.push("out"); }
	for (const b of t.builtins) { args.push(p.ioNames[b]); }
	for (const r of t.resources) { args.push(p.resourceNames[r]); }
	if (t.lengths) { args.push(p.lengths); }
	for (const w of t.workgroups) { args.push(p.workgroupNames[w]); }
	return args;
}

function resourceParam(this p: MslPrinter, index: int32): string {
	const r = p.module.resources[index];
	const name = p.resourceNames[index];
	return match (r.kind) {
		ResourceKind.UniformBlock => "constant " + p.typeName(r.type) + "& " + name,
		ResourceKind.StorageBuffer => (r.access == Access.Read ? "const device " : "device ") +
			p.typeName(r.type.element[0]) + "* " + name,
		ResourceKind.Texture | ResourceKind.Sampler | ResourceKind.StorageTexture =>
			p.typeName(r.type) + " " + name,
	};
}

function threadedParams(this p: MslPrinter, index: int32): string[] {
	const t = p.threaded[index];
	let params: string[] = [];
	if (t.stageIn) { params.push("thread main0_in& in"); }
	if (t.stageOut) { params.push("thread main0_out& out"); }
	for (const b of t.builtins) {
		params.push("thread " + p.typeName(p.module.ios[b].type) + "& " + p.ioNames[b]);
	}
	for (const r of t.resources) { params.push(p.resourceParam(r)); }
	if (t.lengths) { params.push("constant uint* " + p.lengths); }
	for (const w of t.workgroups) {
		const type = p.module.workgroups[w].type;
		params.push("threadgroup " + (type.kind == ShaderTypeKind.Array ?
			p.declaration(type, "(&" + p.workgroupNames[w] + ")") :
			p.typeName(type) + "& " + p.workgroupNames[w]));
	}
	return params;
}

function numberText(value: float64): string {
	const text = pointed(floatText(value));
	return text.startsWith("-") ? "(" + text + ")" : text;
}

function scalarLiteral(s: ScalarKind, value: float64): string {
	if (s == ScalarKind.Bool) { return value != 0.0 ? "true" : "false"; }
	if (s == ScalarKind.F32) { return numberText(value); }
	if (isIntMin(s, value)) { return "(-2147483647 - 1)"; }
	const text = String(value as int64) + (s == ScalarKind.U32 ? "u" : "");
	return value < 0.0 ? "(" + text + ")" : text;
}

function literalText(this p: MslPrinter, t: ShaderType, value: float64): string {
	return match (t.kind) {
		ShaderTypeKind.Scalar => scalarLiteral(t.scalar, value),
		ShaderTypeKind.Vector => p.typeName(t) + "(" + scalarLiteral(t.scalar, value) + ")",
		_ => p.fail("a literal of a " + t.kind.toString()),
	};
}

function splitCall(this p: MslPrinter, e: ShaderExpr): string {
	p.usedSplit(e.type);
	return splitHelperName(e.type) + "(" + p.expr(e.operands[0]) + ")";
}

function atomicText(this p: MslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	const place = "&" + p.expr(o[0]);
	const rest = o.slice(1).map((a) => ", " + p.expr(a)).join("");
	if (e.intrinsic == Intrinsic.AtomicCompareExchangeWeak) {
		const slot = exchangeSlot(o[0].type.scalar);
		p.exchanges[slot] = true;
		return "atomicCompareExchangeWeak" + exchangeSuffix(slot) + "(" + place + rest + ")";
	}
	const name = match (e.intrinsic) {
		Intrinsic.AtomicLoad => "atomic_load_explicit",
		Intrinsic.AtomicStore => "atomic_store_explicit",
		Intrinsic.AtomicAdd => "atomic_fetch_add_explicit",
		Intrinsic.AtomicSub => "atomic_fetch_sub_explicit",
		Intrinsic.AtomicMax => "atomic_fetch_max_explicit",
		Intrinsic.AtomicMin => "atomic_fetch_min_explicit",
		Intrinsic.AtomicAnd => "atomic_fetch_and_explicit",
		Intrinsic.AtomicOr => "atomic_fetch_or_explicit",
		Intrinsic.AtomicXor => "atomic_fetch_xor_explicit",
		Intrinsic.AtomicExchange => "atomic_exchange_explicit",
		_ => p.fail(e.intrinsic.toString() + " has no MSL atomic spelling"),
	};
	return name + "(" + place + rest + ", memory_order_relaxed)";
}

function lengthText(this p: MslPrinter, e: ShaderExpr): string {
	const index = e.operands[0].index;
	const element = storageElementLayout(p.module, index);
	if (!element.ok) { return p.fail(element.error); }
	const count = "(" + p.lengths + "[" + String(p.slots[index]) + "] / " +
		String(element.value.size) + "u)";
	return e.type.scalar == ScalarKind.I32 ? "int" + count : count;
}

function signText(this p: MslPrinter, e: ShaderExpr): string {
	const x = e.operands[0];
	if (isScalarKind(x.type, ScalarKind.F32)) { return "sign(" + p.expr(x) + ")"; }
	if (hasCallOrEffect(x)) { return p.fail("Sign of an integer whose operand calls a function"); }
	const zero = p.literalText(x.type, 0.0);
	const resultText = p.typeName(e.type);
	const operand = p.expr(x);
	return "(" + resultText + "(" + operand + " > " + zero + ") - " + resultText + "(" + operand +
		" < " + zero + "))";
}

function selectText(this p: MslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	const condition = p.expr(o[2]);
	const splat = o[2].type.kind == ShaderTypeKind.Scalar && e.type.kind == ShaderTypeKind.Vector;
	return "select(" + p.expr(o[0]) + ", " + p.expr(o[1]) + ", " +
		(splat ? "bool" + String(e.type.rows) + "(" + condition + ")" : condition) + ")";
}

function leadingBitText(this p: MslPrinter, e: ShaderExpr): string {
	const x = p.expr(e.operands[0]);
	const none = p.typeName(e.type) + "(-1)";
	return e.type.scalar == ScalarKind.I32 ?
		"select(31 - clz(select(" + x + ", ~" + x + ", " + x + " < 0)), " + none + ", " + x +
			" == 0 || " + x + " == -1)" :
		"select(31 - clz(" + x + "), " + none + ", " + x + " == 0)";
}

function bitRange(this p: MslPrinter, offset: ShaderExpr, count: ShaderExpr): string {
	const from = p.expr(offset);
	return "min(" + from + ", 32u), min(" + p.expr(count) + ", 32u - min(" + from + ", 32u))";
}

// The compound spellings: ctz and clz count the full width, where
// WGSL answers -1 for no bit, and extract_bits and insert_bits are undefined past the 32 bits
// WGSL clamps to. An operand printed more than once must not call a function.
function bitsText(this p: MslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	const op = e.intrinsic;
	const repeated = op == Intrinsic.FirstLeadingBit ? 0 : repeatedBitsOperand(op);
	if (repeated >= 0 && hasCallOrEffect(o[repeated])) {
		return p.fail(op.toString() +
			" prints an operand more than once, and it calls a function");
	}
	return match (op) {
		Intrinsic.FirstTrailingBit => "(((ctz(" + p.expr(o[0]) + ") + 1) % 33) - 1)",
		Intrinsic.FirstLeadingBit => p.leadingBitText(e),
		Intrinsic.Pack2x16Float => "as_type<uint>(half2(" + p.expr(o[0]) + "))",
		Intrinsic.Unpack2x16Float => "float2(as_type<half2>(" + p.expr(o[0]) + "))",
		Intrinsic.ExtractBits =>
			"extract_bits(" + p.expr(o[0]) + ", " + p.bitRange(o[1], o[2]) + ")",
		Intrinsic.InsertBits => "insert_bits(" + p.expr(o[0]) + ", " + p.expr(o[1]) + ", " +
			p.bitRange(o[2], o[3]) + ")",
		_ => p.fail(op.toString() + " is no compound bit spelling"),
	};
}

function intrinsicText(this p: MslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	const op = e.intrinsic;
	if (op == Intrinsic.Bitcast) {
		return "as_type<" + p.typeName(e.type) + ">(" + p.expr(o[0]) + ")";
	}
	const name = isMath(op) ? builtinName(op) : "";
	if (name != "") { return name + "(" + p.args(o) + ")"; }
	if (isComponentCompare(op)) { return p.componentCompareText(e); }
	return match (op) {
		Intrinsic.FirstLeadingBit | Intrinsic.FirstTrailingBit | Intrinsic.ExtractBits |
			Intrinsic.InsertBits | Intrinsic.Pack2x16Float | Intrinsic.Unpack2x16Float =>
			p.bitsText(e),
		Intrinsic.Sign => p.signText(e),
		Intrinsic.Modf | Intrinsic.Frexp => p.splitCall(e),
		Intrinsic.Degrees => "(" + p.expr(o[0]) + " * 57.295779513082323)",
		Intrinsic.Radians => "(" + p.expr(o[0]) + " * 0.017453292519943295)",
		Intrinsic.Inverse => isSquareMatrix(e.type) ? p.inverseCall(e) :
			p.fail("Inverse of a " + e.type.kind.toString() + " that is no square matrix"),
		Intrinsic.UpperLeft3x3 => p.upperLeftCall(e),
		Intrinsic.Select => p.selectText(e),
		Intrinsic.TextureLoad => p.loadText(e),
		Intrinsic.TextureStore => p.storeText(e),
		Intrinsic.TextureDimensions => p.dimensionsText(e),
		Intrinsic.TextureNumSamples => p.countText(e, "get_num_samples"),
		Intrinsic.TextureNumLevels => p.countText(e, "get_num_mip_levels"),
		Intrinsic.TextureNumLayers => p.countText(e, "get_array_size"),
		Intrinsic.TextureSampleCompare => p.compareText(e, false),
		Intrinsic.TextureSampleCompareLevel => p.compareText(e, true),
		Intrinsic.TextureSample | Intrinsic.TextureSampleLevel | Intrinsic.TextureSampleBias |
			Intrinsic.TextureSampleGrad => p.sampleText(e),
		Intrinsic.WorkgroupBarrier => THREADGROUP_BARRIER,
		Intrinsic.StorageBarrier => "threadgroup_barrier(mem_flags::mem_device)",
		Intrinsic.TextureBarrier => "threadgroup_barrier(mem_flags::mem_texture)",
		Intrinsic.WorkgroupUniformLoad => p.expr(o[0]),
		Intrinsic.ArrayLength => p.lengthText(e),
		_ => isAtomic(op) ? p.atomicText(e) : p.fail(op.toString() + " has no MSL spelling"),
	};
}

function constructText(this p: MslPrinter, e: ShaderExpr): string {
	const t = e.type;
	if (t.kind == ShaderTypeKind.Array) {
		return p.fail("an array value outside a local's or constant's initializer");
	}
	if (t.kind == ShaderTypeKind.Struct) {
		return p.structNames[t.structIndex] + "{" + p.args(e.operands) + "}";
	}
	const scalars = t.kind == ShaderTypeKind.Matrix && e.operands.length == t.columns * t.rows;
	if (!scalars) { return p.typeName(t) + "(" + p.args(e.operands) + ")"; }
	let columns: string[] = [];
	for (let c = 0; c < t.columns; c++) {
		const column = e.operands.slice(c * t.rows, (c + 1) * t.rows);
		columns.push("float" + String(t.rows) + "(" + p.args(column) + ")");
	}
	return p.typeName(t) + "(" + columns.join(", ") + ")";
}

function isPackedMember(this p: MslPrinter, t: ShaderType, member: int32): boolean {
	return t.kind == ShaderTypeKind.Struct && p.packed[t.structIndex][member];
}

function placeText(this p: MslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	return match (e.kind) {
		ExprKind.BlockMember => p.resourceNames[e.index] + "." +
			p.memberName(p.module.resources[e.index].type, e.member),
		ExprKind.Field => p.placeText(o[0]) + "." + p.memberName(o[0].type, e.index),
		ExprKind.Swizzle => p.placeText(o[0]) + "." + swizzleText(e.components),
		ExprKind.Index => p.placeText(o[0]) + "[" + p.expr(o[1]) + "]",
		_ => p.expr(e),
	};
}

function ioText(this p: MslPrinter, index: int32): string {
	const io = p.module.ios[index];
	if (io.stage != p.stage) {
		return p.fail("io '" + io.name + "' belongs to the " + io.stage.toString() + " stage");
	}
	if (io.builtin != Builtin.None && io.direction == IoDirection.In) { return p.ioNames[index]; }
	return (io.direction == IoDirection.In ? "in." : "out.") + p.ioNames[index];
}

function callOf(this p: MslPrinter, e: ShaderExpr): string {
	const args = e.operands.map((a) => p.expr(a)).concat(p.threadedArgs(e.index));
	return p.functionNames[e.index] + "(" + args.join(", ") + ")";
}

function expressionText(this p: MslPrinter, e: ShaderExpr): string {
	const m = p.module;
	const o = e.operands;
	if (e.type.kind == ShaderTypeKind.Array &&
		(e.kind == ExprKind.Conditional || e.kind == ExprKind.Call)) {
		return p.fail("an array value outside a local's or constant's initializer");
	}
	return match (e.kind) {
		ExprKind.Literal => p.literalText(e.type, e.value),
		ExprKind.Local | ExprKind.Param | ExprKind.Constant | ExprKind.Workgroup =>
			p.declaredName(e),
		ExprKind.Io => p.ioText(e.index),
		ExprKind.Resource => p.resourceNames[e.index],
		ExprKind.Private => p.fail("private variable '" + m.privates[e.index].name +
			"' has no MSL form yet"),
		ExprKind.BlockMember => p.isPackedMember(m.resources[e.index].type, e.member) ?
			p.typeName(e.type) + "(" + p.placeText(e) + ")" : p.placeText(e),
		ExprKind.Unary => p.unaryText(e),
		ExprKind.Binary => e.binary == BinaryOp.Mod && isScalarKind(e.type, ScalarKind.F32) ?
			"fmod(" + p.args(o) + ")" : p.binaryText(e),
		ExprKind.Conditional => "(" + p.expr(o[0]) + " ? " + p.expr(o[1]) + " : " +
			p.expr(o[2]) + ")",
		ExprKind.Call => p.callOf(e),
		ExprKind.Intrinsic => p.intrinsicText(e),
		ExprKind.Construct => p.constructText(e),
		ExprKind.Convert => e.type.kind == ShaderTypeKind.Matrix &&
			!sameShaderType(e.type, o[0].type) ? p.fail("Convert between matrix sizes") :
			p.typeName(e.type) + "(" + p.expr(o[0]) + ")",
		ExprKind.Field => p.isPackedMember(o[0].type, e.index) ?
			p.typeName(e.type) + "(" + p.placeText(e) + ")" :
			p.expr(o[0]) + "." + p.memberName(o[0].type, e.index),
		ExprKind.Swizzle => p.expr(o[0]) + "." + swizzleText(e.components),
		ExprKind.Index => p.expr(o[0]) + "[" + p.expr(o[1]) + "]",
	};
}

function builtinAttribute(b: Builtin): string {
	return match (b) {
		Builtin.None => "",
		Builtin.VertexIndex => "vertex_id",
		Builtin.InstanceIndex => "instance_id",
		Builtin.Position => "position",
		Builtin.FrontFacing => "front_facing",
		Builtin.FragDepth => "depth(any)",
		Builtin.LocalInvocationId => "thread_position_in_threadgroup",
		Builtin.LocalInvocationIndex => "thread_index_in_threadgroup",
		Builtin.GlobalInvocationId => "thread_position_in_grid",
		Builtin.WorkgroupId => "threadgroup_position_in_grid",
		Builtin.NumWorkgroups => "threadgroups_per_grid",
		Builtin.SampleIndex => "sample_id",
		Builtin.SampleMask => "sample_mask",
		Builtin.PrimitiveIndex => "primitive_id",
	};
}

function interpolationText(io: ShaderIo): string {
	if (io.interpolation == Interpolation.Flat) { return ", flat"; }
	const linear = io.interpolation == Interpolation.Linear;
	const where = match (io.sampling) {
		Sampling.Center => "center",
		Sampling.Centroid => "centroid",
		Sampling.Sample => "sample",
	};
	if (!linear && io.sampling == Sampling.Center) { return ""; }
	return ", " + where + (linear ? "_no_perspective" : "_perspective");
}

function interfaceAttribute(this p: MslPrinter, io: ShaderIo, ordinal: int32): string {
	if (io.builtin != Builtin.None) {
		const wanted = builtinType(io.builtin);
		if (!sameShaderType(io.type, wanted)) {
			return p.fail("io '" + io.name + "' is " + p.typeName(io.type) + "; [[" +
				builtinAttribute(io.builtin) + "]] is " + p.typeName(wanted));
		}
		return "[[" + builtinAttribute(io.builtin) + "]]";
	}
	const location = String(ioLocation(io, ordinal));
	if (io.stage == ShaderStage.Vertex && io.direction == IoDirection.In) {
		return "[[attribute(" + location + ")]]";
	}
	if (io.stage == ShaderStage.Fragment && io.direction == IoDirection.Out) {
		return "[[color(" + location + ")]]";
	}
	if (io.stage == ShaderStage.Compute) {
		return p.fail("io '" + io.name + "' of a compute entry");
	}
	const varying = io.direction == IoDirection.In ? interpolationText(io) : "";
	return "[[user(locn" + location + ")" + varying + "]]";
}

function bindingAttribute(kind: ResourceKind, slot: int32): string {
	return match (kind) {
		ResourceKind.UniformBlock | ResourceKind.StorageBuffer =>
			"[[buffer(" + String(slot) + ")]]",
		ResourceKind.Texture | ResourceKind.StorageTexture => "[[texture(" + String(slot) + ")]]",
		ResourceKind.Sampler => "[[sampler(" + String(slot) + ")]]",
	};
}

function stageKeyword(stage: ShaderStage): string {
	return match (stage) {
		ShaderStage.Vertex => "vertex",
		ShaderStage.Fragment => "fragment",
		ShaderStage.Compute => "kernel",
	};
}

struct StageInterface {
	inputs: string[];
	outputs: string[];
	params: string[];
}

function stageInterface(this p: MslPrinter): StageInterface {
	let stage: StageInterface = { inputs: [], outputs: [], params: [] };
	let ordinals = [0, 0];
	for (let i = 0; i < p.module.ios.length; i++) {
		const io = p.module.ios[i];
		if (io.stage != p.stage) { continue; }
		const side = io.direction == IoDirection.In ? 0 : 1;
		const attribute = p.interfaceAttribute(io, ordinals[side]);
		if (io.builtin == Builtin.None) { ordinals[side] += 1; }
		const declared = p.declaration(io.type, p.ioNames[i]) + " " + attribute;
		if (io.direction == IoDirection.Out) {
			stage.outputs.push(declared);
		} else if (io.builtin == Builtin.None) {
			stage.inputs.push(declared);
		} else {
			stage.params.push(declared);
		}
	}
	return stage;
}

class EntryPrinter extends MslPrinter {
	expr(e: ShaderExpr): string { return this.expressionText(e); }

	letText(s: ShaderStmt): string {
		return this.declaration(this.fn.locals[s.local].type, this.locals[s.local]) + " = " +
			(isNone(s.expr) ? "{}" : this.initializer(s.expr));
	}

	assignment(s: ShaderStmt): string {
		const target = this.placeText(s.target);
		if (s.target.type.kind == ShaderTypeKind.Array) {
			return this.fail("an assignment of a whole array");
		}
		if (s.assign != AssignOp.Mod || !isScalarKind(s.target.type, ScalarKind.F32)) {
			return this.compound(target, s);
		}
		if (hasCallOrEffect(s.target)) {
			return this.fail("'%=' on a target that calls a function");
		}
		return target + " = fmod(" + target + ", " + this.expr(s.expr) + ")";
	}

	arms(cases: ShaderCase[]): void {
		for (const arm of cases) {
			let labels = arm.labels.map((l) => "case " + this.expr(l) + ":");
			if (arm.isDefault || arm.labels.length == 0) { labels.push("default:"); }
			this.open(labels.join(" "));
			this.statements(arm.body);
			this.emit("break;");
			this.close();
		}
	}

	statement(s: ShaderStmt): void {
		if (s.kind == StmtKind.Let && isUniformLoad(s.expr)) {
			this.fencedLoad(s, THREADGROUP_BARRIER);
			return;
		}
		super.statement(s);
	}
}

function claimNames(this p: EntryPrinter): void {
	let fixed = ["main0", "main0_in", "main0_out", "in", "out", "AtomicExchangeI32",
		"AtomicExchangeU32", "atomicCompareExchangeWeakI32", "atomicCompareExchangeWeakU32"];
	for (let rows = 1; rows <= 4; rows++) {
		for (const t of [modfResultType(rows as int32), frexpResultType(rows as int32)]) {
			fixed.push(splitStructName(t));
			fixed.push(splitHelperName(t));
		}
	}
	p.claimDeclarations(fixed);
	p.lengths = p.claim(p.globals, "bufferLengths");
}

function functionText(this p: EntryPrinter, index: int32): string {
	const f = p.module.functions[index];
	p.enter(f);
	if (f.result.kind == ShaderTypeKind.Array) {
		return p.fail("function '" + f.name + "' returns an array");
	}
	if (f.params.some((x) => x.type.kind == ShaderTypeKind.Array)) {
		return p.fail("function '" + f.name + "' takes an array, which MSL passes by pointer");
	}
	const params = f.params.map((x, i) => p.declaration(x.type, p.params[i]))
		.concat(p.threadedParams(index));
	const body = p.bodyText(f.body);
	return FORCE_INLINE + " " + p.typeName(f.result) + " " + p.functionNames[index] + "(" +
		params.join(", ") + ") {\n" + body + "}";
}

function structsInOrder(this p: EntryPrinter, reads: Reads): int32[] {
	let reached = reads.structs.map((n) => n);
	reached.sort((a, b) => a - b);
	let order: int32[] = [];
	for (const i of reached) { structOrder(p.module, structType(i), order); }
	for (const io of p.module.ios) {
		if (io.stage == p.stage) { structOrder(p.module, io.type, order); }
	}
	return order;
}

function resourceParams(this p: EntryPrinter, reads: Reads, bindings: BindingSlot[]): string[] {
	let declared: int32[] = [];
	let params: string[] = [];
	for (const s of bindings) {
		if (reads.resources.includes(s.resource) && !declared.includes(s.resource)) {
			declared.push(s.resource);
			params.push(p.resourceParam(s.resource) + " " +
				bindingAttribute(p.module.resources[s.resource].kind, s.nativeSlot));
		}
	}
	return params;
}

function structDeclaration(this p: EntryPrinter, index: int32, align: int32): string {
	const members = p.module.structs[index].members.map((f, k) =>
		(p.packed[index][k] ? "packed_" : "") + p.declaration(f.type, p.fieldNames[index][k]));
	return recordText((align > 0 ? "alignas(" + String(align) + ") " : "") + p.structNames[index],
		members);
}

function constantDeclarations(this p: EntryPrinter, reads: Reads): string[] {
	const constants = p.module.constants;
	let texts: string[] = [];
	for (let i = 0; i < constants.length; i++) {
		if (!reads.constants.includes(i)) { continue; }
		texts.push("constant " + p.declaration(constants[i].type, p.constantNames[i]) + " = " +
			p.initializer(constants[i].value) + ";");
	}
	return texts;
}

function mainText(
	this p: EntryPrinter,
	entry: ShaderEntry,
	params: string[],
	writes: boolean,
	reads: Reads,
): string {
	const shared = reads.workgroups.map((w) => "  threadgroup " +
		p.declaration(p.module.workgroups[w].type, p.workgroupNames[w]) + ";\n").join("");
	const call = shared + "  " + p.functionNames[entry.functionIndex] + "(" +
		p.threadedArgs(entry.functionIndex).join(", ") + ");\n";
	return stageKeyword(entry.stage) + (writes ? " main0_out" : " void") + " main0(" +
		params.join(", ") + ") {\n" +
		(writes ? "  main0_out out = {};\n" + call + "  return out;\n" : call) + "}";
}

// The workgroup size of a compute entry is no MSL attribute: the host passes it to
// dispatchThreadgroups, from the reflection's workgroupSize.
export function printMsl(m: ShaderModule, entry: int32, bindings: BindingSlot[]):
	Result<string, string> {
	const printable = printableEntry(m, entry);
	if (!printable.ok) { return Result.err("printMsl: " + printable.error); }
	const reads = printable.value;
	for (const index of reads.resources) {
		const slots = bindings.filter((s) => s.resource == index);
		if (slots.length == 0 || slots[0].nativeSlot < 0) {
			return Result.err("printMsl: resource '" + m.resources[index].name +
				"' has no MSL slot");
		}
	}
	const layouts = hostLayouts(m, reads.resources);
	if (!layouts.ok) { return Result.err("printMsl: " + layouts.error); }
	const e = m.entries[entry];

	let p = new EntryPrinter();
	p.over(m, e.stage);
	p.reserved = mslReservedWords();
	p.packed = layouts.value.packed;
	p.claimNames();
	p.slots = m.resources.map((_r) => -1);
	for (const s of bindings) { p.slots[s.resource] = s.nativeSlot; }
	p.threaded = m.functions.map((_f) => new Threaded());
	for (const i of reads.functions) { p.threaded[i] = p.threadedOf(i); }

	let order: int32[] = [];
	functionOrder(m, e.functionIndex, [], order);
	const functions = order.map((i) => p.functionText(i));
	const stage = p.stageInterface();
	const stageIn: string[] = stage.inputs.length > 0 ? ["main0_in in [[stage_in]]"] : [];
	const lengths: string[] = p.threaded[e.functionIndex].lengths ?
		["constant uint* " + p.lengths + " [[buffer(" + String(GPU_MSL_LENGTHS_SLOT) + ")]]"] : [];
	const params = stageIn.concat(stage.params).concat(p.resourceParams(reads, bindings))
		.concat(lengths);

	let decls = ["#include <metal_stdlib>\n\nusing namespace metal;"];
	for (const i of p.structsInOrder(reads)) {
		decls.push(p.structDeclaration(i, layouts.value.aligns[i]));
	}
	for (const text of p.constantDeclarations(reads)) { decls.push(text); }
	if (stage.inputs.length > 0) { decls.push(recordText("main0_in", stage.inputs)); }
	if (stage.outputs.length > 0) { decls.push(recordText("main0_out", stage.outputs)); }
	for (const text of p.matrixHelpers()) { decls.push(text); }
	for (let slot = 0; slot < 2; slot++) {
		if (p.exchanges[slot]) { decls.push(exchangeText(slot as int32)); }
	}
	for (const t of p.splits) {
		const [half, other] = p.splitTypes(t);
		decls.push(splitText(t, half, other));
	}
	for (const text of functions) { decls.push(text); }
	decls.push(p.mainText(e, params, stage.outputs.length > 0, reads));
	if (p.error != "") { return Result.err(p.error); }
	return Result.ok(decls.join("\n\n") + "\n");
}
