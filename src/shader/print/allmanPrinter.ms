import {
	ExprKind,
	ResourceKind,
	ScalarKind,
	ShaderCase,
	ShaderExpr,
	ShaderModule,
	ShaderStage,
	ShaderStmt,
	ShaderType,
	ShaderTypeKind,
	StmtKind,
	TextureShape,
	UnaryOp,
	hasOffset,
	isArrayTexture,
	offsetOf,
	vectorType,
} from "../ir";
import { constantsInOrder, entryStructs, functionOrder, hasEffect, ofKinds } from "../irWalk";
import { Reads } from "../specialize";
import { floatText, isIntMin, pointed, scalarName, splitMember } from "../spelling";
import { ShaderPrinter, isNone, isScalarKind, swizzleText } from "./shaderPrinter";

export struct EntryParts {
	functions: int32[];
	structs: int32[];
	constants: int32[];
	resources: int32[];
}

export function entryParts(
	m: ShaderModule,
	entryIndex: int32,
	reads: Reads,
	kinds: ResourceKind[],
	skipBlockMembers: boolean,
): EntryParts {
	const entry = m.entries[entryIndex];
	let functions: int32[] = [];
	functionOrder(m, entry.functionIndex, [], functions);
	return {
		functions,
		structs: entryStructs(m, functions, reads.resources, reads.constants, entry.stage,
			skipBlockMembers),
		constants: constantsInOrder(m, reads.constants),
		resources: ofKinds(m, reads.resources, kinds),
	};
}

export function repeated(text: string, count: int32): string {
	let parts: string[] = [];
	for (let i = 0; i < count; i++) { parts.push(text); }
	return parts.join(", ");
}

export function scalarLiteral(s: ScalarKind, v: float64): string {
	return match (s) {
		ScalarKind.F32 => pointed(floatText(v)),
		ScalarKind.I32 => isIntMin(s, v) ? "(-2147483647 - 1)" : String(v as int64),
		ScalarKind.U32 => String(v as int64) + "u",
		ScalarKind.Bool => v != 0.0 ? "true" : "false",
	};
}

export function recordText(name: string, members: string[]): string {
	return "struct " + name + "\n{\n" + members.map((m) => "    " + m + ";\n").join("") + "};\n";
}

export function exchangeRecord(name: string, scalar: ScalarKind): string {
	return recordText(name, [scalarName(scalar) + " old_value", "bool exchanged"]);
}

function breaksOut(stmts: ShaderStmt[]): boolean {
	return stmts.some((s) => s.kind == StmtKind.Break || (s.kind == StmtKind.Block ||
		s.kind == StmtKind.If) && (breaksOut(s.body) || breaksOut(s.otherwise)));
}

export abstract class AllmanPrinter extends ShaderPrinter {
	effects: int32[] = [];

	abstract declaration(t: ShaderType, name: string): string;
	abstract floatRemainder(a: ShaderExpr, b: ShaderExpr): string;

	over(m: ShaderModule, stage: ShaderStage): void {
		super.over(m, stage);
		this.effects = m.functions.map((_f) => 0);
	}

	emit(text: string): void { this.lines.push("    ".repeat(this.depth) + text); }

	open(head: string): void {
		if (head != "") { this.emit(head); }
		this.emit("{");
		this.depth += 1;
	}

	otherwise(): void {
		this.close();
		this.open("else");
	}

	arms(cases: ShaderCase[]): void {
		for (const arm of cases) {
			for (const label of arm.labels) { this.emit("case " + this.expr(label) + ":"); }
			if (arm.isDefault) { this.emit("default:"); }
			if (breaksOut(arm.body)) {
				this.fail("a break inside a switch case, which " + this.language() +
					" reads as leaving the switch");
			}
			this.open("");
			this.statements(arm.body);
			this.emit("break;");
			this.close();
		}
	}

	initializer(e: ShaderExpr): string { return this.expr(e); }

	letText(s: ShaderStmt): string {
		const head = this.declaration(this.fn.locals[s.local].type, this.locals[s.local]);
		return isNone(s.expr) ? head : head + " = " + this.initializer(s.expr);
	}

	resultType(t: ShaderType): string { return this.typeName(t); }

	functionText(index: int32): string {
		const f = this.module.functions[index];
		this.enter(f);
		if (f.result.kind == ShaderTypeKind.Array) {
			return this.fail("function '" + f.name + "' returns an array");
		}
		const params = f.params.map((x, i) => this.declaration(x.type, this.params[i]));
		return this.resultType(f.result) + " " + this.functionNames[index] + "(" +
			params.join(", ") + ")\n{\n" + this.bodyText(f.body) + "}\n";
	}

	structText(index: int32): string {
		return recordText(this.structNames[index], this.module.structs[index].members.map((f, i) =>
			this.declaration(f.type, this.fieldNames[index][i]))) + "\n";
	}

	operand(e: ShaderExpr): string {
		const text = this.expr(e);
		const compound = e.kind == ExprKind.Binary || e.kind == ExprKind.Unary ||
			e.kind == ExprKind.Conditional || text.startsWith("-");
		return compound ? "(" + text + ")" : text;
	}

	postfixBase(e: ShaderExpr): string {
		return e.kind == ExprKind.Literal ? "(" + this.expr(e) + ")" : this.operand(e);
	}

	converted(text: string, from: string, to: ShaderType): string {
		const target = this.typeName(to);
		return from == target ? text : target + "(" + text + ")";
	}

	unaryText(e: ShaderExpr): string {
		const inner = e.operands[0];
		const op = match (e.unary) {
			UnaryOp.Negate => "-",
			UnaryOp.Not => inner.type.scalar == ScalarKind.Bool ? "!" : "~",
		};
		return op + this.operand(inner);
	}

	remainder(a: ShaderExpr, b: ShaderExpr): string {
		if (isScalarKind(a.type, ScalarKind.F32)) { return this.floatRemainder(a, b); }
		if (isScalarKind(a.type, ScalarKind.U32)) {
			return this.operand(a) + " % " + this.operand(b);
		}
		return this.fail("'%' of " + a.type.scalar.toString() + ": " + this.language() +
			" leaves a negative operand undefined");
	}

	ternary(condition: ShaderExpr, yes: ShaderExpr, no: ShaderExpr): string {
		return this.operand(condition) + " ? " + this.operand(yes) + " : " + this.operand(no);
	}

	conversion(e: ShaderExpr): string {
		const t = e.type;
		if (t.kind != ShaderTypeKind.Scalar && t.kind != ShaderTypeKind.Vector) {
			return this.fail("Convert to a " + t.kind.toString());
		}
		return this.typeName(t) + "(" + this.expr(e.operands[0]) + ")";
	}

	fieldText(e: ShaderExpr): string {
		const base = e.operands[0];
		const member = match (base.type.kind) {
			ShaderTypeKind.ExchangeResult => e.index == 0 ? "old_value" : "exchanged",
			ShaderTypeKind.ModfResult | ShaderTypeKind.FrexpResult =>
				splitMember(base.type, e.index),
			ShaderTypeKind.Struct => this.fieldNames[base.type.structIndex][e.index],
			_ => this.fail("Field of a " + base.type.kind.toString()),
		};
		return this.postfixBase(base) + "." + member;
	}

	swizzled(e: ShaderExpr): string {
		return this.postfixBase(e.operands[0]) + "." + swizzleText(e.components);
	}

	anyEffect(list: ShaderExpr[]): boolean {
		return list.some((e) => hasEffect(this.module, this.effects, e));
	}

	sampleCoordinates(e: ShaderExpr): string {
		const t = e.operands[0].type;
		const at = this.expr(e.operands[2]);
		if (!isArrayTexture(t)) { return at; }
		const rows = t.shape == TextureShape.CubeArray ? 4 : 3;
		return this.typeName(vectorType(ScalarKind.F32, rows)) + "(" + at + ", float(" +
			this.expr(e.operands[3]) + "))";
	}

	offsetTail(e: ShaderExpr): string {
		return hasOffset(e) ? ", " + this.expr(offsetOf(e)) : "";
	}
}
