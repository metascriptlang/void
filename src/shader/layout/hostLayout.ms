import { ResourceKind, ScalarKind, ShaderModule, ShaderType, ShaderTypeKind } from "../ir";
import { BlockMember } from "../blockMember";

enum LayoutRule {
	Std140,
	Std430,
}

export struct StructLayout {
	name: string;
	offsets: int32[];
	size: int32;
	align: int32;
}

const MAX_UNIFORM_BLOCK_BYTES = 65536;

function roundUp(n: int32, to: int32): int32 {
	return (n + to - 1) / to * to;
}

// The bytes a column of this many rows takes in a matrix, and the alignment of a vector of them.
export function columnStride(rows: int32): int32 {
	return rows == 2 ? 8 : 16;
}

function arrayAlign(m: ShaderModule, t: ShaderType, rule: LayoutRule): int32 {
	const [elementAlign, _elementSize] = extentOf(m, t.element[0], rule);
	return rule == LayoutRule.Std140 ? roundUp(elementAlign, 16) : elementAlign;
}

function arrayStride(m: ShaderModule, t: ShaderType, rule: LayoutRule): int32 {
	const [_elementAlign, elementSize] = extentOf(m, t.element[0], rule);
	return roundUp(elementSize, arrayAlign(m, t, rule));
}

export function uniformArrayStride(m: ShaderModule, t: ShaderType): int32 {
	return arrayStride(m, t, LayoutRule.Std140);
}

function extentOf(m: ShaderModule, t: ShaderType, rule: LayoutRule): [int32, int32] {
	match (t.kind) {
		ShaderTypeKind.Scalar | ShaderTypeKind.Atomic => { return [4, 4]; },
		ShaderTypeKind.Vector => { return [columnStride(t.rows), 4 * t.rows]; },
		ShaderTypeKind.Matrix => {
			const column = columnStride(t.rows);
			return [column, column * t.columns];
		},
		ShaderTypeKind.Array => {
			return [arrayAlign(m, t, rule), arrayStride(m, t, rule) * t.length];
		},
		ShaderTypeKind.Struct => {
			const s = structLayoutOf(m, t.structIndex, rule);
			return [s.align, s.size];
		},
		ShaderTypeKind.Void | ShaderTypeKind.RuntimeArray | ShaderTypeKind.Texture |
			ShaderTypeKind.Sampler | ShaderTypeKind.StorageTexture | ShaderTypeKind.ExchangeResult |
			ShaderTypeKind.ModfResult | ShaderTypeKind.FrexpResult => {
			throw new Error("internal: " + t.kind.toString() + " has no host layout");
		},
	}
}

export function workgroupBytes(m: ShaderModule, t: ShaderType): int32 {
	return extentOf(m, t, LayoutRule.Std430)[1];
}

function structLayoutOf(m: ShaderModule, structIndex: int32, rule: LayoutRule): StructLayout {
	const s = m.structs[structIndex];
	let offsets: int32[] = [];
	let align = 1;
	let end = 0;
	for (const f of s.members) {
		const [memberAlign, memberSize] = extentOf(m, f.type, rule);
		const offset = roundUp(end, memberAlign);
		offsets.push(offset);
		end = offset + memberSize;
		align = memberAlign > align ? memberAlign : align;
	}
	if (rule == LayoutRule.Std140) { align = roundUp(align, 16); }
	return { name: s.name, offsets, size: roundUp(end, align), align };
}

function typeName(t: ShaderType): string {
	return match (t.kind) {
		ShaderTypeKind.Scalar => t.scalar.toString(),
		ShaderTypeKind.Vector => t.scalar.toString() + "x" + String(t.rows),
		ShaderTypeKind.Matrix => "mat" + String(t.columns) + "x" + String(t.rows),
		_ => t.kind.toString(),
	};
}

function isVec4OrMat4(t: ShaderType): boolean {
	return t.kind == ShaderTypeKind.Vector && t.rows == 4 ||
		t.kind == ShaderTypeKind.Matrix && t.columns == 4 && t.rows == 4;
}

// A uniform block reaches GL as one `vec4 <block>[size / 16]`, so a member that is not float has no
// place in it.
export function uniformBlockLayout(m: ShaderModule, resourceIndex: int32):
	Result<StructLayout, string> {
	const r = m.resources[resourceIndex];
	const owner = "uniform block '" + r.name + "'";
	if (r.kind != ResourceKind.UniformBlock || r.type.kind != ShaderTypeKind.Struct) {
		return Result.err(owner + " is no uniform block of a struct");
	}
	for (const f of m.structs[r.type.structIndex].members) {
		const own = f.type.kind == ShaderTypeKind.Array ? f.type.element[0] : f.type;
		const fits = own.kind == ShaderTypeKind.Scalar || own.kind == ShaderTypeKind.Vector ||
			own.kind == ShaderTypeKind.Matrix;
		if (!fits) {
			return Result.err(owner + ": member '" + f.name + "' is a " + typeName(own) +
				"; a uniform block member is a scalar, vector or matrix");
		}
		if (own.scalar != ScalarKind.F32) {
			return Result.err(owner + ": member '" + f.name + "' is " + typeName(own) +
				", and GL carries a uniform block as float vec4s only");
		}
		if (f.type.kind == ShaderTypeKind.Array && !isVec4OrMat4(own)) {
			return Result.err(owner + ": member '" + f.name + "' is an array of " +
				typeName(own) + "; an array member holds F32x4 or mat4x4");
		}
	}
	const layout = structLayoutOf(m, r.type.structIndex, LayoutRule.Std140);
	if (layout.size > MAX_UNIFORM_BLOCK_BYTES) {
		return Result.err(owner + " is " + String(layout.size) + " bytes; a uniform buffer " +
			"binding holds at most " + String(MAX_UNIFORM_BLOCK_BYTES) + " bytes (WebGPU's " +
			"default, D3D11's 4096 vec4s)");
	}
	return Result.ok(layout);
}

// Each member of a uniform block as its float offset and float count in the block the printers lay
// out, so a writer's offsets are read off the same layout.
export function blockMembers(m: ShaderModule, resourceIndex: int32): Result<BlockMember[], string> {
	const layout = uniformBlockLayout(m, resourceIndex);
	if (!layout.ok) { return Result.err(layout.error); }
	const r = m.resources[resourceIndex];
	const members = m.structs[r.type.structIndex].members;
	let out: BlockMember[] = [];
	for (let i = 0; i < members.length; i++) {
		const [_align, size] = extentOf(m, members[i].type, LayoutRule.Std140);
		out.push({ block: r.name, name: members[i].name, offset: layout.value.offsets[i] / 4,
			count: size / 4 });
	}
	return Result.ok(out);
}

function storageMemberError(m: ShaderModule, t: ShaderType, path: string): string {
	match (t.kind) {
		ShaderTypeKind.Scalar | ShaderTypeKind.Vector => {
			return t.scalar == ScalarKind.Bool ? path + " is a bool, which has no host layout" : "";
		},
		ShaderTypeKind.Matrix | ShaderTypeKind.Atomic => { return ""; },
		ShaderTypeKind.Array => { return storageMemberError(m, t.element[0], path); },
		ShaderTypeKind.Struct => {
			for (const f of m.structs[t.structIndex].members) {
				const error = storageMemberError(m, f.type, path + "." + f.name);
				if (error != "") { return error; }
			}
			return "";
		},
		_ => {},
	}
	return path + " is a " + t.kind.toString() + ", which a storage buffer cannot hold";
}

export function storageElementLayout(m: ShaderModule, resourceIndex: int32):
	Result<StructLayout, string> {
	const r = m.resources[resourceIndex];
	const owner = "storage buffer '" + r.name + "'";
	if (r.kind != ResourceKind.StorageBuffer || r.type.kind != ShaderTypeKind.RuntimeArray ||
		r.type.element[0].kind != ShaderTypeKind.Struct) {
		return Result.err(owner + " is no runtime array of a struct");
	}
	const element = r.type.element[0];
	const error = storageMemberError(m, element, owner + " element");
	if (error != "") { return Result.err(error); }
	return Result.ok(structLayoutOf(m, element.structIndex, LayoutRule.Std430));
}
