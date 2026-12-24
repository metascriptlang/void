import {
	Builtin,
	ExprKind,
	Intrinsic,
	IoDirection,
	ResourceKind,
	ShaderEntry,
	ShaderExpr,
	ShaderModule,
	ShaderStage,
	ShaderStmt,
	ShaderTypeKind,
	StmtKind,
	isUniformLoad,
	zeroOf,
} from "./ir";
import { BindingSlot, uniformBlockLayout } from "./layout";
import { splitResults } from "./irWalk";
import { exchangeSlot, splitHelperName, splitMember, splitStructName } from "./spelling";
import { demotedDiscards } from "./demote";
import { Reads, printableEntry } from "./specialize";
import { EntryParts, entryParts, exchangeRecord, recordText } from "./print/allmanPrinter";
import { GlslPrinter, Pair, WORKGROUP_BARRIER } from "./printGlsl/glslPrinter";
import { atomicText, exchangeLet } from "./printGlsl/atomics";
import { expressionText } from "./printGlsl/expressions";
import { assignmentText, ioDeclarations } from "./printGlsl/stageIo";
import { pairDeclaration, resourceDeclaration } from "./printGlsl/declarations";
import { GL_TARGET_ROWS } from "../webgpu/types.ms";

export enum GlslTarget {
	Glsl430,
	Glsl300es,
}

class EntryPrinter extends GlslPrinter {
	inEntry: boolean = false;

	expr(e: ShaderExpr): string { return this.expressionText(e); }

	assignment(s: ShaderStmt): string { return this.assignmentText(s); }

	// WebGPU's clip space in GL's: y by the way the target's rows run, z from 0..w to -w..w.
	toGlClip(): string[] {
		return ["gl_Position.y *= " + this.targetRows("x") + ";",
			"gl_Position.z = gl_Position.z * 2.0 - gl_Position.w;"];
	}

	bodyText(stmts: ShaderStmt[]): string {
		const text = super.bodyText(stmts);
		if (!this.inEntry) { return text; }
		if (this.stage == ShaderStage.Vertex) {
			const returned = stmts.length > 0 && stmts[stmts.length - 1].kind == StmtKind.Return;
			return returned ? text : text + this.toGlClip().map((line) => "    " + line + "\n").join("");
		}
		return this.pixelPosition == "" ? text : "    " + this.pixelPosition +
			" = vec4(gl_FragCoord.x, " + this.targetRows("y") + " - " + this.targetRows("x") +
			" * gl_FragCoord.y, gl_FragCoord.zw);\n" + text;
	}

	statement(s: ShaderStmt): void {
		if (s.kind == StmtKind.Return && this.inEntry && this.stage == ShaderStage.Vertex) {
			for (const line of this.toGlClip()) { this.emit(line); }
		}
		if (s.kind == StmtKind.Let && isUniformLoad(s.expr)) {
			this.fencedLoad(s, WORKGROUP_BARRIER);
			return;
		}
		const exchange = s.expr.kind == ExprKind.Intrinsic &&
			s.expr.intrinsic == Intrinsic.AtomicCompareExchangeWeak;
		if (exchange && s.kind == StmtKind.Let && !this.es) {
			this.exchangeLet(s);
			return;
		}
		if (exchange && s.kind == StmtKind.Call) {
			this.emit(this.atomicText(s.expr) + ";");
			return;
		}
		super.statement(s);
	}
}

function claimPairs(this p: EntryPrinter): void {
	let units: string[] = [];
	for (const s of p.slots) {
		if (s.texture < 0) { continue; }
		if (!units.includes(s.nativeName)) { units.push(s.nativeName); }
		if (s.stage == p.stage) {
			const pair: Pair = {
				texture: s.texture,
				sampler: s.resource,
				name: p.claimFixed(s.nativeName, "combined sampler"),
				unit: units.indexOf(s.nativeName) as int32,
			};
			p.pairs.push(pair);
		}
	}
}

function claimIos(this p: EntryPrinter): void {
	const ios = p.module.ios;
	let varyingNames = ios.filter((io) => io.stage == ShaderStage.Vertex &&
		io.direction == IoDirection.In && io.builtin == Builtin.None).map((io) => io.name);
	for (let i = 0; i < ios.length; i++) {
		const io = ios[i];
		if (io.stage != p.stage || io.builtin != Builtin.None) { continue; }
		const varying = io.stage == ShaderStage.Vertex ? io.direction == IoDirection.Out :
			io.stage == ShaderStage.Fragment && io.direction == IoDirection.In;
		p.ioNames[i] = varying ? p.claimFixed(p.claim(varyingNames, io.name), "varying") :
			p.claimFixed(io.name, "io");
	}
}

function claimNames(
	this p: EntryPrinter,
	parts: EntryParts,
	reads: Reads,
	entryFunction: int32,
): void {
	const m = p.module;
	for (const s of parts.structs) { p.claimStruct(s); }
	for (const r of parts.resources) {
		if (m.resources[r].kind == ResourceKind.UniformBlock) { continue; }
		p.resourceNames[r] = p.claim(p.globals, m.resources[r].name);
		if (m.resources[r].kind == ResourceKind.StorageBuffer) {
			p.blockNames[r] = p.claim(p.globals, m.resources[r].name + "_buffer");
		}
	}
	for (const c of parts.constants) {
		p.constantNames[c] = p.claim(p.globals, m.constants[c].name);
	}
	for (const w of reads.workgroups) {
		p.workgroupNames[w] = p.claim(p.globals, m.workgroups[w].name);
	}
	for (const v of reads.privates) {
		p.privateNames[v] = p.claim(p.globals, m.privates[v].name);
	}
	for (const f of parts.functions) {
		p.functionNames[f] = f == entryFunction ? "main" :
			p.claim(p.globals, m.functions[f].name);
	}
}

function exchangeRecords(this p: EntryPrinter, functions: int32[]): string {
	let text = "";
	for (const f of functions) {
		for (const v of p.module.functions[f].locals) {
			if (v.type.kind != ShaderTypeKind.ExchangeResult) { continue; }
			const slot = exchangeSlot(v.type.scalar);
			if (p.exchangeNames[slot] != "") { continue; }
			p.exchangeNames[slot] = p.claim(p.globals, slot == 0 ? "AtomicExchangeI32" :
				"AtomicExchangeU32");
			text += exchangeRecord(p.exchangeNames[slot], v.type.scalar) + "\n";
		}
	}
	return text;
}

function splitRecords(this p: EntryPrinter, functions: int32[]): string {
	let text = "";
	for (const t of splitResults(p.module, functions)) {
		if (p.es && t.kind == ShaderTypeKind.FrexpResult) { continue; }
		const record = p.claim(p.globals, splitStructName(t));
		const helper = p.claim(p.globals, splitHelperName(t));
		p.splits.push(t);
		p.splitStructs.push(record);
		p.splitHelpers.push(helper);
		const [half, other] = p.splitTypes(t);
		const call = t.kind == ShaderTypeKind.ModfResult ? "modf" : "frexp";
		const members = [half + " " + splitMember(t, 0), other + " " + splitMember(t, 1)];
		text += recordText(record, members) + "\n" + record + " " + helper + "(" + half +
			" arg)\n{\n    " + other + " other;\n    " + half + " part = " + call +
			"(arg, other);\n    return " + record + "(part, other);\n}\n\n";
	}
	return text;
}

function section(text: string): string { return text == "" ? "" : text + "\n"; }

function headText(this p: EntryPrinter, entry: ShaderEntry): string {
	const precision = p.es && entry.stage == ShaderStage.Fragment ?
		"precision highp float;\nprecision highp int;\n" : "";
	if (entry.stage != ShaderStage.Compute) { return precision + "\n"; }
	const axes = ["x", "y", "z"];
	return "\nlayout(" + entry.workgroupSize.map((n, i) => "local_size_" + axes[i] + " = " +
		String(n)).join(", ") + ") in;\n\n";
}

function declarationsText(this p: EntryPrinter, parts: EntryParts, reads: Reads): string {
	const m = p.module;
	const constants = parts.constants.map((c) => "const " +
		p.declaration(m.constants[c].type, p.constantNames[c]) + " = " +
		p.expr(m.constants[c].value) + ";\n").join("");
	const resources = parts.resources.map((r) => p.resourceDeclaration(r)).join("") +
		p.pairs.map((pair) => p.pairDeclaration(pair)).join("");
	const ios = p.ioDeclarations();
	const workgroups = reads.workgroups.map((w) => "shared " +
		p.declaration(m.workgroups[w].type, p.workgroupNames[w]) + ";\n").join("");
	const privates = reads.privates.map((v) => p.declaration(m.privates[v].type,
		p.privateNames[v]) + " = " + p.expr(zeroOf(m.privates[v].type)) + ";\n").join("");
	return section(constants) + section(resources) + section(ios) + section(workgroups) +
		section(privates);
}

// A uniform block is one `vec4 <block>[size / 16]` and each texture-sampler pair one combined
// sampler, both bound by name (src/webgpu/gl/backend.ms resolveUniforms, resolveTextureUnits).
export function printGlsl(
	source: ShaderModule,
	entryIndex: int32,
	slots: BindingSlot[],
	target: GlslTarget,
): Result<string, string> {
	const demoted = demotedDiscards(source, entryIndex);
	if (!demoted.ok) { return Result.err("printGlsl: " + demoted.error); }
	const m = demoted.value;
	const printable = printableEntry(m, entryIndex);
	if (!printable.ok) { return Result.err("printGlsl: " + printable.error); }
	const reads = printable.value;
	const entry = m.entries[entryIndex];
	const es = target == GlslTarget.Glsl300es;
	if (es && entry.stage == ShaderStage.Compute) {
		return Result.err("printGlsl: entry '" + entry.name + "' is compute, which GLSL ES 3.00 " +
			"has not");
	}
	const parts = entryParts(m, entryIndex, reads, [ResourceKind.UniformBlock,
		ResourceKind.StorageBuffer, ResourceKind.StorageTexture], true);

	let p = new EntryPrinter();
	p.over(m, entry.stage);
	p.es = es;
	p.slots = slots;
	p.claimFixed("main", "entry");
	p.claimFixed(GL_TARGET_ROWS, "uniform");
	p.claimPairs();
	for (const r of parts.resources) {
		if (m.resources[r].kind != ResourceKind.UniformBlock) { continue; }
		p.blockNames[r] = p.claimFixed(m.resources[r].name, "uniform block");
		const layout = uniformBlockLayout(m, r);
		if (!layout.ok) { return Result.err("printGlsl: " + layout.error); }
		p.blockOffsets[r] = layout.value.offsets;
	}
	p.claimIos();
	p.claimNames(parts, reads, entry.functionIndex);
	const results = p.exchangeRecords(parts.functions) + p.splitRecords(parts.functions);
	const structs = parts.structs.map((s) => p.structText(s)).join("");
	const declarations = p.declarationsText(parts, reads);
	const bodies = parts.functions.map((f) => {
		p.inEntry = f == entry.functionIndex;
		return p.functionText(f);
	}).join("\n");
	if (p.error != "") { return Result.err(p.error); }
	const levels = p.levelUniforms.map((n) => "uniform highp int " + n + ";\n").join("");
	const rows = p.readsTargetRows ? "uniform highp vec4 " + GL_TARGET_ROWS + ";\n" : "";
	const position = p.pixelPosition == "" ? "" : "vec4 " + p.pixelPosition + ";\n\n";
	return Result.ok((es ? "#version 300 es\n" : "#version 430\n") + levels + rows +
		p.headText(entry) + structs + results + position + declarations + bodies);
}
