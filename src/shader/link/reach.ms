import { ShaderExpr, ShaderModule, ShaderStage } from "../ir";
import { functionOrder, stmtExprs } from "../irWalk";

export function reachableExprs(m: ShaderModule, from: int32, visit: (e: ShaderExpr) => void): void {
	let reachable: int32[] = [];
	functionOrder(m, from, [], reachable);
	for (const f of reachable) { stmtExprs(m.functions[f].body, visit); }
}

export function vertexReach(m: ShaderModule): int32[] {
	let reach: int32[] = [];
	for (const entry of m.entries) {
		if (entry.stage == ShaderStage.Vertex) { functionOrder(m, entry.functionIndex, [], reach); }
	}
	return reach;
}
