import { Node } from "std/meta";
import { BinaryOp, ExprKind, ScalarKind, ShaderExpr, ShaderTypeKind } from "../ir";
import { deviceBinding } from "../layout";
import { binaryValue, wide } from "./binary";
import { CpuWriter } from "./cpuWriter";
import { intrinsicValue } from "./intrinsics";
import { Leaf, leafScalars, literalLeaf, memberLeaf } from "./leaf";

function constructed(p: CpuWriter, e: ShaderExpr): Leaf[] {
	const wanted = leafScalars(p.module, e.type);
	const given: Leaf[] = [];
	for (const o of e.operands) {
		for (const leaf of p.value(o)) {
			given.push(leaf);
		}
	}
	if (e.type.kind == ShaderTypeKind.Matrix && given.length != wanted.length) {
		return p.refused("a matrix made from " + String(given.length) + " scalars");
	}
	const parts = given.length == 1 && wanted.length > 1 ? [p.held(given[0])] : given;
	return wanted.map((scalar, i) => {
		const part = wide(parts, i as int32);
		return e.type.kind == ShaderTypeKind.Struct ? part : p.converted(part, scalar);
	});
}

function blockMember(p: CpuWriter, e: ShaderExpr, moved: Leaf | null): Leaf[] {
	const first = p.blocks[e.index].first + p.blocks[e.index].members[e.member].offset;
	const element = e.type.kind == ShaderTypeKind.Array ? e.type.element[0] : e.type;
	const row = element.rows == 2 ? 2 : 4;
	const out: Leaf[] = [];
	const scalars = leafScalars(p.module, moved == null ? e.type : element);
	for (let i = 0; i < scalars.length; i++) {
		const tight = element.kind != ShaderTypeKind.Matrix || element.rows != 3;
		const at = first + (tight ? i : (i / element.rows) * row + (i % element.rows));
		out.push(p.uniform(at, moved));
	}
	return out;
}

// Element `at` of a storage buffer, each scalar read where it is used.
function storedElement(p: CpuWriter, e: ShaderExpr, resource: int32): Leaf[] {
	const layout = p.elementOf(resource);
	const members = p.module.structs[e.type.structIndex].members;
	const index = p.converted(p.value(e.operands[1])[0], ScalarKind.I32);
	const step = literalLeaf(ScalarKind.I32, (layout.size / 4) as float64);
	const first = p.held(p.combined(BinaryOp.Mul, p.held(index), step));
	const out: Leaf[] = [];
	for (let k = 0; k < members.length; k++) {
		if (members[k].type.columns != 1 || members[k].type.kind == ShaderTypeKind.Array) {
			return p.refused("a storage buffer whose elements hold a matrix or an array");
		}
		const scalars = leafScalars(p.module, members[k].type);
		for (let lane = 0; lane < scalars.length; lane++) {
			const at = literalLeaf(ScalarKind.I32, (layout.offsets[k] / 4 + lane) as float64);
			const place = p.combined(BinaryOp.Add, first, at);
			out.push(p.stored(deviceBinding(p.module.resources[resource]), scalars[lane], place));
		}
	}
	return out;
}

function indexed(p: CpuWriter, e: ShaderExpr): Leaf[] {
	const from = e.operands[0];
	if (from.kind == ExprKind.Resource && e.type.kind == ShaderTypeKind.Struct) {
		return storedElement(p, e, from.index);
	}
	const size = leafScalars(p.module, e.type).length;
	const by = e.operands[1];
	if (by.kind == ExprKind.Literal) {
		const first = (by.value as int32) * size;
		return p.value(from).slice(first, first + size);
	}
	const index = p.held(p.converted(p.value(by)[0], ScalarKind.I32));
	if (from.kind == ExprKind.BlockMember) {
		const step = literalLeaf(ScalarKind.I32, size as float64);
		return blockMember(p, from, p.held(p.combined(BinaryOp.Mul, index, step)));
	}
	const all = p.heldAll(p.value(from));
	const out: Leaf[] = [];
	for (let lane = 0; lane < size; lane++) {
		let chosen = all[all.length - size + lane];
		for (let i = all.length / size - 2; i >= 0; i--) {
			const test = p.combined(
				BinaryOp.Equal,
				index,
				literalLeaf(ScalarKind.I32, i as float64),
			);
			chosen = p.chosen(test, all[i * size + lane], chosen);
		}
		out.push(chosen);
	}
	return out;
}

export function valueOf(p: CpuWriter, e: ShaderExpr): Leaf[] {
	return match (e.kind) {
		ExprKind.Literal => leafScalars(p.module, e.type).map((s) => literalLeaf(s, e.value)),
		ExprKind.Local => p.frame.locals[e.index],
		ExprKind.Param => p.frame.params[e.index],
		ExprKind.Constant => p.value(p.module.constants[e.index].value),
		ExprKind.Io => p.ios[e.index],
		ExprKind.BlockMember => blockMember(p, e, null),
		ExprKind.Unary => p.value(e.operands[0]).map((leaf) => p.negated(leaf)),
		ExprKind.Binary => binaryValue(p, e),
		ExprKind.Conditional => p.picked(e),
		ExprKind.Call => p.call(
			p.module.functions[e.index],
			e.operands.map((o) => p.value(o)),
		),
		// A refused one is wider than its type (CpuWriter.refused).
		ExprKind.Intrinsic => intrinsicValue(p, e).slice(0, leafScalars(p.module, e.type).length),
		ExprKind.Construct => constructed(p, e),
		ExprKind.Convert => p.value(e.operands[0]).map((leaf) => p.converted(leaf, e.type.scalar)),
		ExprKind.Field => {
			const first = memberLeaf(p.module, e.operands[0].type, e.index);
			p.value(e.operands[0]).slice(first, first + leafScalars(p.module, e.type).length);
		},
		ExprKind.Swizzle => {
			const whole = p.heldAll(p.value(e.operands[0]));
			e.components.map((c) => whole[c]);
		},
		ExprKind.Index => indexed(p, e),
		ExprKind.Resource | ExprKind.Workgroup | ExprKind.Private => p.refused(
			"a " + e.kind.toString() + " read as a value",
		),
	};
}
