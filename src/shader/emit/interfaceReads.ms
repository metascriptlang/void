import { MemberExprData, Node, NodeKind, getType } from "std/meta";
import {
	Access,
	Builtin,
	ExprKind,
	Intrinsic,
	ResourceKind,
	ShaderExpr,
	exprOf,
	intrinsicOf,
} from "../ir";
import { use } from "./featureReads";
import { Lowering, ReadKind, indexOfKey } from "./lowering";
import { fail } from "./refusal";
import { isAuthorStruct } from "./typeNodes";
import { isType, looseType, matrixColumns } from "./valueTypes";

function resourceNamed(this l: Lowering, name: string): int32 {
	return l.module.resources.findIndex((r) => r.name == name) as int32;
}

@comptime function inputRead(this l: Lowering, n: Node, name: string): ShaderExpr {
	const io = indexOfKey(l.inputIos, name);
	if (l.module.ios[io].builtin == Builtin.None) { l.use(ReadKind.Io, io, n); }
	return exprOf(ExprKind.Io, l.module.ios[io].type, io, []);
}

@comptime function bindingRead(this l: Lowering, n: Node, name: string): ShaderExpr {
	if (l.types.isAuthorStruct(getType(n))) {
		fail(n, "uniform block '" + name + "' is read one member at a time: GLSL declares the " +
			"block's members, not a value of the block");
	}
	const r = l.resourceNamed(name);
	l.use(ReadKind.Resource, r, n);
	return exprOf(ExprKind.Resource, l.module.resources[r].type, r, []);
}

@comptime function bindingMemberRead(
	this l: Lowering,
	n: Node,
	binding: string,
	name: string,
): ShaderExpr {
	const r = l.resourceNamed(binding);
	l.use(ReadKind.Resource, r, n);
	const resource = l.module.resources[r];
	if (resource.kind == ResourceKind.StorageBuffer && name == "length") {
		return intrinsicOf(Intrinsic.ArrayLength, l.looseType(getType(n)),
			[exprOf(ExprKind.Resource, resource.type, r, [])]);
	}
	if (resource.kind != ResourceKind.UniformBlock) {
		fail(n, "'" + name + "' has no GLSL form yet");
	}
	const members = l.module.structs[resource.type.structIndex].members;
	const at = members.findIndex((m) => m.name == name);
	let e = exprOf(ExprKind.BlockMember, members[at].type, r, []);
	e.member = at as int32;
	return e;
}

// Null for a member of a value, which is read once its object is lowered.
export @comptime function interfaceRead(this l: Lowering, n: Node): ShaderExpr | null {
	const read = n as MemberExprData;
	if (isType(read.object, l.entry.inputType)) { return l.inputRead(n, read.property); }
	if (isType(read.object, l.entry.bindingsType)) { return l.bindingRead(n, read.property); }
	if (read.object.kind == NodeKind.MemberExpr) {
		const outer = read.object as MemberExprData;
		if (isType(outer.object, l.entry.bindingsType)) {
			return l.bindingMemberRead(n, outer.property, read.property);
		}
	}
	if (isType(read.object, l.entry.keyType)) {
		fail(n, "a program key feature is read only as an if condition");
	}
	if (l.matrixColumns(n)) {
		fail(n, "a matrix's columns are read one at a time, as m.columns[i]: GLSL " +
			"has no array of a matrix's columns");
	}
	return null;
}

export @comptime function writableStorage(this l: Lowering, target: Node): ShaderExpr | null {
	if (target.kind != NodeKind.MemberExpr) { return null; }
	const written = target as MemberExprData;
	if (!isType(written.object, l.entry.bindingsType)) { return null; }
	const r = l.resourceNamed(written.property);
	if (r < 0 || l.module.resources[r].kind != ResourceKind.StorageBuffer) { return null; }
	if (l.module.resources[r].access != Access.ReadWrite) {
		fail(target, "storage buffer '" + written.property + "' is read-only: declare it " +
			"@access(read_write) to write it, as WGSL's");
	}
	l.use(ReadKind.Resource, r, target);
	return exprOf(ExprKind.Resource, l.module.resources[r].type, r, []);
}
