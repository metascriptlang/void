import { Access, ScalarKind, ShaderType, ShaderTypeKind, TexelFormat, TextureShape } from "../ir";
import { CompactPrinter, UPPER_LEFT, inverseName } from "../print/compactPrinter";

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

export abstract class WgslPrinter extends CompactPrinter {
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
