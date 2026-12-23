import {
	Access,
	Builtin,
	IoDirection,
	ResourceKind,
	SamplerType,
	SampleType,
	ShaderField,
	ShaderIo,
	ShaderResource,
	ShaderStage,
	TexelFormat,
	TextureShape,
} from "../ir";
import {
	glslAccessWord,
	glslImageFormat,
	glslInterpolation,
	glslSampling,
	vectorPrefix,
} from "../spelling";
import { Glsl450, broken, columnName, declared, isTwoRowMatrix, typeName } from "./dialect";
import { imageName } from "./textures";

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

export function resourceText(this p: Glsl450, r: ShaderResource): string {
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

export function ioText(this p: Glsl450, index: int32): string {
	const io = p.module.ios[index];
	const spelled = p.declared(io.type, p.ioNames[index]);
	if (io.direction == IoDirection.Out && io.stage == ShaderStage.Fragment) {
		return "layout(location=" + String(io.location) + ") out " + spelled + ";\n";
	}
	return glslInterpolation(io.interpolation) + glslSampling(io.sampling) +
		(io.direction == IoDirection.In ? "in " : "out ") + spelled + ";\n";
}

export function isVarying(io: ShaderIo): boolean {
	return io.builtin == Builtin.None && (io.stage == ShaderStage.Vertex ?
		io.direction == IoDirection.Out : io.direction == IoDirection.In);
}
