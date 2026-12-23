import {
	Builtin,
	ExprKind,
	IoDirection,
	ShaderFunction,
	ShaderModule,
	ShaderStage,
	ShaderStmt,
	ShaderTypeKind,
	StmtKind,
	sameShaderType,
} from "../ir";

function phaseOf(m: ShaderModule, f: ShaderFunction): string {
	if (f.params.length != 1 || f.result.kind != ShaderTypeKind.Struct ||
		!sameShaderType(f.params[0].type, f.result)) {
		return "";
	}
	return m.structs[f.result.structIndex].name;
}

function isHookSite(m: ShaderModule, f: ShaderFunction): boolean {
	if (!m.structs.some((s) => s.name == f.name)) { return false; }
	const body = f.body.length == 1 ? f.body[0] : new ShaderStmt();
	if (phaseOf(m, f) != f.name || f.locals.length > 0 || body.kind != StmtKind.Return ||
		body.expr.kind != ExprKind.Param || body.expr.index != 0) {
		throw new Error("link: function '" + f.name + "' is named as a struct and is no hook " +
			"site, whose body returns its phase");
	}
	return true;
}

function segmentPhase(m: ShaderModule, f: ShaderFunction): string {
	if (f.params.length < 1 || f.params.length > 2 || f.result.kind != ShaderTypeKind.Struct ||
		f.params.some((p) => p.type.kind != ShaderTypeKind.Struct)) {
		return "";
	}
	if (!sameShaderType(f.params[0].type, f.result) && f.params.length == 2) { return ""; }
	return m.structs[f.params[0].type.structIndex].name;
}

export function hookSites(m: ShaderModule): int32[] {
	let sites: int32[] = [];
	for (let i = 0; i < m.functions.length; i++) {
		if (isHookSite(m, m.functions[i])) { sites.push(i as int32); }
	}
	return sites;
}

function discards(stmts: ShaderStmt[]): boolean {
	return stmts.some((s) => s.kind == StmtKind.Discard || discards(s.init) ||
		discards(s.update) || discards(s.body) || discards(s.otherwise) ||
		s.cases.some((c) => discards(c.body)));
}

function writesNoColour(m: ShaderModule): boolean {
	return !m.ios.some((io) => io.stage == ShaderStage.Fragment &&
		io.direction == IoDirection.Out && io.builtin == Builtin.None);
}

// A depth-only program (a caster row) has no site for a colour phase, and an effect there feeds
// no output, so it is left out, as Heaps' Dce drops what reaches no output (hxsl/Dce.hx:71-110);
// a discard is a side effect Dce keeps (Ast.hx:595), so an effect that discards is refused.
export function leftOut(m: ShaderModule, e: ShaderModule, sites: int32[]): Result<boolean, string> {
	const last = e.functions.length - 1;
	if (last < 0 || !writesNoColour(m)) { return Result.ok(false); }
	const phase = segmentPhase(e, e.functions[last]);
	if (phase == "" || sites.some((s) => m.functions[s].name == phase)) { return Result.ok(false); }
	if (e.functions.some((f) => discards(f.body))) {
		return Result.err("link: effect '" + e.functions[last].name + "' works on phase '" + phase +
			"', which this depth-only program has no hook site for, and it discards");
	}
	return Result.ok(true);
}

export function hookOf(m: ShaderModule, e: ShaderModule, sites: int32[]): Result<int32, string> {
	const last = e.functions.length - 1;
	const name = last >= 0 ? e.functions[last].name : "";
	const phase = last >= 0 ? segmentPhase(e, e.functions[last]) : "";
	if (e.entries.length > 0 || e.ios.length > 0 || e.workgroups.length > 0 || phase == "") {
		return Result.err("link: effect '" + name + "' is no segment: a module " +
			"without entries whose last function takes and returns its phase struct");
	}
	const at = sites.findIndex((s) => m.functions[s].name == phase);
	if (at < 0) {
		return Result.err("link: effect '" + name + "' works on phase '" + phase +
			"', which the base has no hook site for");
	}
	return Result.ok(at as int32);
}
