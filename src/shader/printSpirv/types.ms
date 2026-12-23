import {
	ScalarKind,
	ShaderType,
	ShaderTypeKind,
	TexelFormat,
	TextureShape,
	isArrayTexture,
	isDepthShape,
	predeclaredMemberType,
	texelScalar,
	vectorType,
} from "../ir";
import { Capability, Decoration, Op, inst, stringWords } from "./instructions";
import {
	Spirv,
	cached,
	declared,
	decorate,
	fail,
	intConstant,
	matrixTypeId,
	memberDecorate,
	name,
	need,
	scalarTypeId,
	vectorTypeId,
} from "./spirv";

export const STD140 = 1;
export const STD430 = 2;

function strideOf(this p: Spirv, t: ShaderType): int32 {
	return match (t.kind) {
		ShaderTypeKind.Scalar => t.scalar == ScalarKind.Bool ? 0 : 4,
		ShaderTypeKind.Atomic => 4,
		ShaderTypeKind.Vector => t.scalar == ScalarKind.Bool ? 0 : t.rows == 2 ? 8 : 16,
		ShaderTypeKind.Matrix => t.columns * (t.rows == 2 ? 8 : 16),
		ShaderTypeKind.Struct => p.structSizes[t.structIndex],
		ShaderTypeKind.Void | ShaderTypeKind.Array | ShaderTypeKind.RuntimeArray |
			ShaderTypeKind.Texture | ShaderTypeKind.Sampler | ShaderTypeKind.StorageTexture |
			ShaderTypeKind.ExchangeResult | ShaderTypeKind.ModfResult |
			ShaderTypeKind.FrexpResult => 0,
	};
}

export function arrayTypeId(this p: Spirv, element: int32, length: int32, stride: int32): int32 {
	const count = p.intConstant(ScalarKind.U32, length);
	const key = "a" + String(element) + ":" + String(count) + ":" + String(stride);
	const held = p.cached(key);
	if (held != 0) { return held; }
	const id = p.declared(key, Op.TypeArray, [element, count]);
	if (stride > 0) { p.decorate(id, Decoration.ArrayStride, [stride]); }
	return id;
}

function runtimeArrayTypeId(this p: Spirv, element: ShaderType): int32 {
	const inner = p.typeId(element);
	const stride = p.strideOf(element);
	const key = "r" + String(inner) + ":" + String(stride);
	const held = p.cached(key);
	if (held != 0) { return held; }
	const id = p.declared(key, Op.TypeRuntimeArray, [inner]);
	if (stride > 0) { p.decorate(id, Decoration.ArrayStride, [stride]); }
	return id;
}

function isHoisted(this p: Spirv, structIndex: int32, t: ShaderType): boolean {
	return p.structRules[structIndex] == STD140 && t.kind == ShaderTypeKind.Matrix && t.rows == 2;
}

function structTypeId(this p: Spirv, index: int32): int32 {
	const key = "s" + String(index);
	const held = p.cached(key);
	if (held != 0) { return held; }
	const s = p.module.structs[index];
	const rule = p.structRules[index];
	let members: int32[] = [];
	let slots: int32[] = [];
	for (const f of s.members) {
		slots.push(members.length as int32);
		if (p.isHoisted(index, f.type)) {
			const column = p.typeId(vectorType(ScalarKind.F32, 2));
			for (let c: int32 = 0; c < f.type.columns; c++) { members.push(column); }
		} else {
			members.push(p.typeId(f.type));
		}
	}
	p.structSlots[index] = slots;
	const id = p.declared(key, Op.TypeStruct, members);
	p.name(id, s.name);
	for (let k: int32 = 0; k < s.members.length; k++) {
		const t = s.members[k].type;
		const at = slots[k];
		if (p.isHoisted(index, t)) {
			for (let c: int32 = 0; c < t.columns; c++) {
				const columnName = s.members[k].name + "_col" + String(c);
				inst(p.names, Op.MemberName, [id, at + c].concat(stringWords(columnName)));
				p.memberDecorate(id, at + c, Decoration.Offset,
					[p.structOffsets[index][k] + 8 * c]);
			}
			continue;
		}
		inst(p.names, Op.MemberName, [id, at].concat(stringWords(s.members[k].name)));
		if (rule == 0) { continue; }
		p.memberDecorate(id, at, Decoration.Offset, [p.structOffsets[index][k]]);
		const own = t.kind == ShaderTypeKind.Array ? t.element[0] : t;
		if (own.kind == ShaderTypeKind.Matrix) {
			p.memberDecorate(id, at, Decoration.ColMajor, []);
			p.memberDecorate(id, at, Decoration.MatrixStride, [own.rows == 2 ? 8 : 16]);
		}
	}
	return id;
}

function imageTypeId(this p: Spirv, operands: int32[]): int32 {
	return p.declared("i" + operands.map((n) => String(n)).join(","), Op.TypeImage, operands);
}

function textureTypeId(this p: Spirv, t: ShaderType): int32 {
	if (t.scalar == ScalarKind.Bool) { return p.fail("a texture of bool texels"); }
	const dim = match (t.shape) {
		TextureShape.D1 => 0,
		TextureShape.D2 | TextureShape.D2Array | TextureShape.Depth2d | TextureShape.Depth2dArray |
			TextureShape.Multisampled2d => 1,
		TextureShape.D3 => 2,
		TextureShape.Cube | TextureShape.CubeArray | TextureShape.DepthCube => 3,
	};
	if (t.shape == TextureShape.CubeArray) { p.need(Capability.SampledCubeArray); }
	if (t.shape == TextureShape.D1) { p.need(Capability.Sampled1D); }
	return p.imageTypeId([
		p.scalarTypeId(t.scalar),
		dim,
		isDepthShape(t.shape) ? 1 : 0,
		isArrayTexture(t) ? 1 : 0,
		t.shape == TextureShape.Multisampled2d ? 1 : 0,
		1,
		0,
	]);
}

function imageFormat(f: TexelFormat): int32 {
	return match (f) {
		TexelFormat.Rgba8unorm => 4,
		TexelFormat.Rgba8snorm => 5,
		TexelFormat.Rgba8uint => 32,
		TexelFormat.Rgba8sint => 23,
		TexelFormat.Rgba16uint => 31,
		TexelFormat.Rgba16sint => 22,
		TexelFormat.Rgba16float => 2,
		TexelFormat.Rgba32uint => 30,
		TexelFormat.Rgba32sint => 21,
		TexelFormat.Rgba32float => 1,
		TexelFormat.R32float => 3,
		TexelFormat.R32uint => 33,
		TexelFormat.R32sint => 24,
		TexelFormat.Rg32float => 6,
		TexelFormat.Rg32uint => 35,
		TexelFormat.Rg32sint => 25,
		TexelFormat.Bgra8unorm => 0,
	};
}

function storageTextureTypeId(this p: Spirv, t: ShaderType): int32 {
	const format = imageFormat(t.format);
	if (t.format == TexelFormat.Rg32float || t.format == TexelFormat.Rg32uint ||
		t.format == TexelFormat.Rg32sint) {
		p.need(Capability.StorageImageExtendedFormats);
	}
	const dim = match (t.shape) {
		TextureShape.D1 => 0,
		TextureShape.D2 | TextureShape.D2Array => 1,
		TextureShape.D3 => 2,
		TextureShape.Cube | TextureShape.CubeArray | TextureShape.Depth2d |
			TextureShape.Depth2dArray | TextureShape.DepthCube | TextureShape.Multisampled2d => -1,
	};
	if (dim < 0) { return p.fail("a storage texture of shape " + t.shape.toString()); }
	if (t.shape == TextureShape.D1) { p.need(Capability.Image1D); }
	return p.imageTypeId([
		p.scalarTypeId(texelScalar(t.format)),
		dim,
		0,
		isArrayTexture(t) ? 1 : 0,
		0,
		2,
		format,
	]);
}

function exchangeTypeId(this p: Spirv, s: ScalarKind): int32 {
	const members = [p.scalarTypeId(s), p.scalarTypeId(ScalarKind.Bool)];
	return p.declared("x" + String(members[0]), Op.TypeStruct, members);
}

function splitTypeId(this p: Spirv, t: ShaderType): int32 {
	const members = [p.typeId(predeclaredMemberType(t, 0)),
		p.typeId(predeclaredMemberType(t, 1))];
	return p.declared("r" + String(members[0]) + ":" + String(members[1]), Op.TypeStruct,
		members);
}

export function typeId(this p: Spirv, t: ShaderType): int32 {
	return match (t.kind) {
		ShaderTypeKind.Void => p.declared("void", Op.TypeVoid, []),
		ShaderTypeKind.Scalar | ShaderTypeKind.Atomic => p.scalarTypeId(t.scalar),
		ShaderTypeKind.Vector => p.vectorTypeId(t.scalar, t.rows),
		ShaderTypeKind.Matrix => p.matrixTypeId(t.columns, t.rows),
		ShaderTypeKind.Array => p.arrayTypeId(p.typeId(t.element[0]), t.length,
			p.strideOf(t.element[0])),
		ShaderTypeKind.RuntimeArray => p.runtimeArrayTypeId(t.element[0]),
		ShaderTypeKind.Struct => p.structTypeId(t.structIndex),
		ShaderTypeKind.Texture => p.textureTypeId(t),
		ShaderTypeKind.Sampler => p.declared("sampler", Op.TypeSampler, []),
		ShaderTypeKind.StorageTexture => p.storageTextureTypeId(t),
		ShaderTypeKind.ExchangeResult => p.exchangeTypeId(t.scalar),
		ShaderTypeKind.ModfResult | ShaderTypeKind.FrexpResult => p.splitTypeId(t),
	};
}

// Workgroup memory may not say how it is laid out (VUID-StandaloneSpirv-None-10684), so its
// arrays are types of their own, without a stride.
export function workgroupTypeId(this p: Spirv, t: ShaderType): int32 {
	return t.kind == ShaderTypeKind.Array ?
		p.arrayTypeId(p.workgroupTypeId(t.element[0]), t.length, 0) : p.typeId(t);
}

export function functionTypeId(this p: Spirv, result: int32, params: int32[]): int32 {
	return p.declared("f" + String(result) + ":" + params.map((n) => String(n)).join(","),
		Op.TypeFunction, [result].concat(params));
}
