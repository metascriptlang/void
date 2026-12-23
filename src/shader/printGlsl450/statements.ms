import {
	AssignOp,
	ExprKind,
	Intrinsic,
	IoDirection,
	ShaderStmt,
	ShaderTypeKind,
	StmtKind,
	isUniformLoad,
} from "../ir";
import { exchangeSlot } from "../spelling";
import { assignOperator } from "../print/shaderPrinter";
import { opening } from "./conditions";
import { Glsl450, broken, ioName, typeName } from "./dialect";
import { atomicText, expr, value } from "./expressions";

function exchangeLet(this p: Glsl450, s: ShaderStmt, indent: string): string {
	const name = p.localNames[p.fn][s.local];
	const slot = exchangeSlot(s.expr.operands[0].type.scalar);
	const args = s.expr.operands.map((a) => p.expr(a));
	return indent + p.exchangeNames[slot] + " " + name + " = " + p.exchangeNames[slot] + "(" +
		p.value(s.expr.operands[1]) + ", false);\n" + indent + name + " = " +
		p.exchangeMakers[slot] + "(" + name + ".old_value, atomicCompSwap(" + args[0] + ", " +
		name + ".old_value, " + args[2] + "));\n";
}

function simple(this p: Glsl450, s: ShaderStmt): string {
	if (s.kind == StmtKind.Let) {
		const local = p.module.functions[p.fn].locals[s.local];
		return p.typeName(local.type) + " " + p.localNames[p.fn][s.local] + " = " +
			p.value(s.expr);
	}
	if (s.kind == StmtKind.Call) { return p.expr(s.expr); }
	const target = p.expr(s.target);
	if (s.assign == AssignOp.Increment || s.assign == AssignOp.Decrement) {
		return target + assignOperator(s.assign);
	}
	return target + " " + assignOperator(s.assign) + " " +
		(s.target.kind == ExprKind.Io ? p.expr(s.expr) : p.value(s.expr));
}

export function statements(this p: Glsl450, list: ShaderStmt[], indent: string): string {
	return list.map((s) => p.stmt(s, indent)).join("");
}

function branches(this p: Glsl450, s: ShaderStmt, indent: string): string {
	const inner = indent + "    ";
	const out = "if (" + p.value(s.expr) + ") {\n" + p.statements(s.body, inner) + indent + "}";
	const other = s.otherwise;
	if (other.length == 0) { return out; }
	if (other.length == 1 && other[0].kind == StmtKind.If) {
		return out + " else " + p.branches(other[0], indent);
	}
	const list = other.length == 1 && other[0].kind == StmtKind.Block ? other[0].body : other;
	return out + " else {\n" + p.statements(list, inner) + indent + "}";
}

function caseText(this p: Glsl450, labels: string[], body: ShaderStmt[], indent: string): string {
	const inner = indent + "    ";
	let text = indent + labels.join(" ") + " {\n" + p.statements(body, inner);
	const last = body.length > 0 ? body[body.length - 1].kind : StmtKind.Block;
	if (last != StmtKind.Return && last != StmtKind.Continue) { text += inner + "break;\n"; }
	return text + indent + "}\n";
}

function switchText(this p: Glsl450, s: ShaderStmt, indent: string): string {
	let text = indent + "switch (" + p.value(s.expr) + ") {\n";
	for (const arm of s.cases) {
		let labels: string[] = arm.isDefault ? ["default:"] : [];
		for (const label of arm.labels) { labels.push("case " + p.value(label) + ":"); }
		text += p.caseText(labels, arm.body, indent + "    ");
	}
	return text + indent + "}\n";
}

function outputName(this p: Glsl450): string {
	for (let i = 0; i < p.module.ios.length; i++) {
		const io = p.module.ios[i];
		if (io.stage == p.entry.stage && io.direction == IoDirection.Out) { return p.ioName(i); }
	}
	broken("the entry returns a value and has no output");
}

function stmt(this p: Glsl450, s: ShaderStmt, indent: string): string {
	const inner = indent + "    ";
	const exchange = s.expr.kind == ExprKind.Intrinsic &&
		s.expr.intrinsic == Intrinsic.AtomicCompareExchangeWeak;
	if (s.kind == StmtKind.Let && isUniformLoad(s.expr)) {
		return indent + "barrier();\n" + indent + p.simple(s) + ";\n" + indent + "barrier();\n";
	}
	if (exchange && s.kind == StmtKind.Let) { return p.exchangeLet(s, indent); }
	if (exchange && s.kind == StmtKind.Call) {
		return indent + atomicText(s.expr, s.expr.operands.map((a) => p.expr(a))) + ";\n";
	}
	return match (s.kind) {
		StmtKind.Block => indent + "{\n" + p.statements(s.body, inner) + indent + "}\n",
		StmtKind.FeatureIf => opening(s.condition) + "\n" + p.statements(s.body, indent) +
			(s.otherwise.length > 0 ? "#else\n" + p.statements(s.otherwise, indent) : "") +
			"#endif\n",
		StmtKind.If => indent + p.branches(s, indent) + "\n",
		StmtKind.While => indent + "while (" + p.value(s.expr) + ") {\n" +
			p.statements(s.body, inner) + indent + "}\n",
		StmtKind.For => indent + "for (" + p.simple(s.init[0]) + "; " + p.value(s.expr) + "; " +
			p.simple(s.update[0]) + ") {\n" + p.statements(s.body, inner) + indent + "}\n",
		StmtKind.Switch => p.switchText(s, indent),
		StmtKind.Break => indent + "break;\n",
		StmtKind.Continue => indent + "continue;\n",
		StmtKind.Discard => indent + "discard;\n",
		StmtKind.Return => p.fn != p.entry.functionIndex ?
			indent + "return " + p.value(s.expr) + ";\n" :
			s.expr.type.kind == ShaderTypeKind.Void ? indent + "return;\n" :
			indent + p.outputName() + " = " + p.value(s.expr) + ";\n" + indent + "return;\n",
		StmtKind.Let | StmtKind.Assign | StmtKind.Call => indent + p.simple(s) + ";\n",
	};
}
