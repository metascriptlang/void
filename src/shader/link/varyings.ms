import {
	Builtin,
	ExprKind,
	IoDirection,
	ShaderExpr,
	ShaderIo,
	ShaderModule,
	ShaderStage,
	ShaderStmt,
	StmtKind,
	rootOf,
} from "../ir";
import { hasEffect, stmtExprs } from "../irWalk";
import { reachableExprs } from "./reach";

function ioReads(e: ShaderExpr, out: int32[]): void {
	if (e.kind == ExprKind.Io && !out.includes(e.index)) { out.push(e.index); }
	for (const o of e.operands) { ioReads(o, out); }
}

function varyingsOf(m: ShaderModule, stage: ShaderStage, direction: IoDirection): int32[] {
	let out: int32[] = [];
	for (let i = 0; i < m.ios.length; i++) {
		const io = m.ios[i];
		if (io.stage == stage && io.direction == direction && io.builtin == Builtin.None) {
			out.push(i as int32);
		}
	}
	return out;
}

function withoutStores(m: ShaderModule, stmts: ShaderStmt[], dropped: int32[],
	effects: int32[], stray: string[]): ShaderStmt[] {
	let out: ShaderStmt[] = [];
	for (const s of stmts) {
		const root = rootOf(s.target);
		if (s.kind == StmtKind.Assign && root.kind == ExprKind.Io && dropped.includes(root.index)) {
			if (hasEffect(m, effects, s.expr) || hasEffect(m, effects, s.target)) {
				stray.push(m.ios[root.index].name);
			}
			continue;
		}
		s.init = withoutStores(m, s.init, dropped, effects, stray);
		s.update = withoutStores(m, s.update, dropped, effects, stray);
		s.body = withoutStores(m, s.body, dropped, effects, stray);
		s.otherwise = withoutStores(m, s.otherwise, dropped, effects, stray);
		for (const arm of s.cases) {
			arm.body = withoutStores(m, arm.body, dropped, effects, stray);
		}
		out.push(s);
	}
	return out;
}

function renumberIos(e: ShaderExpr, map: int32[], stray: string[], names: string[]): void {
	if (e.kind == ExprKind.Io) {
		if (map[e.index] < 0) { stray.push(names[e.index]); }
		e.index = map[e.index];
	}
	for (const o of e.operands) { renumberIos(o, map, stray, names); }
}

export function withoutUnreadVaryings(m: ShaderModule): Result<ShaderModule, string> {
	const vertex = m.entries.filter((e) => e.stage == ShaderStage.Vertex);
	const fragment = m.entries.filter((e) => e.stage == ShaderStage.Fragment);
	if (vertex.length != 1 || fragment.length != 1) { return Result.ok(m); }
	let read: int32[] = [];
	reachableExprs(m, fragment[0].functionIndex, (e) => ioReads(e, read));
	const outs = varyingsOf(m, ShaderStage.Vertex, IoDirection.Out);
	const ins = varyingsOf(m, ShaderStage.Fragment, IoDirection.In);
	let dropped: int32[] = [];
	for (let k = 0; k < outs.length && k < ins.length; k++) {
		if (!read.includes(ins[k])) {
			dropped.push(outs[k]);
			dropped.push(ins[k]);
		}
	}
	if (dropped.length == 0) { return Result.ok(m); }
	const effects = m.functions.map((_) => 0 as int32);
	let stray: string[] = [];
	for (const f of m.functions) { f.body = withoutStores(m, f.body, dropped, effects, stray); }
	if (stray.length > 0) {
		return Result.err("link: varying '" + stray[0] + "' is read by no fragment, and the " +
			"value its vertex stores has an effect");
	}
	let map: int32[] = [];
	let ios: ShaderIo[] = [];
	for (let i = 0; i < m.ios.length; i++) {
		map.push(dropped.includes(i as int32) ? -1 : ios.length as int32);
		if (map[i] >= 0) { ios.push(m.ios[i]); }
	}
	const names = m.ios.map((io) => io.name);
	for (const f of m.functions) {
		stmtExprs(f.body, (e) => renumberIos(e, map, stray, names));
	}
	if (stray.length > 0) {
		return Result.err("link: varying '" + stray[0] + "' is dropped and still read");
	}
	m.ios = ios;
	return Result.ok(m);
}
