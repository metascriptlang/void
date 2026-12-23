import {
	Builtin,
	ExprKind,
	IoDirection,
	ResourceKind,
	ScalarKind,
	ShaderExpr,
	ShaderIo,
	ShaderStage,
	ShaderTypeKind,
	vectorType,
} from "../ir";
import { Op, StorageClass } from "./instructions";
import { Spirv, fail, intConstant, pointerTypeId } from "./spirv";
import { typeId } from "./types";
import { emit, localVariable, typed } from "./code";

export class Place {
	id: int32 = 0;
	base: int32 = 0;
	storage: StorageClass = StorageClass.UniformConstant;
	indices: int32[] = [];
}

function hoistedMember(e: ShaderExpr): boolean {
	return e.kind == ExprKind.BlockMember && e.type.kind == ShaderTypeKind.Matrix &&
		e.type.rows == 2;
}

function loadHoisted(this p: Spirv, e: ShaderExpr): int32 {
	const structIndex = p.module.resources[e.index].type.structIndex;
	const at = p.structSlots[structIndex][e.member];
	const column = vectorType(ScalarKind.F32, 2);
	let columns: int32[] = [];
	for (let c: int32 = 0; c < e.type.columns; c++) {
		const place = p.typed(Op.AccessChain,
			p.pointerTypeId(StorageClass.Uniform, p.typeId(column)),
			[p.resourceVars[e.index], p.intConstant(ScalarKind.I32, at + c)]);
		columns.push(p.typed(Op.Load, p.typeId(column), [place]));
	}
	return p.typed(Op.CompositeConstruct, p.typeId(e.type), columns);
}

export function isPlace(this p: Spirv, e: ShaderExpr): boolean {
	return match (e.kind) {
		ExprKind.Local | ExprKind.Param | ExprKind.Io | ExprKind.Workgroup | ExprKind.Private |
			ExprKind.BlockMember => true,
		ExprKind.Resource => p.module.resources[e.index].kind == ResourceKind.StorageBuffer,
		ExprKind.Field | ExprKind.Index => p.isPlace(e.operands[0]) &&
			!hoistedMember(e.operands[0]),
		ExprKind.Swizzle => e.components.length == 1 && p.isPlace(e.operands[0]) &&
			!hoistedMember(e.operands[0]),
		ExprKind.Literal | ExprKind.Constant | ExprKind.Unary | ExprKind.Binary |
			ExprKind.Conditional | ExprKind.Call | ExprKind.Intrinsic | ExprKind.Construct |
			ExprKind.Convert => false,
	};
}

function ioPlace(this p: Spirv, index: int32): Place {
	const io = p.module.ios[index];
	if (io.stage != p.stage) {
		p.fail("io '" + io.name + "' belongs to the " + io.stage.toString() + " stage");
	}
	const place = placeAt(p.ioVars[index], turnsRead(io) ? StorageClass.Private :
		io.direction == IoDirection.In ? StorageClass.Input : StorageClass.Output);
	return io.builtin == Builtin.SampleMask ? place.into(p.intConstant(ScalarKind.I32, 0)) : place;
}

function placeAt(base: int32, storage: StorageClass): Place {
	let place = new Place();
	place.base = base;
	place.storage = storage;
	return place;
}

function into(this place: Place, index: int32): Place {
	place.indices.push(index);
	return place;
}

function placeOf(this p: Spirv, e: ShaderExpr): Place {
	const o = e.operands;
	return match (e.kind) {
		ExprKind.Local => placeAt(p.localVars[e.index], StorageClass.Function),
		ExprKind.Param => placeAt(p.paramVars[e.index], StorageClass.Function),
		ExprKind.Io => p.ioPlace(e.index),
		ExprKind.Workgroup => placeAt(p.workgroupVars[e.index], StorageClass.Workgroup),
		ExprKind.Private => placeAt(p.privateVars[e.index], StorageClass.Private),
		ExprKind.BlockMember => placeAt(p.resourceVars[e.index], StorageClass.Uniform)
			.into(p.intConstant(ScalarKind.I32,
				p.structSlots[p.module.resources[e.index].type.structIndex][e.member])),
		ExprKind.Resource => placeAt(p.resourceVars[e.index], StorageClass.StorageBuffer)
			.into(p.intConstant(ScalarKind.I32, 0)),
		ExprKind.Field => p.placeOf(o[0]).into(p.intConstant(ScalarKind.I32, e.index)),
		ExprKind.Index => p.placeOf(o[0]).into(p.value(o[1])),
		ExprKind.Swizzle => p.placeOf(o[0]).into(p.intConstant(ScalarKind.I32, e.components[0])),
		ExprKind.Literal | ExprKind.Constant | ExprKind.Unary | ExprKind.Binary |
			ExprKind.Conditional | ExprKind.Call | ExprKind.Intrinsic | ExprKind.Construct |
			ExprKind.Convert => {
			p.fail("a " + e.kind.toString() + " is no variable");
			return new Place();
		},
	};
}

export function pointer(this p: Spirv, e: ShaderExpr): Place {
	let place = p.placeOf(e);
	if (place.storage == StorageClass.Workgroup && e.type.kind == ShaderTypeKind.Array) {
		place.id = p.fail("a workgroup array used whole: read or write one element at a time");
		return place;
	}
	place.id = place.indices.length == 0 ? place.base : p.typed(Op.AccessChain,
		p.pointerTypeId(place.storage, p.typeId(e.type)), [place.base].concat(place.indices));
	return place;
}

export function load(this p: Spirv, e: ShaderExpr): int32 {
	if (hoistedMember(e)) { return p.loadHoisted(e); }
	const place = p.pointer(e);
	return p.typed(Op.Load, p.typeId(e.type), [place.id]);
}

export function extracted(this p: Spirv, e: ShaderExpr): int32 {
	const base = e.operands[0];
	const whole = p.value(base);
	const type = p.typeId(e.type);
	if (e.kind == ExprKind.Field) { return p.typed(Op.CompositeExtract, type, [whole, e.index]); }
	if (e.kind == ExprKind.Swizzle) {
		if (e.components.length == 1) {
			return p.typed(Op.CompositeExtract, type, [whole, e.components[0]]);
		}
		return p.typed(Op.VectorShuffle, type, [whole, whole].concat(e.components));
	}
	const at = e.operands[1];
	if (at.kind == ExprKind.Literal) {
		return p.typed(Op.CompositeExtract, type, [whole, at.value as int32]);
	}
	const index = p.value(at);
	if (base.type.kind == ShaderTypeKind.Vector) {
		return p.typed(Op.VectorExtractDynamic, type, [whole, index]);
	}
	const spill = p.localVariable(base.type);
	p.emit(Op.Store, [spill, whole]);
	const element = p.typed(Op.AccessChain, p.pointerTypeId(StorageClass.Function, type),
		[spill, index]);
	return p.typed(Op.Load, type, [element]);
}

export function turnsRead(io: ShaderIo): boolean {
	return io.builtin == Builtin.Position && io.stage == ShaderStage.Fragment;
}
