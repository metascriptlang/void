import {
	BlockStmtData,
	BreakStmtData,
	CallExprData,
	ContinueStmtData,
	ExprStmtData,
	ForStmtData,
	FunctionDeclData,
	IdentifierData,
	IfStmtData,
	MatchCaseData,
	MatchExprData,
	Node,
	NodeKind,
	ObjectLiteralData,
	ReturnStmtData,
	SwitchCaseData,
	SwitchStmtData,
	TypeKind,
	UnaryExprData,
	VariableDeclData,
	WhileStmtData,
	createNodeAt,
	getImpl,
	getType,
} from "std/meta";
import {
	ConditionKind,
	ExprKind,
	FeatureCondition,
	ShaderCase,
	ShaderExpr,
	ShaderStmt,
	StmtKind,
	assignOf,
	exprOf,
	stmtOf,
} from "../ir";
import { assignment } from "./assignments";
import { lower } from "./expressions";
import { negated } from "./featureGate";
import { keyCondition } from "./featureReads";
import { BreakOwner, Lowering, indexOfKey } from "./lowering";
import { isIntegerScalar } from "./operators";
import { fail } from "./refusal";
import { local } from "./scope";
import { inVocabulary } from "./typeNodes";
import { kindOf, valueType } from "./valueTypes";

function featureIf(gate: FeatureCondition, body: ShaderStmt[]): ShaderStmt {
	let s = stmtOf(StmtKind.FeatureIf, new ShaderExpr(), body);
	s.condition = gate;
	return s;
}

@comptime function output(this l: Lowering, name: string, value: Node): ShaderStmt {
	const io = indexOfKey(l.outputIos, name);
	const gate = l.module.ios[io].condition;
	const gated = gate.kind != ConditionKind.Always;
	if (gated) { l.features.push(gate); }
	const write = assignOf(exprOf(ExprKind.Io, l.module.ios[io].type, io, []), l.lower(value));
	if (!gated) { return write; }
	l.features.pop();
	return featureIf(gate, [write]);
}

@comptime function returned(this l: Lowering, n: Node): ShaderStmt[] {
	const result = (n as ReturnStmtData).argument;
	if (l.inHelper) {
		if (result == null) { fail(n, "a shader function returns a value"); }
		return [stmtOf(StmtKind.Return, l.lower(result), [])];
	}
	if (result == null) {
		if (!l.entry.noOutput) { fail(n, "an entry returns its stage output"); }
		return [stmtOf(StmtKind.Return, new ShaderExpr(), [])];
	}
	if (!l.entry.structOutput) { return [stmtOf(StmtKind.Return, l.lower(result), [])]; }
	if (result.kind != NodeKind.ObjectLiteral) {
		fail(n, "a struct stage output is returned as an object literal");
	}
	const fields = result as ObjectLiteralData;
	let out: ShaderStmt[] = [];
	for (let k = 0; k < fields.keys.length; k++) {
		out.push(l.output(fields.keys[k], fields.properties[k]));
	}
	out.push(stmtOf(StmtKind.Return, new ShaderExpr(), []));
	return out;
}

function stdFunctionName(this l: Lowering, call: Node): string {
	const callee = (call as CallExprData).callee;
	const impl = getImpl(callee);
	const inStd = callee.resolvedSym != null && impl != null &&
		l.types.inVocabulary(callee.resolvedSym.modulePath);
	return inStd ? (impl as FunctionDeclData).fnName : "";
}

@comptime function effect(this l: Lowering, n: Node): ShaderStmt {
	const e = (n as ExprStmtData).expr;
	if (e.kind == NodeKind.CallExpr) {
		const name = l.stdFunctionName(e);
		if (name == "discard") { return stmtOf(StmtKind.Discard, new ShaderExpr(), []); }
		if (kindOf(e) == TypeKind.Void || name.startsWith("atomic")) {
			return stmtOf(StmtKind.Call, l.lower(e), []);
		}
	}
	if (e.kind != NodeKind.UpdateExpr && e.kind != NodeKind.BinaryExpr) {
		fail(n, "a shader statement is an assignment, not a value (node kind " +
			String(e.kind) + ")");
	}
	return l.assignment(e);
}

@comptime function simple(this l: Lowering, n: Node, alone: boolean): ShaderStmt {
	if (n.kind == NodeKind.ExprStmt) { return l.effect(n); }
	if (n.kind != NodeKind.VariableDecl) {
		fail(n, "this statement has no GLSL form yet (node kind " + String(n.kind) + ")");
	}
	const written = n as VariableDeclData;
	if (written.initializer == null) { fail(n, "a shader local is declared with its value"); }
	const type = l.valueType(getType(written.initializer), n);
	l.uniformLoadSite = alone ? written.initializer : null;
	const value = l.lower(written.initializer);
	let s = stmtOf(StmtKind.Let, value, []);
	l.locals.push(written.declName);
	s.local = l.local(n, type, value);
	return s;
}

export @comptime function lowerBody(this l: Lowering, n: Node): ShaderStmt[] {
	return l.lowerBlock(n.kind == NodeKind.BlockStmt ? (n as BlockStmtData).statements : [n]);
}

function closeBlock(this l: Lowering, outer: number): void {
	while (l.locals.length > outer) { l.locals.pop(); }
}

@comptime function lowerBlock(this l: Lowering, statements: Node[]): ShaderStmt[] {
	const outer = l.locals.length;
	let out: ShaderStmt[] = [];
	for (const s of statements) {
		for (const lowered of l.lowerStmt(s)) { out.push(lowered); }
	}
	l.closeBlock(outer);
	return out;
}

@comptime function condition(this l: Lowering, n: Node): ShaderExpr {
	if (kindOf(n) != TypeKind.Boolean) { fail(n, "a shader condition is a boolean"); }
	return l.lower(n);
}

@comptime function branches(this l: Lowering, n: Node): ShaderStmt {
	const written = n as IfStmtData;
	let s = stmtOf(StmtKind.If, l.condition(written.condition), l.lowerBody(written.consequent));
	const other = written.alternate;
	if (other == null) { return s; }
	if (other.kind == NodeKind.IfStmt) {
		s.otherwise = [l.branches(other)];
	} else if (other.kind != NodeKind.BlockStmt) {
		s.otherwise = l.lowerBody(other);
	} else if ((other as BlockStmtData).statements.length > 0) {
		s.otherwise = [stmtOf(StmtKind.Block, new ShaderExpr(), l.lowerBody(other))];
	}
	return s;
}

@comptime function featureBranches(this l: Lowering, n: Node, gate: FeatureCondition): ShaderStmt {
	const written = n as IfStmtData;
	l.features.push(gate);
	let s = featureIf(gate, l.lowerBody(written.consequent));
	l.features.pop();
	if (written.alternate != null) {
		l.features.push(negated(gate));
		s.otherwise = l.lowerBody(written.alternate);
		l.features.pop();
	}
	return s;
}

@comptime function loopBody(this l: Lowering, n: Node): ShaderStmt[] {
	l.breakOwners.push(BreakOwner.Loop);
	const lowered = l.lowerBody(n);
	l.breakOwners.pop();
	return lowered;
}

@comptime function whileLoop(this l: Lowering, n: Node): ShaderStmt {
	const written = n as WhileStmtData;
	if (written.whileLabel != "") { fail(n, "GLSL has no labelled loops"); }
	const test = l.condition(written.whileCondition);
	return stmtOf(StmtKind.While, test, l.loopBody(written.whileBody));
}

@comptime function forLoop(this l: Lowering, n: Node): ShaderStmt {
	const written = n as ForStmtData;
	if (written.forLabel != "") { fail(n, "GLSL has no labelled loops"); }
	const outer = l.locals.length;
	const init = l.simple(written.forInit, false);
	const test = l.condition(written.forCondition);
	const update = l.assignment(written.forUpdate);
	let s = stmtOf(StmtKind.For, test, l.loopBody(written.forBody));
	s.init = [init];
	s.update = [update];
	l.closeBlock(outer);
	return s;
}

@comptime function leave(this l: Lowering, n: Node): ShaderStmt {
	const breaks = n.kind == NodeKind.BreakStmt;
	const label = breaks ? (n as BreakStmtData).breakLabel : (n as ContinueStmtData).continueLabel;
	if (label != "") { fail(n, "GLSL has no labelled loops"); }
	const owners = l.breakOwners;
	if (breaks && owners.length > 0 && owners[owners.length - 1] == BreakOwner.Match) {
		fail(n, "a break in a match arm leaves the loop or switch around the match, " +
			"and in the GLSL switch it would leave only the match; write an if");
	}
	return stmtOf(breaks ? StmtKind.Break : StmtKind.Continue, new ShaderExpr(), []);
}

function isLiteral(n: Node): boolean {
	if (n.kind == NodeKind.NumberLiteral) { return true; }
	if (n.kind != NodeKind.UnaryExpr) { return false; }
	const unary = n as UnaryExprData;
	return unary.unaryOp == "-" && unary.operand.kind == NodeKind.NumberLiteral;
}

@comptime function caseLabel(this l: Lowering, test: Node): ShaderExpr {
	const label = l.lower(test);
	const constant = isLiteral(test) ||
		test.kind == NodeKind.Identifier && label.kind == ExprKind.Constant;
	if (!isIntegerScalar(test) || !constant) {
		fail(test, "a case is an integer literal or module constant: GLSL takes a " +
			"constant expression");
	}
	return label;
}

@comptime function caseBody(
	this l: Lowering,
	statements: Node[],
	owner: BreakOwner,
): ShaderStmt[] {
	l.breakOwners.push(owner);
	const lowered = l.lowerBlock(statements);
	l.breakOwners.pop();
	return lowered;
}

@comptime function matchCase(this l: Lowering, c: Node): ShaderCase {
	const written = c as MatchCaseData;
	if (written.caseGuard != null) {
		fail(c, "a match arm with 'when' has no GLSL switch form; write an if");
	}
	let k = new ShaderCase();
	for (const p of written.casePatterns) {
		if (p.kind == NodeKind.Identifier && (p as IdentifierData).name == "_") {
			k.isDefault = true;
		} else {
			k.labels.push(l.caseLabel(p));
		}
	}
	const arm = written.caseBody;
	const statements: Node[] = arm.kind == NodeKind.BlockStmt ? (arm as BlockStmtData).statements :
		[createNodeAt(NodeKind.ExprStmt, { expr: arm }, arm.location)];
	k.body = l.caseBody(statements, BreakOwner.Match);
	return k;
}

function endsInBreak(statements: Node[]): boolean {
	if (statements.length == 0) { return false; }
	const last = statements[statements.length - 1];
	return last.kind == NodeKind.BreakStmt && (last as BreakStmtData).breakLabel == "";
}

@comptime function switchCase(this l: Lowering, c: Node): ShaderCase {
	const written = c as SwitchCaseData;
	let k = new ShaderCase();
	k.isDefault = written.isDefault;
	for (const t of written.caseTests) { k.labels.push(l.caseLabel(t)); }
	let kept: Node[] = written.caseStmts.slice(0);
	while (endsInBreak(kept)) { kept.pop(); }
	k.body = l.caseBody(kept, BreakOwner.Switch);
	return k;
}

@comptime function choiceOn(this l: Lowering, n: Node, scrutinee: Node): ShaderStmt {
	if (!isIntegerScalar(scrutinee)) {
		fail(n, "a shader switch or match takes an int32 or uint32");
	}
	return stmtOf(StmtKind.Switch, l.lower(scrutinee), []);
}

@comptime function matchChoice(this l: Lowering, n: Node): ShaderStmt {
	const written = n as MatchExprData;
	let s = l.choiceOn(n, written.matchDisc);
	for (const c of written.matchCases) { s.cases.push(l.matchCase(c)); }
	return s;
}

@comptime function switchChoice(this l: Lowering, n: Node): ShaderStmt {
	const written = n as SwitchStmtData;
	let s = l.choiceOn(n, written.switchDisc);
	for (const c of written.switchCases) { s.cases.push(l.switchCase(c)); }
	return s;
}

@comptime function lowerStmt(this l: Lowering, n: Node): ShaderStmt[] {
	match (n.kind) {
		NodeKind.BlockStmt => {
			return [stmtOf(StmtKind.Block, new ShaderExpr(), l.lowerBody(n))];
		},
		NodeKind.IfStmt => {
			const gate = l.keyCondition((n as IfStmtData).condition);
			return [gate == null ? l.branches(n) : l.featureBranches(n, gate)];
		},
		NodeKind.WhileStmt => { return [l.whileLoop(n)]; },
		NodeKind.ForStmt => { return [l.forLoop(n)]; },
		NodeKind.BreakStmt | NodeKind.ContinueStmt => { return [l.leave(n)]; },
		NodeKind.SwitchStmt => { return [l.switchChoice(n)]; },
		NodeKind.ExprStmt => {
			const e = (n as ExprStmtData).expr;
			if (e.kind == NodeKind.MatchExpr) { return [l.matchChoice(e)]; }
		},
		NodeKind.ReturnStmt => { return l.returned(n); },
		_ => {},
	}
	return [l.simple(n, true)];
}
