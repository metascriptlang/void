import {
	BinaryExprData,
	IdentifierData,
	MacroInvocationData,
	MemberExprData,
	Node,
	NodeKind,
	UnaryExprData,
} from "std/meta";
import {
	ConditionKind,
	DeclarationKind,
	FeatureCondition,
	ShaderFunction,
	conditionOf,
	featureOn,
} from "../ir";
import { argumentName, decorator } from "./decorators";
import { conjunctOf, featureNames, negated, sameProduct, union } from "./featureGate";
import { Lowering, ReadKind, declare } from "./lowering";
import { fail } from "./refusal";
import { objectFields } from "./typeNodes";
import { isType } from "./valueTypes";

function noted(this l: Lowering, c: FeatureCondition): FeatureCondition {
	featureNames(c, l.module.features);
	return c;
}

export @comptime function featureCondition(this l: Lowering, decorators: Node[]): FeatureCondition {
	const feature = decorator(decorators, "feature");
	if (feature == null) { return new FeatureCondition(); }
	const names = (feature as MacroInvocationData).macroArgs;
	if (names.length < 2) { return l.noted(featureOn(argumentName(feature))); }
	let operands: FeatureCondition[] = [];
	for (const a of names) {
		if (a.kind != NodeKind.Identifier) { fail(feature, "@feature takes names"); }
		operands.push(featureOn((a as IdentifierData).name));
	}
	return l.noted(conditionOf(ConditionKind.Any, operands));
}

export @comptime function keyCondition(this l: Lowering, n: Node): FeatureCondition | null {
	if (n.kind == NodeKind.MemberExpr) {
		const read = n as MemberExprData;
		if (!isType(read.object, l.entry.keyType)) { return null; }
		const keys = objectFields(l.entry.keyType)!;
		const f = keys.typExprFieldNames.indexOf(read.property);
		const feature = decorator(keys.typExprFieldDecorators[f], "feature");
		if (feature == null) {
			fail(n, "key field '" + read.property + "' has no @feature(NAME)");
		}
		return l.noted(featureOn(argumentName(feature)));
	}
	if (n.kind == NodeKind.UnaryExpr) {
		const unary = n as UnaryExprData;
		const inner = unary.unaryOp == "!" ? l.keyCondition(unary.operand) : null;
		return inner == null ? null : negated(inner);
	}
	if (n.kind != NodeKind.BinaryExpr) { return null; }
	const both = n as BinaryExprData;
	if (both.operator != "&&" && both.operator != "||") { return null; }
	const left = l.keyCondition(both.left);
	const right = l.keyCondition(both.right);
	if (left == null && right == null) { return null; }
	if (left == null || right == null) {
		fail(n, "a condition reads program key features and values together; " +
			"write the key's part as its own if");
	}
	return conditionOf(both.operator == "&&" ? ConditionKind.All : ConditionKind.Any,
		[left, right]);
}

@comptime function refuseUngated(
	fixed: FeatureCondition,
	gates: FeatureCondition[],
	read: Node,
	call: Node | null,
): void {
	if (fixed.kind == ConditionKind.Always) { return; }
	const alternatives = fixed.kind == ConditionKind.Any ? fixed.operands : [fixed];
	for (const g of gates) {
		if (alternatives.some((a) => conjunctOf(g, a))) { return; }
	}
	let names: string[] = [];
	featureNames(fixed, names);
	const feature = "@feature(" + names.join(", ") + ")";
	const message = "'" + (read as MemberExprData).property + "' is declared only under " +
		feature + ", and ";
	const advice = " outside it: read it inside an if on the program key field marked " + feature;
	if (call == null) { fail(read, message + "this read runs" + advice); }
	fail(call, message + "this call reads it" + advice);
}

@comptime function useUnder(
	this l: Lowering,
	kind: ReadKind,
	index: int32,
	gates: FeatureCondition[],
	read: Node,
	call: Node | null,
): void {
	if (kind == ReadKind.Io) {
		refuseUngated(l.module.ios[index].condition, gates, read, call);
		return;
	}
	const contexts = kind == ReadKind.Resource ? l.resourceContexts[index] :
		l.functionContexts[index];
	if (!contexts.some((c) => sameProduct(c, gates))) { contexts.push(gates.slice(0)); }
}

@comptime function replay(
	this l: Lowering,
	f: int32,
	gates: FeatureCondition[],
	call: Node,
): void {
	l.useUnder(ReadKind.Function, f, gates, call, call);
	for (const read of l.helperReads[f]) {
		const under = union(gates, read.gates);
		if (read.kind == ReadKind.Function) {
			l.replay(read.index, under, call);
		} else {
			l.useUnder(read.kind, read.index, under, read.site, call);
		}
	}
}

export @comptime function use(this l: Lowering, kind: ReadKind, index: int32, site: Node): void {
	const gates = l.features.slice(0);
	if (l.recording >= 0) {
		l.helperReads[l.recording].push({ kind: kind, index: index, gates: gates, site: site });
	} else if (kind == ReadKind.Function) {
		l.replay(index, gates, site);
	} else {
		l.useUnder(kind, index, gates, site, null);
	}
}

export function addFunction(this l: Lowering, f: ShaderFunction): int32 {
	const index = l.module.functions.length as int32;
	l.module.functions.push(f);
	l.declare(DeclarationKind.Function, index);
	l.functionContexts.push([]);
	l.helperReads.push([]);
	return index;
}
