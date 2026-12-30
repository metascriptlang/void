import { BinaryOp, ScalarKind, ShaderExpr, ShaderType, ShaderTypeKind } from "../ir";
import { binaryOperator } from "../spelling";
import { CpuWriter } from "./cpuWriter";
import { Leaf, binaryNode, computedLeaf, literalLeaf } from "./leaf";

export function wide(value: Leaf[], i: int32): Leaf {
	return value.length == 1 ? value[0] : value[i];
}

function isTest(op: BinaryOp): boolean {
	return (
		op == BinaryOp.Equal ||
		op == BinaryOp.NotEqual ||
		op == BinaryOp.Less ||
		op == BinaryOp.LessEqual ||
		op == BinaryOp.Greater ||
		op == BinaryOp.GreaterEqual
	);
}

export function combined(p: CpuWriter, op: BinaryOp, a: Leaf, b: Leaf): Leaf {
	return computedLeaf(
		isTest(op) ? ScalarKind.Bool : a.scalar,
		binaryNode(binaryOperator(op), p.use(a), p.use(b), p.at),
	);
}

// Lane by lane, a scalar side against every lane of the other.
export function applied(p: CpuWriter, op: BinaryOp, a: Leaf[], b: Leaf[]): Leaf[] {
	const left = b.length > a.length ? p.heldAll(a) : a;
	const right = a.length > b.length ? p.heldAll(b) : b;
	const out: Leaf[] = [];
	for (let i = 0; i < Math.max(a.length, b.length); i++) {
		out.push(combined(p, op, wide(left, i), wide(right, i)));
	}
	return out;
}

export function dotOf(p: CpuWriter, a: Leaf[], b: Leaf[]): Leaf {
	let sum = combined(p, BinaryOp.Mul, a[0], b[0]);
	for (let i = 1; i < a.length; i++) {
		sum = combined(p, BinaryOp.Add, sum, combined(p, BinaryOp.Mul, a[i], b[i]));
	}
	return sum;
}

function matrixProduct(p: CpuWriter, a: Leaf[], at: ShaderType, b: Leaf[], bt: ShaderType): Leaf[] {
	const left = p.heldAll(a);
	const right = p.heldAll(b);
	if (at.kind == ShaderTypeKind.Vector) {
		const out: Leaf[] = [];
		for (let c = 0; c < bt.columns; c++) {
			out.push(dotOf(p, left, right.slice(c * bt.rows, (c + 1) * bt.rows)));
		}
		return out;
	}
	const columns = bt.kind == ShaderTypeKind.Matrix ? bt.columns : 1;
	const out: Leaf[] = [];
	for (let c = 0; c < columns; c++) {
		for (let r = 0; r < at.rows; r++) {
			const row: Leaf[] = [];
			for (let k = 0; k < at.columns; k++) {
				row.push(left[k * at.rows + r]);
			}
			out.push(dotOf(p, row, right.slice(c * at.columns, (c + 1) * at.columns)));
		}
	}
	return out;
}

function guarded(p: CpuWriter, e: ShaderExpr): Leaf[] {
	const both = e.binary == BinaryOp.LogicalAnd;
	const first = p.value(e.operands[0])[0];
	let second: Leaf = first;
	const steps = p.within(() => {
		second = p.value(e.operands[1])[0];
	});
	if (steps.length == 0) {
		return [combined(p, e.binary, first, second)];
	}
	const result = p.variable(literalLeaf(ScalarKind.Bool, both ? 0.0 : 1.0));
	const rest = p.within(() => {
		for (const step of steps) {
			p.out.push(step);
		}
		p.store(result, second);
	});
	p.branch(p.use(first), both ? rest : [], both ? [] : rest);
	return [result];
}

export function binaryValue(p: CpuWriter, e: ShaderExpr): Leaf[] {
	if (e.binary == BinaryOp.LogicalAnd || e.binary == BinaryOp.LogicalOr) {
		return guarded(p, e);
	}
	const at = e.operands[0].type;
	const bt = e.operands[1].type;
	const matrix = at.kind == ShaderTypeKind.Matrix || bt.kind == ShaderTypeKind.Matrix;
	const scaled = at.kind == ShaderTypeKind.Scalar || bt.kind == ShaderTypeKind.Scalar;
	const a = p.value(e.operands[0]);
	const b = p.value(e.operands[1]);
	if (matrix && !scaled && e.binary == BinaryOp.Mul) {
		return matrixProduct(p, a, at, b, bt);
	}
	return applied(p, e.binary, a, b);
}
