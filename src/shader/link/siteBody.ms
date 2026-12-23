import {
	ExprKind,
	ShaderExpr,
	ShaderField,
	ShaderFunction,
	ShaderModule,
	ShaderStmt,
	ShaderType,
	StmtKind,
	assignOf,
	exprOf,
	stmtOf,
} from "../ir";
import { Carrier, writesCarrier } from "./carriers";
import { zeroOf } from "./liveFields";

function localOn(f: ShaderFunction, name: string, type: ShaderType): int32 {
	let v = new ShaderField();
	v.name = name;
	v.type = type;
	f.locals.push(v);
	return (f.locals.length - 1) as int32;
}

function letOf(local: int32, type: ShaderType, value: ShaderExpr, out: ShaderStmt[]): ShaderExpr {
	let s = stmtOf(StmtKind.Let, value, []);
	s.local = local;
	out.push(s);
	return exprOf(ExprKind.Local, type, local, []);
}

function carriedValue(m: ShaderModule, c: Carrier | null, type: ShaderType): ShaderExpr {
	const members = m.structs[type.structIndex].members;
	let fields: ShaderExpr[] = [];
	for (let k = 0; k < members.length; k++) {
		let field = zeroOf(members[k].type);
		if (c != null && c.ins.length > 0 && c.read[k]) {
			field = exprOf(ExprKind.Io, members[k].type, c.ins[k], []);
		}
		fields.push(field);
	}
	return exprOf(ExprKind.Construct, type, -1, fields);
}

export function siteBody(m: ShaderModule, site: ShaderFunction, steps: int32[], carriers: Carrier[]):
	ShaderStmt[] {
	let body: ShaderStmt[] = [];
	let value = exprOf(ExprKind.Param, site.result, 0, []);
	for (const index of steps) {
		const g = m.functions[index];
		if (!writesCarrier(g)) {
			let args = [value];
			if (g.params.length == 2) {
				const type = g.params[1].type;
				const c = carriers.find((k) => k.struct == type.structIndex);
				args.push(carriedValue(m, c ?? null, type));
			}
			value = exprOf(ExprKind.Call, site.result, index, args);
			continue;
		}
		const c = carriers.find((k) => k.struct == g.result.structIndex);
		if (c == null || c.outs.length == 0) { continue; }
		if (value.kind != ExprKind.Param && value.kind != ExprKind.Local) {
			value = letOf(localOn(site, "chained", site.result), site.result, value, body);
		}
		const carried = letOf(localOn(site, "carried", g.result), g.result,
			exprOf(ExprKind.Call, g.result, index, [value]), body);
		const members = m.structs[c.struct].members;
		for (let k = 0; k < members.length; k++) {
			body.push(assignOf(exprOf(ExprKind.Io, members[k].type, c.outs[k], []),
				exprOf(ExprKind.Field, members[k].type, k as int32, [carried])));
		}
	}
	body.push(stmtOf(StmtKind.Return, value, []));
	return body;
}
