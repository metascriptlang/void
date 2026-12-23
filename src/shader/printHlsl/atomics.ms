import { Intrinsic, ShaderExpr } from "../ir";
import { scalarName } from "../spelling";
import { HlslPrinter } from "./hlslPrinter";

function interlockedName(this p: HlslPrinter, op: Intrinsic): string {
	return match (op) {
		Intrinsic.AtomicLoad | Intrinsic.AtomicAdd | Intrinsic.AtomicSub => "InterlockedAdd",
		Intrinsic.AtomicMax => "InterlockedMax",
		Intrinsic.AtomicMin => "InterlockedMin",
		Intrinsic.AtomicAnd => "InterlockedAnd",
		Intrinsic.AtomicOr => "InterlockedOr",
		Intrinsic.AtomicXor => "InterlockedXor",
		Intrinsic.AtomicStore | Intrinsic.AtomicExchange => "InterlockedExchange",
		_ => p.fail(op.toString() + " has no Interlocked spelling"),
	};
}

function compareExchange(this p: HlslPrinter, e: ShaderExpr, result: string): void {
	const o = e.operands;
	const place = p.expr(o[0]);
	if (result == "") {
		p.emit("InterlockedCompareStore(" + place + ", " + p.expr(o[1]) + ", " + p.expr(o[2]) +
			");");
		return;
	}
	const compare = p.temporary("compare");
	p.emit(scalarName(o[0].type.scalar) + " " + compare + " = " + p.expr(o[1]) + ";");
	p.emit(p.typeName(e.type) + " " + result + ";");
	p.emit("InterlockedCompareExchange(" + place + ", " + compare + ", " + p.expr(o[2]) + ", " +
		result + ".old_value);");
	p.emit(result + ".exchanged = " + result + ".old_value == " + compare + ";");
}

// Interlocked* hands the old value back through an out parameter,
// so an atomic is a statement of its own, a load is an add of 0 and a store an exchange.
export function atomicStatement(this p: HlslPrinter, e: ShaderExpr, result: string): void {
	const op = e.intrinsic;
	if (op == Intrinsic.AtomicCompareExchangeWeak) {
		p.compareExchange(e, result);
		return;
	}
	const o = e.operands;
	const place = p.expr(o[0]);
	const value = match (op) {
		Intrinsic.AtomicLoad => "0",
		Intrinsic.AtomicSub => "-" + p.operand(o[1]),
		_ => p.expr(o[1]),
	};
	let old = result;
	if (old == "" && (op == Intrinsic.AtomicStore || op == Intrinsic.AtomicExchange)) {
		old = p.temporary("exchanged");
		p.emit(scalarName(o[0].type.scalar) + " " + old + ";");
	}
	p.emit(p.interlockedName(op) + "(" + place + ", " + value + (old == "" ? "" : ", " + old) +
		");");
}
