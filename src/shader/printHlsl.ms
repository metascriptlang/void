import {
	ExprKind,
	Intrinsic,
	ResourceKind,
	ShaderExpr,
	ShaderModule,
	ShaderStmt,
	StmtKind,
	isAtomic,
	isUniformLoad,
	zeroOf,
} from "./ir";
import { BindingSlot } from "./layout";
import { demotedDiscards } from "./demote";
import { Reads, printableEntry } from "./specialize";
import { EntryParts, entryParts } from "./print/allmanPrinter";
import { GROUP_BARRIER, HlslPrinter, isMatrix } from "./printHlsl/hlslPrinter";
import { atomicStatement } from "./printHlsl/atomics";
import { assignmentText, expressionText } from "./printHlsl/expressions";
import { resourceDeclaration, structDeclaration } from "./printHlsl/declarations";
import { mainText } from "./printHlsl/entry";

class EntryPrinter extends HlslPrinter {
	expr(e: ShaderExpr): string { return this.expressionText(e); }

	assignment(s: ShaderStmt): string { return this.assignmentText(s); }

	statement(s: ShaderStmt): void {
		const atomic = s.expr.kind == ExprKind.Intrinsic && isAtomic(s.expr.intrinsic);
		if (s.kind == StmtKind.Call && atomic) {
			this.atomicStatement(s.expr, "");
			return;
		}
		if (s.kind == StmtKind.Let && atomic) {
			const name = this.locals[s.local];
			if (s.expr.intrinsic != Intrinsic.AtomicCompareExchangeWeak) {
				this.emit(this.declaration(this.fn.locals[s.local].type, name) + ";");
			}
			this.atomicStatement(s.expr, name);
			return;
		}
		if (s.kind == StmtKind.Let && isUniformLoad(s.expr)) {
			this.fencedLoad(s, GROUP_BARRIER);
			return;
		}
		super.statement(s);
	}
}

function claimBlockMembers(this p: EntryPrinter, resource: int32): void {
	const members = p.module.structs[p.module.resources[resource].type.structIndex].members;
	p.memberNames[resource] = members.map((f) =>
		p.claim(p.globals, "_" + String(resource) + "_" + f.name));
	p.memberColumns[resource] = members.map((f, i) => {
		let columns: string[] = [];
		const split = isMatrix(f.type) && f.type.rows == 2;
		for (let c = 0; split && c < f.type.columns; c++) {
			columns.push(p.claim(p.globals, p.memberNames[resource][i] + "_" + String(c)));
		}
		return columns;
	});
}

function claimNames(this p: EntryPrinter, parts: EntryParts, reads: Reads): void {
	const m = p.module;
	for (const fixed of ["main", "stage_input", "stage_output", "StageInput", "StageOutput"]) {
		p.claim(p.globals, fixed);
	}
	for (const r of parts.resources) {
		if (m.resources[r].kind == ResourceKind.UniformBlock) { p.claimBlockMembers(r); }
	}
	for (const s of parts.structs) { p.claimStruct(s); }
	for (const r of parts.resources) {
		p.resourceNames[r] = p.claim(p.globals, m.resources[r].name);
	}
	for (const c of parts.constants) {
		p.constantNames[c] = p.claim(p.globals, m.constants[c].name);
	}
	for (let i = 0; i < m.ios.length; i++) {
		if (m.ios[i].stage == p.stage) { p.ioNames[i] = p.claim(p.globals, m.ios[i].name); }
	}
	for (const f of parts.functions) {
		p.functionNames[f] = p.claim(p.globals, m.functions[f].name);
	}
	for (const w of reads.workgroups) {
		p.workgroupNames[w] = p.claim(p.globals, m.workgroups[w].name);
	}
	for (const v of reads.privates) {
		p.privateNames[v] = p.claim(p.globals, m.privates[v].name);
	}
}

function declarationsText(this p: EntryPrinter, parts: EntryParts, reads: Reads): string {
	const m = p.module;
	let text = parts.structs.map((s) => p.structDeclaration(s)).join("");
	for (const c of parts.constants) {
		const constant = m.constants[c];
		text += "static const " + p.declaration(constant.type, p.constantNames[c]) + " = " +
			p.initializer(constant.value) + ";\n";
	}
	if (parts.constants.length > 0) { text += "\n"; }
	const resources = parts.resources.map((r) => p.resourceDeclaration(r)).join("");
	text += resources + (resources == "" || resources.endsWith("\n\n") ? "" : "\n");
	for (let i = 0; i < m.ios.length; i++) {
		if (p.ioNames[i] != "") {
			text += "static " + p.declaration(m.ios[i].type, p.ioNames[i]) + ";\n";
		}
	}
	for (const w of reads.workgroups) {
		text += "groupshared " + p.declaration(m.workgroups[w].type, p.workgroupNames[w]) + ";\n";
	}
	for (const v of reads.privates) {
		const t = m.privates[v].type;
		text += "static " + p.declaration(t, p.privateNames[v]) + " = " + p.expr(zeroOf(t)) + ";\n";
	}
	return text + "\n";
}

// Matrices print transposed: an HLSL row holds an IR column, so `row_major` storage reads the
// host's column-major data and M * v is mul(v, M).
export function printHlsl(
	source: ShaderModule,
	entryIndex: int32,
	slots: BindingSlot[],
): Result<string, string> {
	const demoted = demotedDiscards(source, entryIndex);
	if (!demoted.ok) { return Result.err("printHlsl: " + demoted.error); }
	const m = demoted.value;
	const printable = printableEntry(m, entryIndex);
	if (!printable.ok) { return Result.err("printHlsl: " + printable.error); }
	const reads = printable.value;
	const parts = entryParts(m, entryIndex, reads, [ResourceKind.UniformBlock,
		ResourceKind.Texture, ResourceKind.Sampler, ResourceKind.StorageBuffer,
		ResourceKind.StorageTexture], false);

	let p = new EntryPrinter();
	p.over(m, m.entries[entryIndex].stage);
	p.slots = slots;
	p.claimNames(parts, reads);
	const head = p.declarationsText(parts, reads);
	const bodies = parts.functions.map((f) => p.functionText(f)).join("\n");
	const tail = p.mainText(entryIndex);
	if (p.error != "") { return Result.err(p.error); }
	const helpers = p.helpers.length > 0 ? p.helpers.join("\n") + "\n" : "";
	return Result.ok(head + helpers + bodies + "\n" + tail);
}
