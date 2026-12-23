import {
	BinaryOp,
	ExprKind,
	ScalarKind,
	ShaderExpr,
	ShaderType,
	ShaderTypeKind,
	UnaryOp,
} from "../ir";
import { binaryOperator, componentCompare, splitMember } from "../spelling";
import { ShaderPrinter, isNone } from "./shaderPrinter";

export const UPPER_LEFT = "upperLeft3x3";

export function inverseName(n: int32): string { return "inverse" + String(n) + "x" + String(n); }

function isIdentifier(name: string): boolean {
	if (name == "" || name == "_" || name.startsWith("__")) { return false; }
	for (let i = 0; i < name.length; i++) {
		const c = name.charCodeAt(i);
		const letter = (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95;
		if (!letter && !(i > 0 && c >= 48 && c <= 57)) { return false; }
	}
	return true;
}

export abstract class CompactPrinter extends ShaderPrinter {
	upperLeft: boolean = false;
	inverses: int32[] = [];

	abstract scalarText(s: ScalarKind): string;
	abstract upperLeftText(): string;
	abstract inverseText(n: int32): string;
	abstract unusedValue(): string;

	emit(text: string): void { this.lines.push("  ".repeat(this.depth) + text); }

	open(head: string): void {
		this.emit(head == "" ? "{" : head + " {");
		this.depth += 1;
	}

	otherwise(): void {
		this.depth -= 1;
		this.open("} else");
	}

	claim(taken: string[], name: string): string {
		if (!isIdentifier(name)) {
			return this.fail("'" + name + "' is no " + this.language() + " identifier");
		}
		return super.claim(taken, name);
	}

	claimDeclarations(fixed: string[]): void {
		const m = this.module;
		this.globals = fixed.concat([UPPER_LEFT, inverseName(2), inverseName(3), inverseName(4)]);
		for (let i = 0; i < m.structs.length; i++) { this.claimStruct(i as int32); }
		this.constantNames = m.constants.map((c) => this.claim(this.globals, c.name));
		this.resourceNames = m.resources.map((r) => this.claim(this.globals, r.name));
		this.ioNames = m.ios.map((io) => io.stage == this.stage ?
			this.claim(this.globals, io.name) : "");
		this.functionNames = m.functions.map((f) => this.claim(this.globals, f.name));
		this.workgroupNames = m.workgroups.map((w) => this.claim(this.globals, w.name));
	}

	callText(e: ShaderExpr): string {
		return (e.kind == ExprKind.Call || isNone(e) ? "" : this.unusedValue()) + this.expr(e);
	}

	texelName(s: ScalarKind): string {
		return s == ScalarKind.Bool ? this.fail("a texture of bool texels") : this.scalarText(s);
	}

	unaryText(e: ShaderExpr): string {
		const inner = e.operands[0];
		const op = match (e.unary) {
			UnaryOp.Negate => "-",
			UnaryOp.Not => inner.type.scalar == ScalarKind.Bool ? "!" : "~",
		};
		return "(" + op + this.expr(inner) + ")";
	}

	infix(e: ShaderExpr, op: BinaryOp): string {
		return "(" + this.expr(e.operands[0]) + " " + binaryOperator(op) + " " +
			this.expr(e.operands[1]) + ")";
	}

	componentCompareText(e: ShaderExpr): string {
		return this.infix(e, componentCompare(e.intrinsic));
	}

	binaryText(e: ShaderExpr): string {
		const text = this.infix(e, e.binary);
		const operandKind = e.operands[0].type.kind;
		const whole = (e.binary == BinaryOp.Equal || e.binary == BinaryOp.NotEqual) &&
			e.type.kind == ShaderTypeKind.Scalar;
		if (!whole || operandKind == ShaderTypeKind.Scalar) { return text; }
		if (operandKind != ShaderTypeKind.Vector) {
			return this.fail("'" + binaryOperator(e.binary) + "' on a " + operandKind.toString());
		}
		return (e.binary == BinaryOp.Equal ? "all" : "any") + text;
	}

	memberName(t: ShaderType, member: int32): string {
		return match (t.kind) {
			ShaderTypeKind.ExchangeResult => member == 0 ? "old_value" : "exchanged",
			ShaderTypeKind.ModfResult | ShaderTypeKind.FrexpResult => splitMember(t, member),
			ShaderTypeKind.Struct => this.fieldNames[t.structIndex][member],
			_ => this.fail("a field of a " + t.kind.toString()),
		};
	}

	upperLeftCall(e: ShaderExpr): string {
		this.upperLeft = true;
		return UPPER_LEFT + "(" + this.expr(e.operands[0]) + ")";
	}

	inverseCall(e: ShaderExpr): string {
		const n = e.type.rows;
		if (!this.inverses.includes(n)) { this.inverses.push(n); }
		return inverseName(n) + "(" + this.expr(e.operands[0]) + ")";
	}

	matrixHelpers(): string[] {
		let texts: string[] = [];
		if (this.upperLeft) { texts.push(this.upperLeftText()); }
		this.inverses.sort((a, b) => a - b);
		for (const n of this.inverses) { texts.push(this.inverseText(n)); }
		return texts;
	}
}
