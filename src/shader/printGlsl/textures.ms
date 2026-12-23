import {
	ExprKind,
	Intrinsic,
	SamplerType,
	ScalarKind,
	ShaderExpr,
	ShaderType,
	ShaderTypeKind,
	TextureShape,
	hasOffset,
	isArrayTexture,
	sampleBase,
	texelScalar,
	vectorType,
} from "../ir";
import { withoutSamplers } from "../irWalk";
import { GL_LEVELS_SUFFIX, GL_SAMPLES_SUFFIX } from "../../webgpu/types.ms";
import { lanes } from "../print/shaderPrinter";
import { repeated } from "../print/allmanPrinter";
import { GlslPrinter, Pair } from "./glslPrinter";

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

export function isComparison(this p: GlslPrinter, pair: Pair): boolean {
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

export function sizeOf(this p: GlslPrinter, e: ShaderExpr): string {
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

export function levelsOf(this p: GlslPrinter, e: ShaderExpr): string {
	const pair = p.pairOf(e.operands[0], null);
	const count = p.es ? p.countUniform(pair.name + GL_LEVELS_SUFFIX) :
		"textureQueryLevels(" + pair.name + ")";
	return p.converted(count, "int", e.type);
}

export function layersOf(this p: GlslPrinter, e: ShaderExpr): string {
	const t = e.operands[0].type;
	if (t.kind == ShaderTypeKind.StorageTexture) {
		return p.converted("imageSize(" + p.expr(e.operands[0]) + ").z", "int", e.type);
	}
	const pair = p.pairOf(e.operands[0], null);
	return p.converted("textureSize(" + pair.name + ", 0).z", "int", e.type);
}

export function samplesOf(this p: GlslPrinter, e: ShaderExpr): string {
	if (e.type.scalar != ScalarKind.I32) { return p.fail("TextureNumSamples gives an i32"); }
	return p.countUniform(p.pairOf(e.operands[0], null).name + GL_SAMPLES_SUFFIX);
}

export function loadOf(this p: GlslPrinter, e: ShaderExpr): string {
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

export function sampleOf(this p: GlslPrinter, e: ShaderExpr): string {
	const pair = p.pairOf(e.operands[0], e.operands[1]);
	return narrowed((hasOffset(e) ? "textureOffset(" : "texture(") + pair.name + ", " +
		p.sampledAt(e) + p.offsetTail(e) + ")", e.type);
}

export function explicitSampleOf(this p: GlslPrinter, e: ShaderExpr): string {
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

export function compareOf(this p: GlslPrinter, e: ShaderExpr, level: boolean): string {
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

export function storeOf(this p: GlslPrinter, e: ShaderExpr): string {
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
