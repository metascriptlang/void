import {
	Access,
	ExprKind,
	ScalarKind,
	ShaderExpr,
	ShaderType,
	ShaderTypeKind,
	TextureShape,
	sameShaderType,
	texelScalar,
} from "../ir";
import { exchangeSlot, scalarName, splitStructName } from "../spelling";
import { CompactPrinter, UPPER_LEFT } from "../print/compactPrinter";
import { FORCE_INLINE, exchangeSuffix, inverseHelper } from "./helpers";

export class Threaded {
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

export const THREADGROUP_BARRIER = "threadgroup_barrier(mem_flags::mem_threadgroup)";

export abstract class MslPrinter extends CompactPrinter {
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
