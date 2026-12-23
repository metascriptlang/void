import { ExprKind, ResourceKind, ShaderExpr, ShaderModule } from "../ir";
import { slotLimit } from "../layout";
import { reachableExprs } from "./reach";

export struct Owned {
	resource: string;
	effect: string;
}

export function numberBindings(m: ShaderModule, owned: Owned[]): Result<void, string> {
	for (const r of m.resources) {
		if (r.binding >= 0) { continue; }
		const effect = owned[owned.findIndex((o) => o.resource == r.name)].effect;
		let next = 0;
		while (m.resources.some((o) => o.group == r.group && o.binding == next)) { next++; }
		if (next >= slotLimit(r.kind)) {
			return Result.err("link: effect '" + effect + "' finds no binding for " +
				r.kind.toString() + " '" + r.name + "': bindings 0.." +
				String(slotLimit(r.kind) - 1) + " are taken");
		}
		r.binding = next;
	}
	return Result.ok(null);
}

function ownerOf(names: string[], owned: Owned[]): string {
	for (const n of names) {
		const at = owned.findIndex((o) => o.resource == n);
		if (at >= 0) { return "effect '" + owned[at].effect + "'"; }
	}
	return "the base";
}

function blockReads(e: ShaderExpr, out: string[]): void {
	if (e.kind == ExprKind.BlockMember) {
		const read = String(e.index) + ":" + String(e.member);
		if (!out.includes(read)) { out.push(read); }
	}
	for (const o of e.operands) { blockReads(o, out); }
}

export function sharedMember(m: ShaderModule, owned: Owned[]): Result<void, string> {
	for (const entry of m.entries) {
		let reads: string[] = [];
		reachableExprs(m, entry.functionIndex, (e) => blockReads(e, reads));
		let members: string[] = [];
		let blocks: int32[] = [];
		for (let i = 0; i < m.resources.length; i++) {
			const r = m.resources[i];
			if (r.kind != ResourceKind.UniformBlock) { continue; }
			const fields = m.structs[r.type.structIndex].members;
			for (let k = 0; k < fields.length; k++) {
				const f = fields[k];
				if (!reads.includes(String(i) + ":" + String(k))) { continue; }
				const held = members.findIndex((n, j) => n == f.name &&
					m.resources[blocks[j]].binding != r.binding);
				if (held >= 0) {
					const pair = [r.name, m.resources[blocks[held]].name];
					return Result.err("link: " + ownerOf(pair, owned) + ": '" + f.name +
						"' names two things in one stage");
				}
				members.push(f.name);
				blocks.push(i as int32);
			}
		}
	}
	return Result.ok(null);
}
