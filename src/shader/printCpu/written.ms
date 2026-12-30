import { ExprKind, ShaderStmt, StmtKind, rootOf } from "../ir";

export function writtenRoots(stmts: ShaderStmt[], kind: ExprKind, out: int32[]): void {
	for (const s of stmts) {
		const root = rootOf(s.target);
		if (s.kind == StmtKind.Assign && root.kind == kind && !out.includes(root.index)) {
			out.push(root.index);
		}
		for (const list of [s.init, s.update, s.body, s.otherwise]) {
			writtenRoots(list, kind, out);
		}
		for (const arm of s.cases) {
			writtenRoots(arm.body, kind, out);
		}
	}
}

export function returns(stmts: ShaderStmt[]): boolean {
	return stmts.some(
		(s) =>
			s.kind == StmtKind.Return ||
			[s.init, s.update, s.body, s.otherwise].some((list) => returns(list)) ||
			s.cases.some((arm) => returns(arm.body)),
	);
}
