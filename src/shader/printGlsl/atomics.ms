import { Intrinsic, ScalarKind, ShaderExpr, ShaderStmt } from "../ir";
import { glslAtomicName, scalarName } from "../spelling";
import { GlslPrinter } from "./glslPrinter";

// GLSL 4.30 has no atomic load or store, so a load is an add of 0 and a store an exchange.
export function atomicText(this p: GlslPrinter, e: ShaderExpr): string {
	if (p.es) { return p.fail(e.intrinsic.toString() + " has no GLSL ES 3.00 form"); }
	const o = e.operands;
	const value = match (e.intrinsic) {
		Intrinsic.AtomicLoad => o[0].type.scalar == ScalarKind.U32 ? "0u" : "0",
		Intrinsic.AtomicSub => "-" + p.operand(o[1]),
		Intrinsic.AtomicStore | Intrinsic.AtomicAdd | Intrinsic.AtomicMax | Intrinsic.AtomicMin |
			Intrinsic.AtomicAnd | Intrinsic.AtomicOr | Intrinsic.AtomicXor |
			Intrinsic.AtomicExchange | Intrinsic.AtomicCompareExchangeWeak => p.args(o.slice(1)),
		_ => p.fail(e.intrinsic.toString() + " is no GLSL atomic expression"),
	};
	return glslAtomicName(e.intrinsic) + "(" + p.expr(o[0]) + ", " + value + ")";
}

export function exchangeLet(this p: GlslPrinter, s: ShaderStmt): void {
	const name = p.locals[s.local];
	const o = s.expr.operands;
	const compare = p.claim(p.scope, "compare");
	p.emit(scalarName(o[0].type.scalar) + " " + compare + " = " + p.expr(o[1]) + ";");
	p.emit(p.typeName(s.expr.type) + " " + name + ";");
	p.emit(name + ".old_value = atomicCompSwap(" + p.expr(o[0]) + ", " + compare + ", " +
		p.expr(o[2]) + ");");
	p.emit(name + ".exchanged = " + name + ".old_value == " + compare + ";");
}
