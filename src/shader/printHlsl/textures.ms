import {
	Intrinsic,
	ScalarKind,
	ShaderExpr,
	ShaderStage,
	ShaderTypeKind,
	TexelFormat,
	TextureShape,
	isArrayTexture,
	sampleBase,
	texelScalar,
} from "../ir";
import { withoutSamplers } from "../irWalk";
import { scalarName } from "../spelling";
import { lanes } from "../print/shaderPrinter";
import { HlslPrinter } from "./hlslPrinter";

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

export function countOf(this p: HlslPrinter, e: ShaderExpr, wanted: string): string {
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

export function sizeOf(this p: HlslPrinter, e: ShaderExpr): string {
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

export function samplesOf(this p: HlslPrinter, e: ShaderExpr): string {
	const name = p.sizeQuery("textureSamples", { type: p.typeName(e.operands[0].type),
		parameter: "t", level: "", outs: ["width", "height", "samples"], result: "uint",
		returned: "samples" });
	return p.converted(name + "(" + p.expr(e.operands[0]) + ")", "uint", e.type);
}

export function lengthOf(this p: HlslPrinter, e: ShaderExpr): string {
	const name = p.sizeQuery("arrayLength", { type: p.bufferType(e.operands[0].index),
		parameter: "b", level: "", outs: ["count", "stride"], result: "uint", returned: "count" });
	return p.converted(name + "(" + p.expr(e.operands[0]) + ")", "uint", e.type);
}

export function loadOf(this p: HlslPrinter, e: ShaderExpr): string {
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

export function sampleOf(this p: HlslPrinter, e: ShaderExpr): string {
	const at = p.sampleCoordinates(e);
	const offset = p.offsetTail(e);
	return p.stage == ShaderStage.Fragment ? p.sampled(e, "Sample", at + offset) :
		p.sampled(e, "SampleLevel", at + ", 0.0" + offset);
}

export function explicitSampleOf(this p: HlslPrinter, e: ShaderExpr): string {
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

export function compareOf(this p: HlslPrinter, e: ShaderExpr, method: string): string {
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

export function storeOf(this p: HlslPrinter, e: ShaderExpr): string {
	const value = p.storedValue(e);
	if (value === null) { return ""; }
	const o = e.operands;
	const width = texelWidth(o[0].type.format);
	const rows = value.type.kind == ShaderTypeKind.Vector ? value.type.rows : 1;
	const written = width < rows ? p.operand(value) + "." + lanes(0, width) : p.expr(value);
	return p.operand(o[0]) + "[" + p.storageAt(o) + "] = " + written;
}
