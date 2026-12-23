import {
	Access,
	ExprKind,
	ScalarKind,
	ShaderExpr,
	ShaderFunction,
	ShaderModule,
	ShaderStage,
	ShaderType,
	ShaderTypeKind,
	TexelFormat,
	TextureShape,
} from "../ir";
import { BindingSlot } from "../layout";
import { innermost } from "../irWalk";
import { scalarName, splitMember, splitStructName } from "../spelling";
import { AllmanPrinter, exchangeRecord, recordText } from "../print/allmanPrinter";
import { hlslIntrinsics, hlslKeywords, isNumericTypeName } from "./reservedWords";

export function arraySuffix(t: ShaderType): string {
	return t.kind == ShaderTypeKind.Array ?
		"[" + String(t.length) + "]" + arraySuffix(t.element[0]) : "";
}

function textureTypeName(t: ShaderType): string {
	const texel = scalarName(t.scalar) + "4";
	return match (t.shape) {
		TextureShape.D1 => "Texture1D<" + texel + ">",
		TextureShape.D2 => "Texture2D<" + texel + ">",
		TextureShape.D2Array => "Texture2DArray<" + texel + ">",
		TextureShape.D3 => "Texture3D<" + texel + ">",
		TextureShape.Cube => "TextureCube<" + texel + ">",
		TextureShape.CubeArray => "TextureCubeArray<" + texel + ">",
		TextureShape.Depth2d => "Texture2D<float>",
		TextureShape.Depth2dArray => "Texture2DArray<float>",
		TextureShape.DepthCube => "TextureCube<float>",
		TextureShape.Multisampled2d => "Texture2DMS<" + texel + ">",
	};
}

function texelOf(format: TexelFormat): string {
	return match (format) {
		TexelFormat.Rgba8unorm => "unorm float4",
		TexelFormat.Rgba8snorm => "snorm float4",
		TexelFormat.Bgra8unorm => "unorm float4",
		TexelFormat.Rgba8uint | TexelFormat.Rgba16uint | TexelFormat.Rgba32uint => "uint4",
		TexelFormat.Rgba8sint | TexelFormat.Rgba16sint | TexelFormat.Rgba32sint => "int4",
		TexelFormat.Rgba16float | TexelFormat.Rgba32float => "float4",
		TexelFormat.R32float => "float",
		TexelFormat.R32uint => "uint",
		TexelFormat.R32sint => "int",
		TexelFormat.Rg32float => "float2",
		TexelFormat.Rg32uint => "uint2",
		TexelFormat.Rg32sint => "int2",
	};
}

export const GROUP_BARRIER = "GroupMemoryBarrierWithGroupSync()";

export function isMatrix(t: ShaderType): boolean { return t.kind == ShaderTypeKind.Matrix; }

export abstract class HlslPrinter extends AllmanPrinter {
	slots: BindingSlot[] = [];
	localsEver: string[] = [];
	memberNames: string[][] = [];
	memberColumns: string[][][] = [];
	helperKeys: string[] = [];
	helperBases: string[] = [];
	helperNames: string[] = [];
	helpers: string[] = [];

	printer(): string { return "printHlsl"; }

	language(): string { return "HLSL"; }

	over(m: ShaderModule, stage: ShaderStage): void {
		super.over(m, stage);
		this.reserved = hlslKeywords().concat(hlslIntrinsics());
		this.memberNames = m.resources.map((_r) => []);
		this.memberColumns = m.resources.map((_r) => []);
	}

	isReserved(name: string): boolean {
		return super.isReserved(name) || isNumericTypeName(name);
	}

	enter(f: ShaderFunction): void {
		super.enter(f);
		for (const n of this.params.concat(this.locals)) { this.localsEver.push(n); }
	}

	temporary(name: string): string {
		const named = this.claim(this.scope, name);
		this.localsEver.push(named);
		return named;
	}

	helper(key: string, name: string, write: (n: string) => string): string {
		const at = this.helperKeys.indexOf(key);
		if (at >= 0) { return this.helperNames[at]; }
		const base = this.helperBases.indexOf(name);
		const named = base >= 0 ? this.helperNames[base] : this.claimHelper(name);
		this.helperKeys.push(key);
		this.helperBases.push(name);
		this.helperNames.push(named);
		this.helpers.push(write(named));
		return named;
	}

	claimHelper(name: string): string {
		const named = this.claim(this.globals.concat(this.localsEver), name);
		this.globals.push(named);
		this.scope.push(named);
		return named;
	}

	exchangeResult(scalar: ScalarKind): string {
		const suffix = scalar == ScalarKind.I32 ? "I32" : "U32";
		return this.helper("exchange " + suffix, "AtomicExchange" + suffix, (n) =>
			exchangeRecord(n, scalar));
	}

	splitResult(t: ShaderType): string {
		const [first, second] = this.splitTypes(t);
		return this.helper("split " + splitStructName(t), splitStructName(t), (n) =>
			recordText(n, [first + " " + splitMember(t, 0), second + " " + splitMember(t, 1)]));
	}

	typeName(t: ShaderType): string {
		return match (t.kind) {
			ShaderTypeKind.Void => "void",
			ShaderTypeKind.Scalar => scalarName(t.scalar),
			ShaderTypeKind.Vector => scalarName(t.scalar) + String(t.rows),
			ShaderTypeKind.Matrix => "float" + String(t.columns) + "x" + String(t.rows),
			ShaderTypeKind.Array => this.typeName(innermost(t)),
			ShaderTypeKind.RuntimeArray => this.fail("a runtime array is only a storage buffer"),
			ShaderTypeKind.Struct => this.structNames[t.structIndex],
			ShaderTypeKind.Texture => textureTypeName(t),
			ShaderTypeKind.Sampler => "SamplerState",
			ShaderTypeKind.StorageTexture => match (t.shape) {
				TextureShape.D1 => "RWTexture1D<" + texelOf(t.format) + ">",
				TextureShape.D2 => "RWTexture2D<" + texelOf(t.format) + ">",
				TextureShape.D2Array => "RWTexture2DArray<" + texelOf(t.format) + ">",
				TextureShape.D3 => "RWTexture3D<" + texelOf(t.format) + ">",
				_ => this.fail("a storage texture of shape " + t.shape.toString()),
			},
			ShaderTypeKind.Atomic => scalarName(t.scalar),
			ShaderTypeKind.ExchangeResult => this.exchangeResult(t.scalar),
			ShaderTypeKind.ModfResult | ShaderTypeKind.FrexpResult => this.splitResult(t),
		};
	}

	bufferType(resource: int32): string {
		const r = this.module.resources[resource];
		return (r.access == Access.Read ? "StructuredBuffer<" : "RWStructuredBuffer<") +
			this.structNames[r.type.element[0].structIndex] + ">";
	}

	initializer(e: ShaderExpr): string {
		if (e.kind == ExprKind.Construct && e.type.kind == ShaderTypeKind.Array) {
			return "{ " + e.operands.map((o) => this.initializer(o)).join(", ") + " }";
		}
		return this.expr(e);
	}

	floatRemainder(a: ShaderExpr, b: ShaderExpr): string {
		return "fmod(" + this.expr(a) + ", " + this.expr(b) + ")";
	}

	declaration(t: ShaderType, name: string): string {
		const major = isMatrix(innermost(t)) ? "row_major " : "";
		return major + this.typeName(t) + " " + name + arraySuffix(t);
	}
}
