import {
	Access,
	Builtin,
	ExprKind,
	Intrinsic,
	IoDirection,
	ResourceKind,
	ShaderExpr,
	ShaderModule,
	ShaderTypeKind,
} from "../ir";
import { functionOrder, stmtExprs } from "../irWalk";
import { readsFrom } from "../specialize";
import { MslPrinter, Threaded } from "./mslPrinter";

function exprReadsLength(e: ShaderExpr): boolean {
	return e.kind == ExprKind.Intrinsic && e.intrinsic == Intrinsic.ArrayLength ||
		e.operands.some((o) => exprReadsLength(o));
}

// Whether the function or one it calls reads a storage array's length.
function readsLength(m: ShaderModule, index: int32): boolean {
	let order: int32[] = [];
	functionOrder(m, index, [], order);
	let found = false;
	for (const f of order) {
		stmtExprs(m.functions[f].body, (e) => { if (exprReadsLength(e)) { found = true; } });
	}
	return found;
}

export function threadedOf(this p: MslPrinter, index: int32): Threaded {
	let t = new Threaded();
	const read = readsFrom(p.module, index);
	if (!read.ok) {
		p.fail(read.error);
		return t;
	}
	let ios = read.value.ios.map((n) => n);
	ios.sort((a, b) => a - b);
	for (const i of ios) {
		const io = p.module.ios[i];
		if (io.stage != p.stage) { continue; }
		if (io.direction == IoDirection.Out) {
			t.stageOut = true;
		} else if (io.builtin == Builtin.None) {
			t.stageIn = true;
		} else {
			t.builtins.push(i);
		}
	}
	t.resources = read.value.resources.map((n) => n);
	t.resources.sort((a, b) => a - b);
	t.workgroups = read.value.workgroups.map((n) => n);
	t.workgroups.sort((a, b) => a - b);
	t.lengths = readsLength(p.module, index);
	return t;
}

export function threadedArgs(this p: MslPrinter, index: int32): string[] {
	const t = p.threaded[index];
	let args: string[] = [];
	if (t.stageIn) { args.push("in"); }
	if (t.stageOut) { args.push("out"); }
	for (const b of t.builtins) { args.push(p.ioNames[b]); }
	for (const r of t.resources) { args.push(p.resourceNames[r]); }
	if (t.lengths) { args.push(p.lengths); }
	for (const w of t.workgroups) { args.push(p.workgroupNames[w]); }
	return args;
}

export function resourceParam(this p: MslPrinter, index: int32): string {
	const r = p.module.resources[index];
	const name = p.resourceNames[index];
	return match (r.kind) {
		ResourceKind.UniformBlock => "constant " + p.typeName(r.type) + "& " + name,
		ResourceKind.StorageBuffer => (r.access == Access.Read ? "const device " : "device ") +
			p.typeName(r.type.element[0]) + "* " + name,
		ResourceKind.Texture | ResourceKind.Sampler | ResourceKind.StorageTexture =>
			p.typeName(r.type) + " " + name,
	};
}

export function threadedParams(this p: MslPrinter, index: int32): string[] {
	const t = p.threaded[index];
	let params: string[] = [];
	if (t.stageIn) { params.push("thread main0_in& in"); }
	if (t.stageOut) { params.push("thread main0_out& out"); }
	for (const b of t.builtins) {
		params.push("thread " + p.typeName(p.module.ios[b].type) + "& " + p.ioNames[b]);
	}
	for (const r of t.resources) { params.push(p.resourceParam(r)); }
	if (t.lengths) { params.push("constant uint* " + p.lengths); }
	for (const w of t.workgroups) {
		const type = p.module.workgroups[w].type;
		params.push("threadgroup " + (type.kind == ShaderTypeKind.Array ?
			p.declaration(type, "(&" + p.workgroupNames[w] + ")") :
			p.typeName(type) + "& " + p.workgroupNames[w]));
	}
	return params;
}
