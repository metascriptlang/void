import {
	Intrinsic,
	ScalarKind,
	ShaderExpr,
	ShaderType,
	ShaderTypeKind,
	TextureShape,
	hasOffset,
	isArrayTexture,
	isDepthShape,
	sampleBase,
	texelScalar,
} from "../ir";
import { vectorPrefix } from "../spelling";
import { Glsl450, broken } from "./dialect";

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

export function sampled(e: ShaderExpr, args: string[], name: string): string {
	const texture = e.operands[0].type;
	const layered = isArrayTexture(texture);
	const at = layered ? "vec3(" + args[2] + ", float(" + args[3] + "))" : args[2];
	const call = name + offsetSuffix(e) + "(" + combinedSampler(texture, args) + ", " + at;
	if (e.intrinsic == Intrinsic.TextureSample) { return call + offsetTail(e, args) + ")"; }
	return call + ", " + explicitTail(e, args, layered ? 4 : 3) + ")" +
		(isDepthShape(texture.shape) ? ".x" : "");
}

export function imageAt(e: ShaderExpr, args: string[]): string {
	return e.operands[0].type.shape == TextureShape.D2Array ?
		"ivec3(" + args[1] + ", " + args[2] + ")" : args[1];
}

export function fetched(this p: Glsl450, e: ShaderExpr, all: string[]): string {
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

export function imageName(t: ShaderType): string {
	return vectorPrefix(texelScalar(t.format)) + match (t.shape) {
		TextureShape.D2Array => "image2DArray",
		TextureShape.D3 => "image3D",
		TextureShape.D2 => "image2D",
		TextureShape.D1 => "image1D",
		_ => { broken("a storage texture of shape " + t.shape.toString()); },
	};
}

export function compared(e: ShaderExpr, args: string[]): string {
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
