import {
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
	ShaderEntry,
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
	UnaryOp,
	hasOffset,
	isArrayTexture,
	isAtomic,
	isUniformLoad,
	rootOf,
	sameShaderType,
	sampleBase,
	texelScalar,
	vectorType,
	zeroOf,
} from "./ir";
import { BindingSlot, storageElementLayout, uniformBlockLayout } from "./layout";
import { innermost, ioLocation, splitResults, withoutSamplers } from "./irWalk";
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
	repeatedBitsOperand,
	scalarName,
	splitHelperName,
	splitMember,
	splitStructName,
	vectorPrefix,
} from "./spelling";
import { demotedDiscards } from "./demote";
import { Reads, printableEntry } from "./specialize";
import { GL_LEVELS_SUFFIX, GL_SAMPLES_SUFFIX } from "../webgpu/types.ms";
import { isScalarKind, isSquareMatrix, lanes } from "./print/shaderPrinter";
import {
	AllmanPrinter,
	EntryParts,
	entryParts,
	exchangeRecord,
	recordText,
	repeated,
	scalarLiteral,
} from "./print/allmanPrinter";

function glslLegacyFunctions(): string[] {
	return [
		"texture1D", "texture2D", "texture3D", "textureCube", "texture2DLod", "texture2DProj",
		"shadow1D", "shadow2D",
	];
}

function isTypeName(name: string): boolean {
	const bases = ["vec", "ivec", "uvec", "bvec", "dvec", "hvec", "fvec", "mat", "dmat"];
	for (const base of bases) {
		if (!name.startsWith(base)) { continue; }
		const rest = name.substring(base.length);
		const digit = (at: int32) =>
			rest.length > at && "234".includes(rest.substring(at, at + 1));
		if (rest.length == 1 && digit(0)) { return true; }
		if (rest.length == 3 && digit(0) && rest.substring(1, 2) == "x" && digit(2)) {
			return true;
		}
	}
	const shapes = [
		"1D", "2D", "3D", "Cube", "2DRect", "1DArray", "2DArray", "CubeArray", "Buffer", "2DMS",
		"2DMSArray",
	];
	for (const prefix of ["sampler", "isampler", "usampler", "image", "iimage", "uimage"]) {
		if (name.startsWith(prefix) && shapes.includes(name.substring(prefix.length))) {
			return true;
		}
	}
	return ["sampler1DShadow", "sampler2DShadow", "samplerCubeShadow", "sampler1DArrayShadow",
		"sampler2DArrayShadow", "samplerCubeArrayShadow", "sampler2DRectShadow", "sampler3DRect",
		"samplerExternalOES"].includes(name);
}

struct Pair {
	texture: int32;
	sampler: int32;
	name: string;
	unit: int32;
}

const WORKGROUP_BARRIER = "memoryBarrierShared(); barrier()";

abstract class GlslPrinter extends AllmanPrinter {
	es: boolean = false;
	slots: BindingSlot[] = [];
	// The level- and sample-count uniforms (GL_LEVELS_SUFFIX, GL_SAMPLES_SUFFIX) the program reads,
	// declared once each.
	levelUniforms: string[] = [];
	blockNames: string[] = [];
	blockOffsets: int32[][] = [];
	exchangeNames: string[] = ["", ""];
	splits: ShaderType[] = [];
	splitStructs: string[] = [];
	splitHelpers: string[] = [];
	pairs: Pair[] = [];

	printer(): string { return "printGlsl"; }

	language(): string { return "GLSL"; }

	over(m: ShaderModule, stage: ShaderStage): void {
		super.over(m, stage);
		this.reserved = glslKeywords().concat(glslFunctions()).concat(glslLegacyFunctions());
		this.blockNames = m.resources.map((_r) => "");
		this.blockOffsets = m.resources.map((_r) => []);
	}

	isReserved(name: string): boolean { return super.isReserved(name) || isTypeName(name); }

	claim(taken: string[], name: string): string {
		if (name.startsWith("gl_") || name.includes("__")) {
			return this.fail("'" + name + "' is a name GLSL reserves to itself");
		}
		return super.claim(taken, name);
	}

	claimFixed(name: string, what: string): string {
		const named = this.claim(this.globals, name);
		if (named != name) {
			return this.fail(what + " '" + name + "' is a word GLSL holds or another name takes, " +
				"and GL binds it by that name");
		}
		return named;
	}

	arraySuffix(t: ShaderType): string {
		if (t.kind != ShaderTypeKind.Array) { return ""; }
		if (this.es && t.element[0].kind == ShaderTypeKind.Array) {
			return this.fail("an array of arrays, which GLSL ES 3.00 has not");
		}
		return "[" + String(t.length) + "]" + this.arraySuffix(t.element[0]);
	}

	splitNames(t: ShaderType, names: string[]): string {
		const at = this.splits.findIndex((s) => sameShaderType(s, t));
		if (at >= 0) { return names[at]; }
		if (this.es && t.kind == ShaderTypeKind.FrexpResult) {
			return this.fail("Frexp is not in GLSL ES 3.00 (ES 3.10 has it)");
		}
		return this.fail("no struct is declared for a " + t.kind.toString());
	}

	imageShapeName(shape: TextureShape): string {
		return match (shape) {
			TextureShape.D1 => "image1D",
			TextureShape.D2 => "image2D",
			TextureShape.D2Array => "image2DArray",
			TextureShape.D3 => "image3D",
			_ => this.fail("a storage texture of shape " + shape.toString()),
		};
	}

	typeName(t: ShaderType): string {
		return match (t.kind) {
			ShaderTypeKind.Void => "void",
			ShaderTypeKind.Scalar => scalarName(t.scalar),
			ShaderTypeKind.Vector => vectorPrefix(t.scalar) + "vec" + String(t.rows),
			ShaderTypeKind.Matrix => t.columns == t.rows ? "mat" + String(t.rows) :
				"mat" + String(t.columns) + "x" + String(t.rows),
			ShaderTypeKind.Array => this.typeName(innermost(t)),
			ShaderTypeKind.RuntimeArray => this.fail("a runtime array is only a storage buffer"),
			ShaderTypeKind.Struct => this.structNames[t.structIndex],
			ShaderTypeKind.Texture | ShaderTypeKind.Sampler =>
				this.fail("a " + t.kind.toString() + " outside a texture operation: GL samples " +
					"through combined samplers"),
			ShaderTypeKind.StorageTexture => vectorPrefix(texelScalar(t.format)) +
				this.imageShapeName(t.shape),
			ShaderTypeKind.Atomic => scalarName(t.scalar),
			ShaderTypeKind.ExchangeResult => this.exchangeNames[exchangeSlot(t.scalar)],
			ShaderTypeKind.ModfResult | ShaderTypeKind.FrexpResult =>
				this.splitNames(t, this.splitStructs),
		};
	}

	// GLSL ES 3.00 §4.5.3: a fragment shader has no default float precision and no sampler type but
	// sampler2D and samplerCube has one in either stage, so those carry `highp` as the committed
	// output does.
	precision(t: ShaderType): string {
		if (!this.es) { return ""; }
		const own = innermost(t);
		if (own.kind == ShaderTypeKind.StorageTexture) { return "highp "; }
		const numeric = (own.kind == ShaderTypeKind.Scalar || own.kind == ShaderTypeKind.Vector ||
			own.kind == ShaderTypeKind.Matrix) && own.scalar != ScalarKind.Bool;
		return this.stage == ShaderStage.Fragment && numeric ? "highp " : "";
	}

	declaration(t: ShaderType, name: string): string {
		return this.precision(t) + this.typeName(t) + " " + name + this.arraySuffix(t);
	}

	resultType(t: ShaderType): string { return this.precision(t) + this.typeName(t); }

	pure(what: string, operands: ShaderExpr[]): void {
		if (this.anyEffect(operands)) {
			this.fail("'" + what + "' prints an operand more or fewer times than the IR " +
				"evaluates it in GLSL, and one of them has an effect");
		}
	}

	floatRemainder(a: ShaderExpr, b: ShaderExpr): string {
		this.pure("%", [a, b]);
		const [x, y] = [this.operand(a), this.operand(b)];
		return x + " - " + y + " * trunc(" + x + " / " + y + ")";
	}

	intText(e: ShaderExpr): string {
		if (e.kind == ExprKind.Literal && e.type.kind == ShaderTypeKind.Scalar) {
			return String(e.value as int64);
		}
		return e.type.scalar == ScalarKind.I32 ? this.expr(e) :
			(e.type.kind == ShaderTypeKind.Vector ? "ivec" + String(e.type.rows) : "int") + "(" +
			this.expr(e) + ")";
	}
}

function pairOf(this p: GlslPrinter, texture: ShaderExpr, sampler: ShaderExpr | null): Pair {
	const none: Pair = { texture: -1, sampler: -1, name: "", unit: 0 };
	if (texture.kind != ExprKind.Resource) {
		p.fail("a texture passed as a value: GL samples through combined samplers of bindings");
		return none;
	}
	const named = p.module.resources[texture.index].name;
	for (const pair of p.pairs) {
		if (pair.texture != texture.index) { continue; }
		const chosen = sampler === null ? !p.isComparison(pair) :
			sampler.kind == ExprKind.Resource && pair.sampler == sampler.index;
		if (chosen) { return pair; }
	}
	p.fail("texture '" + named + "' has no combined sampler in this stage's binding slots");
	return none;
}

function isComparison(this p: GlslPrinter, pair: Pair): boolean {
	return pair.sampler >= 0 &&
		p.module.resources[pair.sampler].samplerType == SamplerType.Comparison;
}

function samplerOperand(e: ShaderExpr): ShaderExpr | null {
	for (const o of e.operands) {
		if (o.type.kind == ShaderTypeKind.Sampler) { return o; }
	}
	return null;
}

function narrowed(text: string, to: ShaderType): string {
	const rows = to.kind == ShaderTypeKind.Vector ? to.rows : 1;
	return rows == 4 ? text : text + "." + lanes(0, rows);
}

function sizeOf(this p: GlslPrinter, e: ShaderExpr): string {
	const args = withoutSamplers(e.operands);
	const t = args[0].type;
	const type = t.shape == TextureShape.D3 ? "ivec3" : t.shape == TextureShape.D1 ? "int" :
		"ivec2";
	const layered = isArrayTexture(t) ? ".xy" : "";
	if (t.kind == ShaderTypeKind.StorageTexture) {
		return p.converted("imageSize(" + p.expr(args[0]) + ")" + layered, type, e.type);
	}
	if (t.kind != ShaderTypeKind.Texture) {
		return p.fail("TextureDimensions of a " + t.kind.toString());
	}
	const pair = p.pairOf(args[0], samplerOperand(e));
	if (t.shape == TextureShape.Multisampled2d) {
		return p.converted("textureSize(" + pair.name + ")", type, e.type);
	}
	const level = args.length > 1 ? p.intText(args[1]) : "0";
	const row = p.es && t.shape == TextureShape.D1 ? ".x" : "";
	return p.converted("textureSize(" + pair.name + ", " + level + ")" + layered + row, type,
		e.type);
}

function countUniform(this p: GlslPrinter, name: string): string {
	if (!p.levelUniforms.includes(name)) { p.levelUniforms.push(name); }
	return name;
}

function levelsOf(this p: GlslPrinter, e: ShaderExpr): string {
	const pair = p.pairOf(e.operands[0], null);
	const count = p.es ? p.countUniform(pair.name + GL_LEVELS_SUFFIX) :
		"textureQueryLevels(" + pair.name + ")";
	return p.converted(count, "int", e.type);
}

function layersOf(this p: GlslPrinter, e: ShaderExpr): string {
	const t = e.operands[0].type;
	if (t.kind == ShaderTypeKind.StorageTexture) {
		return p.converted("imageSize(" + p.expr(e.operands[0]) + ").z", "int", e.type);
	}
	const pair = p.pairOf(e.operands[0], null);
	return p.converted("textureSize(" + pair.name + ", 0).z", "int", e.type);
}

function samplesOf(this p: GlslPrinter, e: ShaderExpr): string {
	if (e.type.scalar != ScalarKind.I32) { return p.fail("TextureNumSamples gives an i32"); }
	return p.countUniform(p.pairOf(e.operands[0], null).name + GL_SAMPLES_SUFFIX);
}

function loadOf(this p: GlslPrinter, e: ShaderExpr): string {
	const args = withoutSamplers(e.operands);
	const t = args[0].type;
	if (args.length < 2) { return p.fail("TextureLoad without coordinates"); }
	if (t.kind == ShaderTypeKind.StorageTexture) {
		return narrowed("imageLoad(" + p.expr(args[0]) + ", " + p.imageAt(args) + ")", e.type);
	}
	if (t.kind != ShaderTypeKind.Texture) {
		return p.fail("TextureLoad of a " + t.kind.toString());
	}
	const pair = p.pairOf(args[0], samplerOperand(e));
	if (p.isComparison(pair)) {
		return p.fail("TextureLoad through comparison sampler pair '" + pair.name + "'");
	}
	const layered = t.shape == TextureShape.D2Array || t.shape == TextureShape.Depth2dArray;
	const levelAt = layered ? 3 : 2;
	const level = args.length > levelAt ? p.intText(args[levelAt]) : "0";
	const at = layered ? "ivec3(" + p.intText(args[1]) + ", " + p.intText(args[2]) + ")" :
		p.es && t.shape == TextureShape.D1 ? "ivec2(" + p.intText(args[1]) + ", 0)" :
		p.intText(args[1]);
	const fetch = "texelFetch(" + pair.name + ", " + at + ", " + level + ")";
	return match (t.shape) {
		TextureShape.D1 | TextureShape.D2 | TextureShape.D2Array | TextureShape.Depth2d |
			TextureShape.Depth2dArray | TextureShape.D3 | TextureShape.Multisampled2d =>
			narrowed(fetch, e.type),
		_ => p.fail("TextureLoad of a " + t.shape.toString() + " texture"),
	};
}

function sampledAt(this p: GlslPrinter, e: ShaderExpr): string {
	const at = p.sampleCoordinates(e);
	return p.es && e.operands[0].type.shape == TextureShape.D1 ? "vec2(" + at + ", 0.0)" : at;
}

function sampleOf(this p: GlslPrinter, e: ShaderExpr): string {
	const pair = p.pairOf(e.operands[0], e.operands[1]);
	return narrowed((hasOffset(e) ? "textureOffset(" : "texture(") + pair.name + ", " +
		p.sampledAt(e) + p.offsetTail(e) + ")", e.type);
}

function explicitSampleOf(this p: GlslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	const pair = p.pairOf(o[0], o[1]);
	const at = p.sampledAt(e);
	const tail = o.slice(isArrayTexture(o[0].type) ? 4 : 3, sampleBase(e)).map((a) =>
		a.type.kind == ShaderTypeKind.Scalar && a.type.scalar != ScalarKind.F32 ?
			"float(" + p.expr(a) + ")" : p.expr(a)).join(", ");
	const name = match (e.intrinsic) {
		Intrinsic.TextureSampleLevel => "textureLod",
		Intrinsic.TextureSampleBias => "texture",
		Intrinsic.TextureSampleGrad => "textureGrad",
		_ => p.fail(e.intrinsic.toString() + " is no explicit sample"),
	};
	const biased = e.intrinsic == Intrinsic.TextureSampleBias && hasOffset(e);
	const args = biased ? p.offsetTail(e) + ", " + tail : ", " + tail + p.offsetTail(e);
	return narrowed(name + (hasOffset(e) ? "Offset(" : "(") + pair.name + ", " + at + args + ")",
		e.type);
}

function compareOf(this p: GlslPrinter, e: ShaderExpr, level: boolean): string {
	const o = e.operands;
	const shape = o[0].type.shape;
	const layered = isArrayTexture(o[0].type);
	const pair = p.pairOf(o[0], o[1]);
	if (p.es && hasOffset(e) && !level && shape == TextureShape.Depth2dArray) {
		return p.fail(e.intrinsic.toString() + " of a texture_depth_2d_array with an offset has " +
			"no GLSL ES 3.00 form: textureOffset on sampler2DArrayShadow is GLSL 4.30's, never " +
			"ES's");
	}
	const lookup = pair.name + (shape == TextureShape.Depth2d ? ", vec3(" : ", vec4(") +
		p.expr(o[2]) + (layered ? ", float(" + p.expr(o[3]) + ")" : "") + ", " +
		p.expr(o[sampleBase(e) - 1]) + ")";
	const suffix = hasOffset(e) ? "Offset(" : "(";
	const plain = "texture" + suffix + lookup;
	const call = match (shape) {
		TextureShape.Depth2d => level ? "textureLod" + suffix + lookup + ", 0.0" : plain,
		TextureShape.Depth2dArray => level ?
			"textureGrad" + suffix + lookup + ", vec2(0.0), vec2(0.0)" : plain,
		TextureShape.DepthCube => level ?
			"textureGrad(" + lookup + ", vec3(0.0), vec3(0.0)" : plain,
		_ => p.fail(e.intrinsic.toString() + " of a " + shape.toString() + " texture, which " +
			"holds no depth"),
	};
	return call + p.offsetTail(e) + ")";
}

function imageAt(this p: GlslPrinter, args: ShaderExpr[]): string {
	return args[0].type.shape == TextureShape.D2Array ?
		"ivec3(" + p.intText(args[1]) + ", " + p.intText(args[2]) + ")" : p.intText(args[1]);
}

function storeOf(this p: GlslPrinter, e: ShaderExpr): string {
	const value = p.storedValue(e);
	if (value === null) { return ""; }
	const o = e.operands;
	const channel = texelScalar(o[0].type.format);
	const texel = vectorType(channel, 4);
	const rows = value.type.kind == ShaderTypeKind.Vector ? value.type.rows : 1;
	const zero = match (channel) {
		ScalarKind.U32 => "0u",
		ScalarKind.I32 => "0",
		ScalarKind.F32 => "0.0",
		ScalarKind.Bool => p.fail("a storage texture of bool texels"),
	};
	const written = rows == 4 ? p.converted(p.expr(value), p.typeName(value.type), texel) :
		p.typeName(texel) + "(" + p.expr(value) + ", " + repeated(zero, 4 - rows) + ")";
	return "imageStore(" + p.expr(o[0]) + ", " + p.imageAt(o) + ", " + written + ")";
}

function stride(t: ShaderType): int32 { return t.kind == ShaderTypeKind.Matrix ? t.columns : 1; }

function blockRow(this p: GlslPrinter, r: int32, row: string): string {
	return p.blockNames[r] + "[" + row + "]";
}

function matrixRows(
	this p: GlslPrinter,
	r: int32,
	t: ShaderType,
	row: (column: int32) => string,
): string {
	let columns: string[] = [];
	for (let c = 0; c < t.columns; c++) {
		const whole = p.blockRow(r, row(c));
		columns.push(t.rows == 4 ? whole : whole + "." + lanes(0, t.rows));
	}
	return p.typeName(t) + "(" + columns.join(", ") + ")";
}

function twoRowColumns(this p: GlslPrinter, r: int32, t: ShaderType, offset: int32): string {
	let columns: string[] = [];
	for (let c = 0; c < t.columns; c++) {
		const at = offset + 8 * c;
		const lane = (at % 16) / 4;
		columns.push(p.blockRow(r, String(at / 16)) + "." + lanes(lane, 2));
	}
	return p.typeName(t) + "(" + columns.join(", ") + ")";
}

function elementText(
	this p: GlslPrinter,
	r: int32,
	t: ShaderType,
	row: int32,
	index: string,
): string {
	const at = (column: int32) => {
		const fixed = row + column;
		if (index == "") { return String(fixed); }
		const scaled = stride(t) == 1 ? index : index + " * " + String(stride(t));
		return fixed == 0 ? scaled : String(fixed) + " + " + scaled;
	};
	return t.kind == ShaderTypeKind.Matrix ? p.matrixRows(r, t, at) : p.blockRow(r, at(0));
}

function memberText(this p: GlslPrinter, e: ShaderExpr): string {
	const r = e.index;
	const t = e.type;
	const offset = p.blockOffsets[r][e.member];
	const row = offset / 16;
	if (t.kind == ShaderTypeKind.Array) {
		let elements: string[] = [];
		for (let i = 0; i < t.length; i++) {
			elements.push(p.elementText(r, t.element[0], row + i * stride(t.element[0]), ""));
		}
		return p.typeName(t) + p.arraySuffix(t) + "(" + elements.join(", ") + ")";
	}
	if (t.kind == ShaderTypeKind.Matrix) {
		return t.rows == 2 ? p.twoRowColumns(r, t, offset) : p.elementText(r, t, row, "");
	}
	const lane = (offset % 16) / 4;
	const width = t.kind == ShaderTypeKind.Vector ? t.rows : 1;
	const whole = p.blockRow(r, String(row));
	return lane == 0 && width == 4 ? whole : whole + "." + lanes(lane, width);
}

function indexText(this p: GlslPrinter, e: ShaderExpr): string {
	const base = e.operands[0];
	const at = e.operands[1];
	if (base.kind != ExprKind.BlockMember || base.type.kind != ShaderTypeKind.Array) {
		return p.postfixBase(base) + "[" + p.expr(at) + "]";
	}
	const element = base.type.element[0];
	const row = p.blockOffsets[base.index][base.member] / 16;
	if (at.kind == ExprKind.Literal) {
		return p.elementText(base.index, element, row + (at.value as int32) * stride(element), "");
	}
	if (element.kind == ShaderTypeKind.Matrix) { p.pure("[]", [at]); }
	const index = at.type.scalar == ScalarKind.I32 ? p.operand(at) : p.intText(at);
	return p.elementText(base.index, element, row, index);
}

// GLSL 4.30 has no atomic load or store, so a load is an add of 0 and a store an exchange.
function atomicText(this p: GlslPrinter, e: ShaderExpr): string {
	if (p.es) { return p.fail(e.intrinsic.toString() + " has no GLSL ES 3.00 form"); }
	const o = e.operands;
	const value = match (e.intrinsic) {
		Intrinsic.AtomicLoad => o[0].type.scalar == ScalarKind.U32 ? "0u" : "0",
		Intrinsic.AtomicSub => "-" + p.operand(o[1]),
		Intrinsic.AtomicStore | Intrinsic.AtomicAdd | Intrinsic.AtomicMax | Intrinsic.AtomicMin |
			Intrinsic.AtomicAnd | Intrinsic.AtomicOr | Intrinsic.AtomicXor |
			Intrinsic.AtomicExchange => p.args(o.slice(1)),
		_ => p.fail(e.intrinsic.toString() + " is no GLSL atomic expression"),
	};
	return glslAtomicName(e.intrinsic) + "(" + p.expr(o[0]) + ", " + value + ")";
}

function exchangeLet(this p: GlslPrinter, s: ShaderStmt): void {
	const name = p.locals[s.local];
	const o = s.expr.operands;
	const compare = p.claim(p.scope, "compare");
	p.emit(scalarName(o[0].type.scalar) + " " + compare + " = " + p.expr(o[1]) + ";");
	p.emit(p.typeName(s.expr.type) + " " + name + ";");
	p.emit(name + ".old_value = atomicCompSwap(" + p.expr(o[0]) + ", " + compare + ", " +
		p.expr(o[2]) + ");");
	p.emit(name + ".exchanged = " + name + ".old_value == " + compare + ";");
}

function literalText(this p: GlslPrinter, e: ShaderExpr): string {
	const t = e.type;
	const one = scalarLiteral(t.scalar, e.value);
	return match (t.kind) {
		ShaderTypeKind.Scalar => one,
		ShaderTypeKind.Vector => p.typeName(t) + "(" + one + ")",
		ShaderTypeKind.Matrix => p.typeName(t) + "(" +
			repeated("vec" + String(t.rows) + "(" + one + ")", t.columns) + ")",
		_ => p.fail("a literal of " + t.kind.toString()),
	};
}

function notOfVector(e: ShaderExpr): boolean {
	const t = e.operands[0].type;
	return e.unary == UnaryOp.Not && t.kind == ShaderTypeKind.Vector && t.scalar == ScalarKind.Bool;
}

function binaryText(this p: GlslPrinter, e: ShaderExpr): string {
	const a = e.operands[0];
	const b = e.operands[1];
	const op = binaryOperator(e.binary);
	if (e.binary == BinaryOp.Mod) { return p.remainder(a, b); }
	const folds = e.type.kind == ShaderTypeKind.Scalar && a.type.kind == ShaderTypeKind.Vector;
	if (folds && e.binary != BinaryOp.Equal && e.binary != BinaryOp.NotEqual) {
		return p.fail("'" + op + "' of two vectors into one bool");
	}
	return p.operand(a) + " " + op + " " + p.operand(b);
}

function intrinsicName(op: Intrinsic): string {
	return match (op) {
		Intrinsic.DpdxCoarse | Intrinsic.DpdxFine => "dFdx",
		Intrinsic.DpdyCoarse | Intrinsic.DpdyFine => "dFdy",
		Intrinsic.FwidthCoarse | Intrinsic.FwidthFine => "fwidth",
		_ => glslMathName(op),
	};
}

function selectText(this p: GlslPrinter, e: ShaderExpr): string {
	const [falseValue, trueValue, condition] = [e.operands[0], e.operands[1], e.operands[2]];
	if (condition.type.kind == ShaderTypeKind.Vector) {
		if (isScalarKind(e.type, ScalarKind.F32)) {
			return "mix(" + p.expr(falseValue) + ", " + p.expr(trueValue) + ", " +
				p.expr(condition) + ")";
		}
		p.pure("select", [falseValue, trueValue, condition]);
		const parts = [condition, trueValue, falseValue].map((o) => p.postfixBase(o));
		let picked: string[] = [];
		for (let i = 0; i < e.type.rows; i++) {
			const lane = "." + lanes(i as int32, 1);
			picked.push(parts[0] + lane + " ? " + parts[1] + lane + " : " + parts[2] + lane);
		}
		return p.typeName(e.type) + "(" + picked.join(", ") + ")";
	}
	p.pure("select", [falseValue, trueValue]);
	return "(" + p.ternary(condition, trueValue, falseValue) + ")";
}

function bitsText(this p: GlslPrinter, e: ShaderExpr): string {
	if (p.es) {
		return p.fail(e.intrinsic.toString() + " is not in GLSL ES 3.00 (ES 3.10 has it)");
	}
	const at = repeatedBitsOperand(e.intrinsic);
	if (at >= 0) { p.pure(e.intrinsic.toString(), [e.operands[at]]); }
	return glslBits(e.intrinsic, e.operands.map((o) => p.expr(o)), p.typeName(e.type),
		e.type.scalar == ScalarKind.U32);
}

function intrinsicText(this p: GlslPrinter, e: ShaderExpr): string {
	const o = e.operands;
	return match (e.intrinsic) {
		Intrinsic.Sign => p.converted("sign(" + p.args(o) + ")", p.typeName(o[0].type),
			e.type),
		Intrinsic.CountOneBits | Intrinsic.ReverseBits | Intrinsic.FirstLeadingBit |
			Intrinsic.FirstTrailingBit | Intrinsic.CountLeadingZeros |
			Intrinsic.CountTrailingZeros | Intrinsic.ExtractBits | Intrinsic.InsertBits |
			Intrinsic.Pack4x8Unorm | Intrinsic.Pack4x8Snorm | Intrinsic.Unpack4x8Unorm |
			Intrinsic.Unpack4x8Snorm => p.bitsText(e),
		Intrinsic.Bitcast => glslBitcast(o[0].type.scalar, e.type.scalar,
			p.typeName(e.type), p.expr(o[0])),
		Intrinsic.Ldexp => p.es ? p.fail("Ldexp is not in GLSL ES 3.00 (ES 3.10 has it)") :
			"ldexp(" + p.args(o) + ")",
		Intrinsic.Modf | Intrinsic.Frexp =>
			p.splitNames(e.type, p.splitHelpers) + "(" + p.args(o) + ")",
		Intrinsic.Saturate => "clamp(" + p.args(o) + ", 0.0, 1.0)",
		Intrinsic.Fma => p.es ? "(" + p.operand(o[0]) + " * " +
			p.operand(o[1]) + " + " + p.operand(o[2]) + ")" :
			"fma(" + p.args(o) + ")",
		Intrinsic.Inverse => {
			const t = o[0].type;
			return isSquareMatrix(t) ? "inverse(" + p.args(o) + ")" :
				p.fail("Inverse of a " + t.kind.toString() + " that is no square matrix");
		},
		Intrinsic.UpperLeft3x3 => "mat3(" + p.args(o) + ")",
		Intrinsic.Select => p.selectText(e),
		Intrinsic.TextureSample => p.sampleOf(e),
		Intrinsic.TextureLoad => p.loadOf(e),
		Intrinsic.TextureStore => p.storeOf(e),
		Intrinsic.TextureDimensions => p.sizeOf(e),
		Intrinsic.TextureNumSamples => p.samplesOf(e),
		Intrinsic.TextureNumLevels => p.levelsOf(e),
		Intrinsic.TextureNumLayers => p.layersOf(e),
		Intrinsic.TextureSampleCompare => p.compareOf(e, false),
		Intrinsic.TextureSampleCompareLevel => p.compareOf(e, true),
		Intrinsic.TextureSampleLevel | Intrinsic.TextureSampleBias | Intrinsic.TextureSampleGrad =>
			p.explicitSampleOf(e),
		Intrinsic.WorkgroupBarrier => WORKGROUP_BARRIER,
		Intrinsic.StorageBarrier => "memoryBarrierBuffer(); barrier()",
		Intrinsic.TextureBarrier => "memoryBarrierImage(); barrier()",
		Intrinsic.WorkgroupUniformLoad => p.expr(o[0]),
		Intrinsic.ArrayLength => p.converted(p.expr(o[0]) + ".length()", "int", e.type),
		Intrinsic.AtomicCompareExchangeWeak => p.es ? p.atomicText(e) :
			p.fail("AtomicCompareExchangeWeak outside a local's initializer: atomicCompSwap " +
				"returns only the old value"),
		_ => isAtomic(e.intrinsic) ? p.atomicText(e) :
			intrinsicName(e.intrinsic) + "(" + p.args(o) + ")",
	};
}

function constructText(this p: GlslPrinter, e: ShaderExpr): string {
	const t = e.type;
	const args = p.args(e.operands);
	if (t.kind == ShaderTypeKind.Struct) { return p.structNames[t.structIndex] + "(" + args + ")"; }
	if (t.kind == ShaderTypeKind.Array) {
		return p.typeName(t) + p.arraySuffix(t) + "(" + args + ")";
	}
	if (t.kind != ShaderTypeKind.Vector && t.kind != ShaderTypeKind.Matrix) {
		return p.fail("Construct of a " + t.kind.toString());
	}
	if (t.kind == ShaderTypeKind.Matrix && e.operands.length == 1 &&
		e.operands[0].type.kind == ShaderTypeKind.Scalar) {
		return p.fail("a matrix built from one scalar");
	}
	return p.typeName(t) + "(" + args + ")";
}

function resourceText(this p: GlslPrinter, index: int32): string {
	const r = p.module.resources[index];
	return match (r.kind) {
		ResourceKind.UniformBlock => p.fail("uniform block '" + r.name + "' read whole"),
		ResourceKind.StorageBuffer => p.resourceNames[index] + ".data",
		ResourceKind.StorageTexture => p.resourceNames[index],
		_ => p.fail(r.kind.toString() + " '" + r.name + "' outside a texture operation: GL " +
			"samples through combined samplers"),
	};
}

function expressionText(this p: GlslPrinter, e: ShaderExpr): string {
	return match (e.kind) {
		ExprKind.Literal => p.literalText(e),
		ExprKind.Local | ExprKind.Param | ExprKind.Constant | ExprKind.Workgroup |
			ExprKind.Private => p.declaredName(e),
		ExprKind.Io => p.ioText(e.index),
		ExprKind.Resource => p.resourceText(e.index),
		ExprKind.BlockMember => p.memberText(e),
		ExprKind.Unary => notOfVector(e) ? "not(" + p.expr(e.operands[0]) + ")" : p.unaryText(e),
		ExprKind.Binary => p.binaryText(e),
		ExprKind.Conditional => p.ternary(e.operands[0], e.operands[1], e.operands[2]),
		ExprKind.Call => p.functionNames[e.index] + "(" + p.args(e.operands) + ")",
		ExprKind.Intrinsic => p.intrinsicText(e),
		ExprKind.Construct => p.constructText(e),
		ExprKind.Convert => p.conversion(e),
		ExprKind.Field => p.fieldText(e),
		ExprKind.Swizzle => p.swizzled(e),
		ExprKind.Index => p.indexText(e),
	};
}

function builtinRead(this p: GlslPrinter, io: ShaderIo): [string, string] {
	const desktop = (name: string, typeText: string): [string, string] =>
		p.es ? [p.fail(io.builtin.toString() + ": GLSL ES 3.00 has no " + name), ""] :
			[name, typeText];
	return match (io.builtin) {
		Builtin.VertexIndex => ["gl_VertexID", "int"],
		Builtin.InstanceIndex => ["gl_InstanceID", "int"],
		Builtin.Position => p.stage == ShaderStage.Vertex ? ["gl_Position", "vec4"] :
			["gl_FragCoord", "vec4"],
		Builtin.FrontFacing => ["gl_FrontFacing", "bool"],
		Builtin.FragDepth => ["gl_FragDepth", "float"],
		Builtin.LocalInvocationId => ["gl_LocalInvocationID", "uvec3"],
		Builtin.LocalInvocationIndex => ["gl_LocalInvocationIndex", "uint"],
		Builtin.GlobalInvocationId => ["gl_GlobalInvocationID", "uvec3"],
		Builtin.WorkgroupId => ["gl_WorkGroupID", "uvec3"],
		Builtin.NumWorkgroups => ["gl_NumWorkGroups", "uvec3"],
		Builtin.SampleIndex => desktop("gl_SampleID", "int"),
		Builtin.PrimitiveIndex => desktop("gl_PrimitiveID", "int"),
		Builtin.SampleMask => desktop(io.direction == IoDirection.In ? "gl_SampleMaskIn[0]" :
			"gl_SampleMask[0]", "int"),
		Builtin.None => [p.fail("io '" + io.name + "' is no builtin"), ""],
	};
}

function ioText(this p: GlslPrinter, index: int32): string {
	const io = p.module.ios[index];
	if (io.stage != p.stage) {
		return p.fail("io '" + io.name + "' belongs to the " + io.stage.toString() + " stage");
	}
	if (io.builtin == Builtin.None) { return p.ioNames[index]; }
	const [name, typeText] = p.builtinRead(io);
	return p.converted(name, typeText, io.type);
}

function assignmentText(this p: GlslPrinter, s: ShaderStmt): string {
	const root = rootOf(s.target);
	if (root.kind == ExprKind.BlockMember) {
		return p.fail("uniform block '" + p.module.resources[root.index].name + "' written");
	}
	const io: ShaderIo | null = root.kind == ExprKind.Io ? p.module.ios[root.index] : null;
	if (io !== null && io.direction == IoDirection.In) {
		return p.fail("io '" + io.name + "' is a stage input, which GLSL only reads");
	}
	if (io !== null && io.builtin == Builtin.SampleMask) {
		if (s.target.kind != ExprKind.Io || s.assign != AssignOp.Set) {
			return p.fail("SampleMask written other than whole by '='");
		}
		return p.builtinRead(io)[0] + " = int(" + p.expr(s.expr) + ")";
	}
	const target = p.expr(s.target);
	return s.assign == AssignOp.Mod ? target + " = " + p.remainder(s.target, s.expr) :
		p.compound(target, s);
}

function interpolation(this p: GlslPrinter, io: ShaderIo): string {
	if (p.es && io.interpolation == Interpolation.Linear) {
		return p.fail("io '" + io.name + "' is linear, which GLSL ES 3.00 has not");
	}
	if (p.es && io.sampling == Sampling.Sample) {
		return p.fail("io '" + io.name + "' is per sample, which GLSL ES 3.00 has not");
	}
	return glslInterpolation(io.interpolation) + glslSampling(io.sampling);
}

function ioDeclarations(this p: GlslPrinter): string {
	const m = p.module;
	let text = "";
	let ordinals = [0, 0];
	for (let i = 0; i < m.ios.length; i++) {
		const io = m.ios[i];
		if (io.stage != p.stage || io.builtin != Builtin.None) { continue; }
		if (p.stage == ShaderStage.Compute) {
			return p.fail("compute io '" + io.name + "' is no builtin");
		}
		const way = io.direction == IoDirection.In ? 0 : 1;
		const location = ioLocation(io, ordinals[way]);
		ordinals[way] += 1;
		const varying = p.stage == ShaderStage.Vertex ? way == 1 : way == 0;
		const placed = !varying || !p.es ? "layout(location = " + String(location) + ") " : "";
		const storage = way == 0 ? "in " : "out ";
		text += placed + (varying ? p.interpolation(io) : "") + storage +
			p.declaration(io.type, p.ioNames[i]) + ";\n";
	}
	return text;
}

function slotOf(this p: GlslPrinter, index: int32): int32 {
	const found = p.slots.filter((s) => s.resource == index && s.texture < 0);
	if (found.length == 0 || found[0].nativeSlot < 0) {
		p.fail("resource '" + p.module.resources[index].name + "' has no GL slot");
		return -1;
	}
	return found[0].nativeSlot;
}

function combinedType(this p: GlslPrinter, pair: Pair): string {
	const t = p.module.resources[pair.texture].type;
	const prefix = vectorPrefix(t.scalar == ScalarKind.Bool ? ScalarKind.F32 : t.scalar);
	const shadow = p.isComparison(pair);
	const plain = (shape: string) =>
		shadow ? p.fail("comparison sampler pair '" + pair.name + "' on a " + t.shape.toString() +
			" texture") : prefix + "sampler" + shape;
	const desktop = (shape: string) => p.es ?
		p.fail("texture '" + p.module.resources[pair.texture].name + "' is " + t.shape.toString() +
			", which GLSL ES 3.00 has not (" + prefix + "sampler" + shape + ")") : plain(shape);
	return match (t.shape) {
		TextureShape.D1 => p.es ? plain("2D") : plain("1D"),
		TextureShape.D2 => plain("2D"),
		TextureShape.D2Array => plain("2DArray"),
		TextureShape.D3 => plain("3D"),
		TextureShape.Cube => plain("Cube"),
		TextureShape.CubeArray => desktop("CubeArray"),
		TextureShape.Depth2d => shadow ? "sampler2DShadow" : "sampler2D",
		TextureShape.Depth2dArray => shadow ? "sampler2DArrayShadow" : "sampler2DArray",
		TextureShape.DepthCube => shadow ? "samplerCubeShadow" : "samplerCube",
		TextureShape.Multisampled2d => desktop("2DMS"),
	};
}

function imageFormat(this p: GlslPrinter, format: TexelFormat): string {
	if (format == TexelFormat.Bgra8unorm) { return p.fail("bgra8unorm has no GLSL image format"); }
	return glslImageFormat(format);
}

function resourceDeclaration(this p: GlslPrinter, index: int32): string {
	const r = p.module.resources[index];
	const name = p.resourceNames[index];
	if (p.es && (r.kind == ResourceKind.StorageBuffer || r.kind == ResourceKind.StorageTexture)) {
		return p.fail(r.kind.toString() + " '" + r.name + "': GLSL ES 3.00 has no storage " +
			"resources");
	}
	return match (r.kind) {
		ResourceKind.UniformBlock => {
			const layout = uniformBlockLayout(p.module, index);
			if (!layout.ok) { return p.fail(layout.error); }
			const highp = p.es && p.stage == ShaderStage.Fragment ? "highp " : "";
			return "uniform " + highp + "vec4 " + p.blockNames[index] + "[" +
				String(layout.value.size / 16) + "];\n";
		},
		ResourceKind.Texture | ResourceKind.Sampler => "",
		ResourceKind.StorageBuffer => {
			const layout = storageElementLayout(p.module, index);
			if (!layout.ok) { return p.fail(layout.error); }
			return "layout(std430, binding = " + String(p.slotOf(index)) + ") " +
				glslAccessWord(r.access) + "buffer " + p.blockNames[index] + "\n{\n    " +
				p.structNames[r.type.element[0].structIndex] + " data[];\n} " + name + ";\n";
		},
		ResourceKind.StorageTexture => "layout(binding = " + String(p.slotOf(index)) +
			", " + p.imageFormat(r.type.format) + ") uniform " + glslAccessWord(r.type.access) +
			p.typeName(r.type) + " " + name + ";\n",
	};
}

function pairDeclaration(this p: GlslPrinter, pair: Pair): string {
	const unit = p.es ? "" : "layout(binding = " + String(pair.unit) + ") ";
	return unit + "uniform " + (p.es ? "highp " : "") + p.combinedType(pair) + " " + pair.name +
		";\n";
}

export enum GlslTarget {
	Glsl430,
	Glsl300es,
}

class EntryPrinter extends GlslPrinter {
	expr(e: ShaderExpr): string { return this.expressionText(e); }

	assignment(s: ShaderStmt): string { return this.assignmentText(s); }

	statement(s: ShaderStmt): void {
		if (s.kind == StmtKind.Let && isUniformLoad(s.expr)) {
			this.fencedLoad(s, WORKGROUP_BARRIER);
			return;
		}
		const exchange = s.expr.kind == ExprKind.Intrinsic &&
			s.expr.intrinsic == Intrinsic.AtomicCompareExchangeWeak;
		if (exchange && s.kind == StmtKind.Let && !this.es) {
			this.exchangeLet(s);
			return;
		}
		if (exchange && s.kind == StmtKind.Call) {
			this.emit(this.atomicText(s.expr) + ";");
			return;
		}
		super.statement(s);
	}
}

function claimPairs(this p: EntryPrinter): void {
	let units: string[] = [];
	for (const s of p.slots) {
		if (s.texture < 0) { continue; }
		if (!units.includes(s.nativeName)) { units.push(s.nativeName); }
		if (s.stage == p.stage) {
			const pair: Pair = {
				texture: s.texture,
				sampler: s.resource,
				name: p.claimFixed(s.nativeName, "combined sampler"),
				unit: units.indexOf(s.nativeName) as int32,
			};
			p.pairs.push(pair);
		}
	}
}

function claimIos(this p: EntryPrinter): void {
	const ios = p.module.ios;
	let varyingNames = ios.filter((io) => io.stage == ShaderStage.Vertex &&
		io.direction == IoDirection.In && io.builtin == Builtin.None).map((io) => io.name);
	for (let i = 0; i < ios.length; i++) {
		const io = ios[i];
		if (io.stage != p.stage || io.builtin != Builtin.None) { continue; }
		const varying = io.stage == ShaderStage.Vertex ? io.direction == IoDirection.Out :
			io.stage == ShaderStage.Fragment && io.direction == IoDirection.In;
		p.ioNames[i] = varying ? p.claimFixed(p.claim(varyingNames, io.name), "varying") :
			p.claimFixed(io.name, "io");
	}
}

function claimNames(
	this p: EntryPrinter,
	parts: EntryParts,
	reads: Reads,
	entryFunction: int32,
): void {
	const m = p.module;
	for (const s of parts.structs) { p.claimStruct(s); }
	for (const r of parts.resources) {
		if (m.resources[r].kind == ResourceKind.UniformBlock) { continue; }
		p.resourceNames[r] = p.claim(p.globals, m.resources[r].name);
		if (m.resources[r].kind == ResourceKind.StorageBuffer) {
			p.blockNames[r] = p.claim(p.globals, m.resources[r].name + "_buffer");
		}
	}
	for (const c of parts.constants) {
		p.constantNames[c] = p.claim(p.globals, m.constants[c].name);
	}
	for (const w of reads.workgroups) {
		p.workgroupNames[w] = p.claim(p.globals, m.workgroups[w].name);
	}
	for (const v of reads.privates) {
		p.privateNames[v] = p.claim(p.globals, m.privates[v].name);
	}
	for (const f of parts.functions) {
		p.functionNames[f] = f == entryFunction ? "main" :
			p.claim(p.globals, m.functions[f].name);
	}
}

function exchangeRecords(this p: EntryPrinter, functions: int32[]): string {
	let text = "";
	for (const f of functions) {
		for (const v of p.module.functions[f].locals) {
			if (v.type.kind != ShaderTypeKind.ExchangeResult) { continue; }
			const slot = exchangeSlot(v.type.scalar);
			if (p.exchangeNames[slot] != "") { continue; }
			p.exchangeNames[slot] = p.claim(p.globals, slot == 0 ? "AtomicExchangeI32" :
				"AtomicExchangeU32");
			text += exchangeRecord(p.exchangeNames[slot], v.type.scalar) + "\n";
		}
	}
	return text;
}

function splitRecords(this p: EntryPrinter, functions: int32[]): string {
	let text = "";
	for (const t of splitResults(p.module, functions)) {
		if (p.es && t.kind == ShaderTypeKind.FrexpResult) { continue; }
		const record = p.claim(p.globals, splitStructName(t));
		const helper = p.claim(p.globals, splitHelperName(t));
		p.splits.push(t);
		p.splitStructs.push(record);
		p.splitHelpers.push(helper);
		const [half, other] = p.splitTypes(t);
		const call = t.kind == ShaderTypeKind.ModfResult ? "modf" : "frexp";
		const members = [half + " " + splitMember(t, 0), other + " " + splitMember(t, 1)];
		text += recordText(record, members) + "\n" + record + " " + helper + "(" + half +
			" arg)\n{\n    " + other + " other;\n    " + half + " part = " + call +
			"(arg, other);\n    return " + record + "(part, other);\n}\n\n";
	}
	return text;
}

function section(text: string): string { return text == "" ? "" : text + "\n"; }

function headText(this p: EntryPrinter, entry: ShaderEntry): string {
	const precision = p.es && entry.stage == ShaderStage.Fragment ?
		"precision highp float;\nprecision highp int;\n" : "";
	if (entry.stage != ShaderStage.Compute) { return precision + "\n"; }
	const axes = ["x", "y", "z"];
	return "\nlayout(" + entry.workgroupSize.map((n, i) => "local_size_" + axes[i] + " = " +
		String(n)).join(", ") + ") in;\n\n";
}

function declarationsText(this p: EntryPrinter, parts: EntryParts, reads: Reads): string {
	const m = p.module;
	const constants = parts.constants.map((c) => "const " +
		p.declaration(m.constants[c].type, p.constantNames[c]) + " = " +
		p.expr(m.constants[c].value) + ";\n").join("");
	const resources = parts.resources.map((r) => p.resourceDeclaration(r)).join("") +
		p.pairs.map((pair) => p.pairDeclaration(pair)).join("");
	const ios = p.ioDeclarations();
	const workgroups = reads.workgroups.map((w) => "shared " +
		p.declaration(m.workgroups[w].type, p.workgroupNames[w]) + ";\n").join("");
	const privates = reads.privates.map((v) => p.declaration(m.privates[v].type,
		p.privateNames[v]) + " = " + p.expr(zeroOf(m.privates[v].type)) + ";\n").join("");
	return section(constants) + section(resources) + section(ios) + section(workgroups) +
		section(privates);
}

// A uniform block is one `vec4 <block>[size / 16]` and each texture-sampler pair one combined
// sampler, both bound by name (src/webgpu/gl/backend.ms resolveUniforms, resolveTextureUnits).
export function printGlsl(
	source: ShaderModule,
	entryIndex: int32,
	slots: BindingSlot[],
	target: GlslTarget,
): Result<string, string> {
	const demoted = demotedDiscards(source, entryIndex);
	if (!demoted.ok) { return Result.err("printGlsl: " + demoted.error); }
	const m = demoted.value;
	const printable = printableEntry(m, entryIndex);
	if (!printable.ok) { return Result.err("printGlsl: " + printable.error); }
	const reads = printable.value;
	const entry = m.entries[entryIndex];
	const es = target == GlslTarget.Glsl300es;
	if (es && entry.stage == ShaderStage.Compute) {
		return Result.err("printGlsl: entry '" + entry.name + "' is compute, which GLSL ES 3.00 " +
			"has not");
	}
	const parts = entryParts(m, entryIndex, reads, [ResourceKind.UniformBlock,
		ResourceKind.StorageBuffer, ResourceKind.StorageTexture], true);

	let p = new EntryPrinter();
	p.over(m, entry.stage);
	p.es = es;
	p.slots = slots;
	p.claimFixed("main", "entry");
	p.claimPairs();
	for (const r of parts.resources) {
		if (m.resources[r].kind != ResourceKind.UniformBlock) { continue; }
		p.blockNames[r] = p.claimFixed(m.resources[r].name, "uniform block");
		const layout = uniformBlockLayout(m, r);
		if (!layout.ok) { return Result.err("printGlsl: " + layout.error); }
		p.blockOffsets[r] = layout.value.offsets;
	}
	p.claimIos();
	p.claimNames(parts, reads, entry.functionIndex);
	const results = p.exchangeRecords(parts.functions) + p.splitRecords(parts.functions);
	const structs = parts.structs.map((s) => p.structText(s)).join("");
	const declarations = p.declarationsText(parts, reads);
	const bodies = parts.functions.map((f) => p.functionText(f)).join("\n");
	if (p.error != "") { return Result.err(p.error); }
	const levels = p.levelUniforms.map((n) => "uniform highp int " + n + ";\n").join("");
	return Result.ok((es ? "#version 300 es\n" : "#version 430\n") + levels + p.headText(entry) +
		structs + results + declarations + bodies);
}
