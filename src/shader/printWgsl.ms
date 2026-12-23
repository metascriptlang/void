import {
	ShaderCase,
	ShaderExpr,
	ShaderModule,
	ShaderStmt,
	ShaderTypeKind,
	StmtKind,
	isPredeclaredResult,
} from "./ir";
import { BindingSlot } from "./layout";
import { structOrder } from "./irWalk";
import { Reads, printableEntry } from "./specialize";
import { isNone } from "./print/shaderPrinter";
import { wgslReservedWords } from "./printWgsl/reservedWords";
import { hoistReason } from "./printWgsl/hoist";
import { WgslPrinter } from "./printWgsl/wgslPrinter";
import { expressionText } from "./printWgsl/expressions";
import {
	loopStatement,
	splitAssignment,
	splitsSwizzle,
	writtenParams,
} from "./printWgsl/statements";
import { resourceText, stageInterface, stageText } from "./printWgsl/stageInterface";

class EntryPrinter extends WgslPrinter {
	expr(e: ShaderExpr): string { return this.expressionText(e); }

	letText(s: ShaderStmt): string {
		const type = this.fn.locals[s.local].type;
		const inferred = isPredeclaredResult(type) && !isNone(s.expr);
		return "var " + this.locals[s.local] + (inferred ? "" : " : " + this.typeName(type)) +
			(isNone(s.expr) ? "" : " = " + this.expr(s.expr));
	}

	assignment(s: ShaderStmt): string { return this.compound(this.expr(s.target), s); }

	arms(cases: ShaderCase[]): void {
		for (const arm of cases) {
			let labels = arm.labels.map((l) => this.expr(l));
			if (arm.isDefault) { labels.push("default"); }
			this.open((arm.labels.length == 0 ? "default" : "case " + labels.join(", ")) + ":");
			this.statements(arm.body);
			this.close();
		}
		if (!cases.some((arm) => arm.isDefault)) { this.emit("default: {}"); }
	}

	forLoop(s: ShaderStmt): void { this.loopStatement(s); }

	statement(s: ShaderStmt): void {
		this.unhoistable = s.kind == StmtKind.While ? "in a loop condition" : hoistReason(s);
		if (splitsSwizzle(s)) {
			this.splitAssignment(s);
			return;
		}
		super.statement(s);
	}
}

function functionText(this p: EntryPrinter, index: int32): string {
	const f = p.module.functions[index];
	p.enter(f);
	let written: int32[] = [];
	writtenParams(f.body, written);
	let header: string[] = [];
	for (let i = 0; i < f.params.length; i++) {
		const type = p.typeName(f.params[i].type);
		if (!written.includes(i)) {
			header.push(p.params[i] + " : " + type);
			continue;
		}
		const incoming = p.claim(p.scope, f.params[i].name + "_in");
		header.push(incoming + " : " + type);
		p.emit("var " + p.params[i] + " : " + type + " = " + incoming + ";");
	}
	const body = p.bodyText(f.body);
	const result = f.result.kind == ShaderTypeKind.Void ? "" : " -> " + p.typeName(f.result);
	return "fn " + p.functionNames[index] + "(" + header.join(", ") + ")" + result + " {\n" +
		body + "}";
}

function recordText(name: string, members: string[]): string {
	return "struct " + name + " {\n" + members.map((m) => "  " + m + ",\n").join("") + "}";
}

function structDeclarations(this p: EntryPrinter, reads: Reads): string[] {
	const m = p.module;
	let reached = reads.structs.map((n) => n);
	for (const io of m.ios) {
		if (io.stage == p.stage) { structOrder(m, io.type, reached); }
	}
	let texts: string[] = [];
	for (let i = 0; i < m.structs.length; i++) {
		if (!reached.includes(i)) { continue; }
		texts.push(recordText(p.structNames[i], m.structs[i].members.map((f, k) =>
			p.fieldNames[i][k] + " : " + p.typeName(f.type))));
	}
	return texts;
}

function variableDeclarations(
	this p: EntryPrinter,
	reads: Reads,
	bindings: BindingSlot[],
): string[] {
	const m = p.module;
	let texts: string[] = [];
	for (let i = 0; i < m.constants.length; i++) {
		if (!reads.constants.includes(i)) { continue; }
		texts.push("const " + p.constantNames[i] + " : " + p.typeName(m.constants[i].type) + " = " +
			p.expr(m.constants[i].value) + ";");
	}
	let declared: int32[] = [];
	for (const s of bindings) {
		if (reads.resources.includes(s.resource) && !declared.includes(s.resource)) {
			declared.push(s.resource);
			texts.push(p.resourceText(s));
		}
	}
	for (const w of reads.workgroups) {
		texts.push("var<workgroup> " + p.workgroupNames[w] + " : " +
			p.typeName(m.workgroups[w].type) + ";");
	}
	for (const v of reads.privates) {
		texts.push("var<private> " + p.privateNames[v] + " : " + p.typeName(m.privates[v].type) +
			";");
	}
	return texts;
}

export function printWgsl(m: ShaderModule, entry: int32, bindings: BindingSlot[]):
	Result<string, string> {
	const printable = printableEntry(m, entry);
	if (!printable.ok) { return Result.err("printWgsl: " + printable.error); }
	const reads = printable.value;
	for (const index of reads.resources) {
		if (!bindings.some((s) => s.resource == index)) {
			return Result.err("printWgsl: resource '" + m.resources[index].name +
				"' has no binding slot");
		}
	}
	const e = m.entries[entry];

	let p = new EntryPrinter();
	p.over(m, e.stage);
	p.reserved = wgslReservedWords();
	p.claimDeclarations(["main_out"]);
	p.privateNames = m.privates.map((v) => p.claim(p.globals, v.name));

	let functions: string[] = [];
	for (let i = 0; i < m.functions.length; i++) {
		if (reads.functions.includes(i)) { functions.push(p.functionText(i)); }
	}
	const stage = p.stageInterface();
	const enables: string[] = p.primitiveIndex ? ["enable primitive_index;"] : [];
	const diagnostics: string[] = p.derivatives ? ["diagnostic(off, derivative_uniformity);"] : [];
	const structs = p.structDeclarations(reads);
	const variables = p.variableDeclarations(reads, bindings);
	const writes = stage.outputs.length > 0;
	const outputs: string[] = writes ? [recordText("main_out", stage.outputs)] : [];
	const entryText = stageText(m, entry) + "\nfn main(" + stage.params.join(", ") + ")" +
		(writes ? " -> main_out" : "") + " {\n" + stage.copies.join("") + "  " +
		p.functionNames[e.functionIndex] + "();\n" +
		(writes ? "  return main_out(" + stage.results.join(", ") + ");\n" : "") + "}";
	if (p.error != "") { return Result.err(p.error); }
	const decls = enables.concat(diagnostics).concat(structs).concat(variables)
		.concat(stage.globals).concat(p.matrixHelpers()).concat(functions).concat(outputs)
		.concat([entryText]);
	return Result.ok(decls.join("\n\n") + "\n");
}
