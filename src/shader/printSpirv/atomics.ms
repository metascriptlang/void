import { Intrinsic, ScalarKind, ShaderExpr } from "../ir";
import { Op, StorageClass } from "./instructions";
import { Spirv, fail, intConstant, scalarTypeId } from "./spirv";
import { typeId } from "./types";
import { emit, typed } from "./code";
import { isPlace, pointer } from "./places";

function controlBarrier(this p: Spirv, execution: int32, memory: int32, semantics: int32): int32 {
	p.emit(Op.ControlBarrier, [
		p.intConstant(ScalarKind.U32, execution),
		p.intConstant(ScalarKind.U32, memory),
		p.intConstant(ScalarKind.U32, semantics),
	]);
	return 0;
}

export function workgroupBarrier(this p: Spirv): int32 { return p.controlBarrier(2, 2, 264); }

export function storageBarrier(this p: Spirv): int32 { return p.controlBarrier(2, 1, 72); }

export function textureBarrier(this p: Spirv): int32 { return p.controlBarrier(2, 2, 2056); }

function atomicOpcode(op: Intrinsic, s: ScalarKind): Op | null {
	const signed = s == ScalarKind.I32;
	return match (op) {
		Intrinsic.AtomicAdd => Op.AtomicIAdd,
		Intrinsic.AtomicSub => Op.AtomicISub,
		Intrinsic.AtomicMax => signed ? Op.AtomicSMax : Op.AtomicUMax,
		Intrinsic.AtomicMin => signed ? Op.AtomicSMin : Op.AtomicUMin,
		Intrinsic.AtomicAnd => Op.AtomicAnd,
		Intrinsic.AtomicOr => Op.AtomicOr,
		Intrinsic.AtomicXor => Op.AtomicXor,
		Intrinsic.AtomicExchange => Op.AtomicExchange,
		_ => null,
	};
}

export function atomic(this p: Spirv, e: ShaderExpr): int32 {
	const op = e.intrinsic;
	const target = e.operands[0];
	if (!p.isPlace(target)) {
		return p.fail(op.toString() + " of a value that is no variable");
	}
	const place = p.pointer(target);
	const scope = p.intConstant(ScalarKind.U32, place.storage == StorageClass.Workgroup ? 2 : 1);
	const relaxed = p.intConstant(ScalarKind.U32, 0);
	const s = target.type.scalar;
	const type = p.scalarTypeId(s);
	const rest = e.operands.slice(1).map((a) => p.value(a));
	if (op == Intrinsic.AtomicLoad) {
		return p.typed(Op.AtomicLoad, type, [place.id, scope, relaxed]);
	}
	if (op == Intrinsic.AtomicStore) {
		p.emit(Op.AtomicStore, [place.id, scope, relaxed, rest[0]]);
		return 0;
	}
	if (op == Intrinsic.AtomicCompareExchangeWeak) {
		const old = p.typed(Op.AtomicCompareExchange, type,
			[place.id, scope, relaxed, relaxed, rest[1], rest[0]]);
		const exchanged = p.typed(Op.IEqual, p.scalarTypeId(ScalarKind.Bool), [old, rest[0]]);
		return p.typed(Op.CompositeConstruct, p.typeId(e.type), [old, exchanged]);
	}
	const opcode = atomicOpcode(op, s);
	if (opcode === null) { return p.fail(op.toString() + " is not printed yet"); }
	return p.typed(opcode, type, [place.id, scope, relaxed, rest[0]]);
}
