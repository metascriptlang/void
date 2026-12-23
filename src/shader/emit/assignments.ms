import {
	ArrayAccessData,
	BinaryExprData,
	IdentifierData,
	MemberExprData,
	Node,
	NodeKind,
	UpdateExprData,
	getType,
} from "std/meta";
import { AssignOp, ExprKind, ShaderExpr, ShaderStmt, assignOf, exprOf } from "../ir";
import { identifier, indexed, lower } from "./expressions";
import { memberOf } from "./fieldAccess";
import { writableStorage } from "./interfaceReads";
import { Lowering } from "./lowering";
import { assignNamed } from "./operatorNames";
import { isIntegerScalar, unsignedOperands } from "./operators";
import { fail } from "./refusal";
import { workgroupOf } from "./scope";
import { looseType } from "./valueTypes";

@comptime function assignee(this l: Lowering, target: Node, n: Node): ShaderExpr {
	const storage = l.writableStorage(target);
	if (storage != null) { return storage; }
	if (target.kind == NodeKind.Identifier &&
		(l.locals.includes((target as IdentifierData).name) || l.workgroupOf(target) >= 0)) {
		return l.identifier(target);
	}
	if (target.kind == NodeKind.MemberExpr) {
		return l.memberOf(l.assignee((target as MemberExprData).object, n), target);
	}
	if (target.kind == NodeKind.ArrayAccess) {
		const access = target as ArrayAccessData;
		const object = l.assignee(l.indexed(access.array), n);
		const index = l.lower(access.index);
		return exprOf(ExprKind.Index, l.looseType(getType(target)), -1, [object, index]);
	}
	fail(n, "a shader assigns only to its own locals, their fields and their elements");
}

@comptime function update(this l: Lowering, n: Node): ShaderStmt {
	const written = n as UpdateExprData;
	let s = assignOf(l.assignee(written.updateArg, n), new ShaderExpr());
	s.assign = written.updateOp == "++" ? AssignOp.Increment : AssignOp.Decrement;
	return s;
}

export @comptime function assignment(this l: Lowering, n: Node): ShaderStmt {
	if (n.kind == NodeKind.UpdateExpr) { return l.update(n); }
	const written = n as BinaryExprData;
	const goal = l.assignee(written.left, n);
	if (written.operator == "/=" && isIntegerScalar(written.left)) {
		fail(n, "'/=' has no GLSL form: GLSL does not truncate as MetaScript does");
	}
	if (written.operator == "%=" && !unsignedOperands(n)) {
		fail(n, "'%=' has a GLSL form for uint32 operands only: GLSL leaves a negative " +
			"int32 operand undefined and has no float '%'");
	}
	const assign = assignNamed(written.operator);
	if (assign == null) { fail(n, "operator '" + written.operator + "' has no GLSL form yet"); }
	let s = assignOf(goal, l.lower(written.right));
	s.assign = assign;
	return s;
}
