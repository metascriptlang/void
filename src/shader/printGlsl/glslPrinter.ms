import {
	ExprKind,
	ScalarKind,
	ShaderExpr,
	ShaderModule,
	ShaderStage,
	ShaderType,
	ShaderTypeKind,
	TextureShape,
	sameShaderType,
	texelScalar,
} from "../ir";
import { BindingSlot } from "../layout";
import { GL_TARGET_ROWS } from "../../webgpu/types.ms";
import { innermost } from "../irWalk";
import { exchangeSlot, glslFunctions, glslKeywords, scalarName, vectorPrefix } from "../spelling";
import { AllmanPrinter } from "../print/allmanPrinter";
import { glslLegacyFunctions, isTypeName } from "./reservedWords";

export struct Pair {
	texture: int32;
	sampler: int32;
	name: string;
	unit: int32;
}

export const WORKGROUP_BARRIER = "memoryBarrierShared(); barrier()";

export abstract class GlslPrinter extends AllmanPrinter {
	es: boolean = false;
	slots: BindingSlot[] = [];
	// The level- and sample-count uniforms (GL_LEVELS_SUFFIX, GL_SAMPLES_SUFFIX) the program reads,
	// declared once each.
	levelUniforms: string[] = [];
	readsTargetRows: boolean = false;
	// gl_FragCoord with its rows counted from the top, a global that main fills; "" while unread.
	pixelPosition: string = "";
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

	targetRows(member: string): string {
		this.readsTargetRows = true;
		return GL_TARGET_ROWS + "." + member;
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
