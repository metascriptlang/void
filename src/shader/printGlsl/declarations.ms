import { ResourceKind, ScalarKind, ShaderStage, TexelFormat, TextureShape } from "../ir";
import { storageElementLayout, uniformBlockLayout } from "../layout";
import { glslAccessWord, glslImageFormat, vectorPrefix } from "../spelling";
import { GlslPrinter, Pair } from "./glslPrinter";
import { isComparison } from "./textures";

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

export function resourceDeclaration(this p: GlslPrinter, index: int32): string {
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

export function pairDeclaration(this p: GlslPrinter, pair: Pair): string {
	const unit = p.es ? "" : "layout(binding = " + String(pair.unit) + ") ";
	return unit + "uniform " + (p.es ? "highp " : "") + p.combinedType(pair) + " " + pair.name +
		";\n";
}
